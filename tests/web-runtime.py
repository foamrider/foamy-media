#!/usr/bin/env python3
"""Spotify's web player on the installed Omarchy shell, offscreen.

Omarchy 4.6 opens https://open.spotify.com/ as a Chromium web app when no
native Spotify is installed. A scripted Chromium player (tests/fake-mpris.py
as org.mpris.MediaPlayer2.chromium.instance4242) plays on the harness's
private session bus, and tests/qml/Web.qml gives the widget a stand-in for
the web app's window: the widget must take that player as Spotify only next
to the window and while its track is the Spotify page's, and never another
tab's media of the same browser.

FOAMY_KIT (default ~/GitHub/Personal/foamy-kit) provides the harness;
FOAMY_HOST_45 picks another shell. Needs PyGObject and dbus-daemon."""

import json
import os
from pathlib import Path
import subprocess
import sys

PLUGIN = Path(__file__).resolve().parents[1]
KIT = Path(os.environ.get("FOAMY_KIT", Path.home() / "GitHub/Personal/foamy-kit"))
if not (KIT / "preview/harness.py").exists():
    print(f"SKIP: foamy-kit harness not found at {KIT} (set FOAMY_KIT)")
    raise SystemExit(0)
if not os.environ.get("FOAMY_HOST_45"):
    _root = os.environ.get("OMARCHY_TEST_ROOT")
    os.environ["FOAMY_HOST_45"] = str(Path(_root) / "shell") if _root else "/usr/share/omarchy/shell"
sys.path.insert(0, str(KIT / "preview"))
import harness
import hostenv

# The Spotify page's track, then another tab of the same browser taking the
# media session (Next() in the fake moves on).
TRACKS = [
    {
        "title": "Instant Crush",
        "artist": "Daft Punk",
        "status": "Playing",
        "art": "https://i.scdn.co/image/ab67616d0000b273",
    },
    {"title": "Other video", "artist": "", "status": "Playing", "art": "https://i.ytimg.com/vi/foamy/hqdefault.jpg"},
]


def main():
    shell = (PLUGIN / "tests/qml/Web.qml").read_text()
    r = harness.Run(
        "4.5",
        shell,
        plugin=PLUGIN,
        language="en",
        prefix="foamy-media-web-",
        fakebin={"omarchy": "#!/bin/sh\nexit 1\n"},
    )
    (r.base / "tracks.json").write_text(json.dumps(TRACKS))
    fake = None
    ready = False
    try:
        r.start()
        ready = r.wait_for_log("FOAMY WAITING FOR PLAYER", 60)
        if ready:
            # On the run's private session bus, in its own process group.
            with (r.base / "fake.log").open("w") as fake_log:
                fake = hostenv.ProcessGroup(
                    [
                        sys.executable,
                        "-I",
                        str(PLUGIN / "tests/fake-mpris.py"),
                        str(r.base / "tracks.json"),
                        "org.mpris.MediaPlayer2.chromium.instance4242",
                        "Chromium",
                        "chromium",
                    ],
                    env=r.env,
                    stdout=fake_log,
                    stderr=subprocess.STDOUT,
                )
            r.wait(120)
    finally:
        if fake:
            fake.stop()
        r.stop()
    log = r.log
    result = next(
        (line.split("FOAMY RESULT ", 1)[1] for line in log.splitlines() if "FOAMY RESULT" in line), "no result"
    )
    failures = r.failures() + [f"FOAMY FAIL host command: {line}" for line in r.host_commands()]
    if not ready:
        failures.append("FOAMY FAIL the scene never reached the player wait")
    if not (r.out / "web-bar.png").is_file():
        failures.append("FOAMY FAIL the bar entry was not drawn")
    elif os.environ.get("FOAMY_WEB_SHOT"):
        # A copy of the drawn bar entry, for a look at it.
        Path(os.environ["FOAMY_WEB_SHOT"]).write_bytes((r.out / "web-bar.png").read_bytes())
    ok = "FOAMY DONE" in log and not failures
    print(f"{'PASS' if ok else 'FAIL'} web player: {result}")
    if not ok:
        print("\n".join("    " + line for line in (failures or log.splitlines()[-40:])))
        print(f"    logs kept in {r.base}")
    else:
        r.cleanup()
    return ok


if __name__ == "__main__":
    raise SystemExit(0 if main() else 1)
