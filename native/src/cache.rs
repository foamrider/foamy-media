//! The covers the panel may display: `${XDG_CACHE_HOME:-$HOME/.cache}/
//! foamy-media/covers/<input>-<output>.png`, named for the cleaned bytes and PNG (not the
//! URL: a player that rewrites one `file://` path for every track still
//! gets a new cover, and a new cover is a new path, which is what lets the
//! panel cross-fade rather than reload in place).

use std::cmp::Reverse;
use std::fs::{self, DirBuilder, File};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::SystemTime;

use foamy_helper::Failure;
use foamy_helper::hash::sha256_hex;
use rustix::fs::{CWD, Mode, OFlags, RenameFlags, renameat_with};

/// How many covers stay on disk.
pub const KEEP: usize = 8;

fn failed(what: &str, path: &Path, error: impl std::fmt::Display) -> Failure {
    Failure::coded(
        "CACHE_FAILED",
        format!("{what} {}: {error}", path.display()),
    )
}

fn absolute(value: Option<std::ffi::OsString>) -> Option<PathBuf> {
    value.map(PathBuf::from).filter(|path| path.is_absolute())
}

/// The covers directory for these `XDG_CACHE_HOME` and `HOME` values.
pub fn dir_for(
    cache_home: Option<std::ffi::OsString>,
    home: Option<std::ffi::OsString>,
) -> Option<PathBuf> {
    absolute(cache_home)
        .or_else(|| absolute(home).map(|home| home.join(".cache")))
        .map(|base| base.join("foamy-media").join("covers"))
}

/// The covers directory, created 0700 (what `mkdir -p` and `chmod 700`
/// did), then checked to be this user's own, private, not a symlink.
pub fn dir() -> Result<PathBuf, Failure> {
    let dir =
        dir_for(std::env::var_os("XDG_CACHE_HOME"), std::env::var_os("HOME")).ok_or_else(|| {
            Failure::coded(
                "CACHE_FAILED",
                "neither XDG_CACHE_HOME nor HOME is an absolute path",
            )
        })?;
    prepare(&dir)?;
    Ok(dir)
}

fn prepare(dir: &Path) -> Result<(), Failure> {
    DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)
        .map_err(|error| failed("can't create", dir, error))?;
    let meta = fs::symlink_metadata(dir).map_err(|error| failed("can't read", dir, error))?;
    // An older directory with a wider mode is tightened, as `chmod 700` did,
    // but only a real directory of this user's.
    if meta.is_dir() && meta.uid() == rustix::process::getuid().as_raw() && meta.mode() & 0o077 != 0
    {
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))
            .map_err(|error| failed("can't restrict", dir, error))?;
    }
    foamy_helper::fs::ensure_private_dir(dir).map_err(|error| failed("can't use", dir, error))
}

// Input and output stamps distinguish cache hits from later replacements.
// Older input-only names lack this evidence and are left untouched.
fn cover_stamps(name: &str) -> Option<(&str, &str)> {
    let (input, output) = name.strip_suffix(".png")?.split_once('-')?;
    let stamp =
        |s: &str| s.len() == 32 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'));
    (stamp(input) && stamp(output)).then_some((input, output))
}

// A private, exclusively created location on the cache filesystem. If a
// concurrent replacement has to be preserved here, the directory stays.
struct Staging(PathBuf);

impl Staging {
    fn new(dir: &Path) -> std::io::Result<Self> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        for _ in 0..64 {
            let n = NEXT.fetch_add(1, Ordering::Relaxed);
            let path = dir.join(format!(".cover-{}-{n}", std::process::id()));
            match DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
        Err(std::io::ErrorKind::AlreadyExists.into())
    }
}

impl Drop for Staging {
    fn drop(&mut self) {
        let _ = fs::remove_dir(&self.0);
    }
}

fn verified(path: &Path, output: &str) -> Option<File> {
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    let file = File::from(rustix::fs::open(path, flags, Mode::empty()).ok()?);
    let meta = file.metadata().ok()?;
    if !meta.is_file()
        || meta.len() > crate::magick::COVER_OUTPUT as u64
        || meta.uid() != rustix::process::getuid().as_raw()
    {
        return None;
    }
    let bytes = foamy_helper::io::read_limited(&file, crate::magick::COVER_OUTPUT as u64).ok()?;
    sha256_hex(&bytes).starts_with(output).then_some(file)
}

pub fn store(
    dir: &Path,
    data: &[u8],
    encode: impl FnOnce() -> Result<Vec<u8>, Failure>,
) -> Result<PathBuf, Failure> {
    let input = &sha256_hex(data)[..32];
    for entry in fs::read_dir(dir).map_err(|e| failed("can't list", dir, e))? {
        let entry = entry.map_err(|e| failed("can't list", dir, e))?;
        let name = entry.file_name();
        if let Some((source, output)) = name.to_str().and_then(cover_stamps)
            && source == input
            && let Some(file) = verified(&entry.path(), output)
        {
            let _ = file.set_modified(SystemTime::now());
            return Ok(entry.path());
        }
    }
    let png = encode()?;
    let output = &sha256_hex(&png)[..32];
    let path = dir.join(format!("{input}-{output}.png"));
    let stage = Staging::new(dir).map_err(|e| failed("can't stage", dir, e))?;
    let temp = stage.0.join("cover");
    foamy_helper::fs::write_atomic(&temp, &png, 0o600)
        .map_err(|e| failed("can't write", &path, e))?;
    // Publish once. An existing name may be another writer's identical PNG
    // or a user replacement. Never overwrite either.
    let published = renameat_with(CWD, &temp, CWD, &path, RenameFlags::NOREPLACE);
    if let Err(e) = published {
        let _ = fs::remove_file(&temp);
        if e != rustix::io::Errno::EXIST || verified(&path, output).is_none() {
            return Err(failed("can't publish", &path, e));
        }
    }
    Ok(path)
}

/// Keeps the newest `keep` covers in `dir`, `current` always among them,
/// and removes the rest. Only names this module writes are ever touched;
/// a failure here leaves a cover more on disk, nothing worse.
pub fn prune(dir: &Path, current: &Path, keep: usize) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut covers: Vec<(SystemTime, PathBuf)> = entries
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_str().and_then(cover_stamps).is_some())
        .filter_map(|entry| {
            let meta = entry.metadata().ok()?;
            let modified = meta.modified().ok()?;
            meta.is_file().then(|| (modified, entry.path()))
        })
        .filter(|(_, path)| path != current)
        .collect();
    covers.sort_by_key(|(modified, _)| Reverse(*modified));
    for (modified, stale) in covers.into_iter().skip(keep.saturating_sub(1)) {
        let Some((_, output)) = stale
            .file_name()
            .and_then(|s| s.to_str())
            .and_then(cover_stamps)
        else {
            continue;
        };
        if verified(&stale, output).is_none() {
            continue;
        }
        let Ok(stage) = Staging::new(dir) else {
            continue;
        };
        let held = stage.0.join(stale.file_name().unwrap_or_default());
        if renameat_with(CWD, &stale, CWD, &held, RenameFlags::NOREPLACE).is_err() {
            continue;
        }
        // Verify the actual file claimed by rename. A replacement between
        // listing and claiming is restored without overwriting a newer file.
        if verified(&held, output).and_then(|file| file.metadata().ok()?.modified().ok())
            == Some(modified)
        {
            let _ = fs::remove_file(held);
        } else {
            let _ = renameat_with(CWD, &held, CWD, &stale, RenameFlags::NOREPLACE);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    struct TempDir(PathBuf);

    impl TempDir {
        fn new() -> TempDir {
            static N: AtomicU64 = AtomicU64::new(0);
            let path = std::env::temp_dir().join(format!(
                "foamy-media-cache-{}-{}",
                std::process::id(),
                N.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir(&path).unwrap();
            TempDir(path)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn mode(path: &Path) -> u32 {
        fs::symlink_metadata(path).unwrap().mode() & 0o777
    }

    #[test]
    fn the_directory_follows_xdg() {
        let os = |s: &str| Some(std::ffi::OsString::from(s));
        assert_eq!(
            dir_for(os("/c"), os("/h")).unwrap(),
            PathBuf::from("/c/foamy-media/covers")
        );
        assert_eq!(
            dir_for(None, os("/h")).unwrap(),
            PathBuf::from("/h/.cache/foamy-media/covers")
        );
        // Empty or relative values are not a cache directory.
        assert_eq!(
            dir_for(os(""), os("/h")).unwrap(),
            PathBuf::from("/h/.cache/foamy-media/covers")
        );
        assert_eq!(
            dir_for(os("rel"), os("/h")).unwrap(),
            PathBuf::from("/h/.cache/foamy-media/covers")
        );
        assert_eq!(dir_for(None, os("rel")), None);
        assert_eq!(dir_for(None, None), None);
    }

    #[test]
    fn the_directory_is_private_and_a_wider_one_is_tightened() {
        let temp = TempDir::new();
        let dir = temp.0.join("foamy-media/covers");
        prepare(&dir).unwrap();
        assert_eq!(mode(&dir), 0o700);
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();
        prepare(&dir).unwrap();
        assert_eq!(mode(&dir), 0o700);
        // A symlink in its place is refused because it is a symlink: its
        // target is private, so only the link itself can be the reason.
        let link = temp.0.join("link");
        std::os::unix::fs::symlink(&dir, &link).unwrap();
        assert_eq!(prepare(&link).unwrap_err().code, "CACHE_FAILED");
        // With a wider target the link is still refused, and the target is
        // not tightened through it.
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(prepare(&link).unwrap_err().code, "CACHE_FAILED");
        assert_eq!(
            mode(&dir),
            0o755,
            "prepare changed the mode through a symlink"
        );
    }

    #[test]
    fn a_stored_cover_is_reused_not_reencoded() {
        let temp = TempDir::new();
        let first = store(&temp.0, b"cover", || Ok(b"png".to_vec())).unwrap();
        assert_eq!(fs::read(&first).unwrap(), b"png");
        assert_eq!(mode(&first), 0o600);
        let old = SystemTime::now() - Duration::from_secs(3600);
        File::open(&first).unwrap().set_modified(old).unwrap();
        let again = store(&temp.0, b"cover", || panic!("encoded twice")).unwrap();
        assert_eq!(again, first);
        assert!(fs::metadata(&first).unwrap().modified().unwrap() > old);
        // Other bytes, another cover; a failed encode writes nothing.
        let failure = store(&temp.0, b"other", || {
            Err(Failure::coded("DECODE_FAILED", "x"))
        });
        assert_eq!(failure.unwrap_err().code, "DECODE_FAILED");
        assert_eq!(fs::read_dir(&temp.0).unwrap().count(), 1);
    }

    #[test]
    fn a_symlink_in_place_of_a_cover_is_never_returned() {
        // A link at a cover's name must not reach the panel as the cover:
        // the panel would decode whatever file it points to.
        let temp = TempDir::new();
        let elsewhere = temp.0.join("elsewhere.svg");
        fs::write(&elsewhere, b"<svg/>").unwrap();
        let path = store(&temp.0, b"cover", || Ok(b"png".to_vec())).unwrap();
        fs::remove_file(&path).unwrap();
        std::os::unix::fs::symlink(&elsewhere, &path).unwrap();
        let failure = store(&temp.0, b"cover", || Ok(b"png".to_vec())).unwrap_err();
        assert_eq!(failure.code, "CACHE_FAILED");
        assert_eq!(fs::read(&elsewhere).unwrap(), b"<svg/>");
    }

    #[test]
    fn modified_covers_are_preserved_and_not_reused() {
        let temp = TempDir::new();
        let edited = store(&temp.0, b"original", || Ok(b"generated".to_vec())).unwrap();
        fs::write(&edited, b"my replacement").unwrap();
        let current = store(&temp.0, b"current", || Ok(b"current png".to_vec())).unwrap();
        prune(&temp.0, &current, 1);
        assert_eq!(fs::read(&edited).unwrap(), b"my replacement");
        assert!(store(&temp.0, b"original", || Ok(b"generated".to_vec())).is_err());
        assert_eq!(fs::read(&edited).unwrap(), b"my replacement");
    }

    #[test]
    fn pruning_keeps_the_newest_and_the_current_cover() {
        let temp = TempDir::new();
        let now = SystemTime::now();
        let mut paths = Vec::new();
        for index in 0..12u64 {
            let path = store(&temp.0, &index.to_be_bytes(), || {
                Ok(index.to_be_bytes().to_vec())
            })
            .unwrap();
            // Index 0 is the newest.
            File::options()
                .write(true)
                .open(&path)
                .unwrap()
                .set_modified(now - Duration::from_secs(60 * index))
                .unwrap();
            paths.push(path);
        }
        let legacy = temp
            .0
            .join(format!("{}.png", &sha256_hex(b"older cover")[..32]));
        fs::write(&legacy, b"replacement in the old cache").unwrap();
        let foreign = temp.0.join("keep-me.png");
        fs::write(&foreign, b"x").unwrap();
        // The current cover is the oldest one (a reuse whose touch failed).
        let current = paths[11].clone();
        prune(&temp.0, &current, KEEP);
        let left: Vec<bool> = paths.iter().map(|path| path.exists()).collect();
        let expected: Vec<bool> = (0..12)
            .map(|index| index < KEEP - 1 || index == 11)
            .collect();
        assert_eq!(left, expected);
        assert!(
            legacy.exists(),
            "a legacy cache file with no output stamp was removed"
        );
        assert!(
            foreign.exists(),
            "a name the probe doesn't write was removed"
        );
    }
}
