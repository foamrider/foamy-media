// Pure helpers for the Spotify and YouTube bar widget. Kept out of Panel.qml
// so the QML stays declarative and these stay trivially testable.

// Spotify's own MPRIS bus is org.mpris.MediaPlayer2.spotify, but the same
// widget should also drive the headless clients people run instead of the
// desktop app, so match on bus name, desktop entry, and identity.
function isSpotify(player) {
  if (!player) return false

  var dbusName = String(player.dbusName || "").toLowerCase()
  var desktopEntry = String(player.desktopEntry || "").toLowerCase()
  var identity = String(player.identity || "").toLowerCase()

  if (dbusName.indexOf("mediaplayer2.spotify") !== -1) return true
  if (desktopEntry === "spotify" || desktopEntry === "spotifyd" || desktopEntry === "spotify-player") return true
  return identity === "spotify" || identity === "spotifyd"
}

// Bound MPRIS strings before matching, decoding, storing or passing them as argv.
var metadataInputLimit = 4096

function metadataUrl(value) {
  return typeof value === "string" && value.length <= metadataInputLimit ? value : ""
}

function urlHost(value) {
  var url = metadataUrl(value)
  if (url.indexOf("https://") !== 0 || artUnprintable(url)) return ""

  var authority = url.substring(8).split(/[/?#]/)[0]
  if (!authority || authority.indexOf("@") !== -1 || authority.indexOf(":") !== -1) return ""
  return authority.toLowerCase()
}

function isYoutubePageUrl(value) {
  var host = urlHost(value)
  return host === "youtube.com" || host === "www.youtube.com"
}

// One fixed-size prefix bounds work even when controls collapse to one
// space. Exact window matching rejects incomplete titles altogether.
function youtubeWindowTitleMatches(player, windowTitle) {
  if (typeof windowTitle !== "string" || !windowTitle || windowTitle.length > metadataInputLimit) return false
  var raw = player && player.trackTitle
  if (typeof raw !== "string" || !raw || raw.length > metadataInputLimit) return false
  // Match canonically equivalent accents from browser titles and MPRIS metadata.
  var title = raw.trim().normalize("NFC")
  var toplevelTitle = windowTitle.trim().normalize("NFC")
  return title !== "" && toplevelTitle === title + " - YouTube"
}

// Vivaldi does not currently publish xesam:url for the dedicated web app. If
// it appears in a future release, use it; otherwise require the MPRIS title to
// match the exact YouTube toplevel title supplied by Panel.qml. The panel only
// supplies that title after it finds the dedicated app ID.
function isYoutube(player, youtubeWindowTitle, browserName) {
  if (!player) return false
  var dbusName = String(player.dbusName || "").toLowerCase()
  var prefix = "org.mpris.mediaplayer2." + String(browserName || "vivaldi").toLowerCase()
  if (dbusName !== prefix && dbusName.indexOf(prefix + ".") !== 0) return false
  var pageUrl = player.metadata && player.metadata["xesam:url"]
  if (pageUrl !== undefined && pageUrl !== null && pageUrl !== "") return isYoutubePageUrl(pageUrl)
  return youtubeWindowTitleMatches(player, youtubeWindowTitle)
}

function sourceKind(player, youtubeWindowTitle, browserName) {
  if (isSpotify(player)) return "spotify"
  if (isYoutube(player, youtubeWindowTitle, browserName)) return "youtube"
  return ""
}

// ------------------------------------------------------ Spotify web player
//
// Without a native client, Omarchy's `omarchy launch spotify` opens
// https://open.spotify.com/ as a Chromium-family web app (omarchy-launch-
// spotify, then omarchy-launch-webapp with the default browser). The browser
// names that window "<browser>-open.spotify.com__-<profile>" and publishes
// its media session under its own MPRIS name, which every other tab of that
// browser shares. So a browser player counts as Spotify only next to that
// window, under that browser's MPRIS name, and with page or track evidence
// that it is the Spotify page: its xesam:url on open.spotify.com, or (the
// browsers publish no xesam:url today) the web app's window title, which
// Spotify sets to "<title> • <artist>" while it plays, with no cover from a
// host other than Spotify's.

// The browser family of a Spotify web-app window, or null. Chromium and
// Google Chrome both name the window "chrome-…" but publish MPRIS as
// "chromium" and "chrome" (BrowserSetup.playerFamilies does the same for
// YouTube), so a chrome window accepts either.
function spotifyWebApp(window) {
  var appId = window ? window.appId : ""
  if (typeof appId !== "string" || appId.length > 200) return null
  var match = /^([A-Za-z0-9._+-]+)-open\.spotify\.com__-([^\x00-\x1f\x7f]+)$/.exec(appId)
  if (!match) return null
  var browser = match[1].toLowerCase()
  return {
    title: typeof window.title === "string" ? window.title : "",
    families: browser === "chrome" ? ["chrome", "chromium"] : [browser]
  }
}

function findSpotifyWebWindow(windows) {
  var list = windows && windows.length !== undefined ? windows : []
  for (var i = 0; i < list.length; i++)
    if (spotifyWebApp(list[i])) return list[i]
  return null
}

// Spotify's cover hosts (i.scdn.co, and image-cdn-*.spotifycdn.com for some
// images), matched on a label boundary like artHostAllowed.
var spotifyArtHosts = ["scdn.co", "spotifycdn.com"]

function hostOnLabel(host, domain) {
  var suffix = "." + domain
  return host === domain || (host.length > suffix.length && host.slice(-suffix.length) === suffix)
}

// A cover that could be the Spotify page's: none, the browser's local copy
// (Chromium publishes the page's artwork as a file:// it wrote), or one
// from Spotify's hosts. A remote cover from anywhere else is another page's.
function spotifyArtPossible(value) {
  if (value === undefined || value === null || value === "") return true
  var url = metadataUrl(value)
  if (url.indexOf("file://") === 0) return !artUnprintable(url)
  var host = urlHost(url)
  for (var i = 0; i < spotifyArtHosts.length; i++)
    if (host && hostOnLabel(host, spotifyArtHosts[i])) return true
  return false
}

function spotifyWindowTitleMatches(player, windowTitle) {
  if (typeof windowTitle !== "string" || !windowTitle || windowTitle.length > metadataInputLimit) return false
  var rawTitle = player && player.trackTitle
  var rawArtist = player && player.trackArtist
  if (typeof rawTitle !== "string" || !rawTitle || rawTitle.length > metadataInputLimit) return false
  if (typeof rawArtist !== "string" || rawArtist.length > metadataInputLimit) return false
  var title = rawTitle.trim().normalize("NFC")
  var artist = rawArtist.trim().normalize("NFC")
  if (!title) return false
  return windowTitle.trim().normalize("NFC") === (artist ? title + " \u2022 " + artist : title)
}

// `web` is spotifyWebApp() of the open Spotify web-app window, or null.
function isSpotifyWeb(player, web) {
  if (!player || !web) return false
  var dbusName = String(player.dbusName || "").toLowerCase()
  var named = false
  for (var i = 0; i < web.families.length; i++) {
    var prefix = "org.mpris.mediaplayer2." + web.families[i]
    if (dbusName === prefix || dbusName.indexOf(prefix + ".") === 0) named = true
  }
  if (!named) return false
  var pageUrl = player.metadata && player.metadata["xesam:url"]
  if (pageUrl !== undefined && pageUrl !== null && pageUrl !== "") return urlHost(pageUrl) === "open.spotify.com"
  return spotifyArtPossible(player.trackArtUrl) && spotifyWindowTitleMatches(player, web.title)
}

// `players` can be a Qt sequence, so it is walked by index.
function findSource(players, kind, youtubeWindowTitle, stoppedState, browserName) {
  var list = players && players.length !== undefined ? players : []
  var matching = []
  for (var i = 0; i < list.length; i++)
    if (sourceKind(list[i], youtubeWindowTitle, browserName) === kind) matching.push(list[i])
  return pickPlayer(matching, stoppedState)
}

// A playing client wins over an idle one. Among idle clients, keep the paused
// track ahead of an empty instance so it remains visible in the bar.
function pickPlayer(list, stoppedState) {
  var idle = null
  var idleWithTrack = null

  for (var i = 0; i < list.length; i++) {
    var p = list[i]
    if (p.isPlaying) return p
    if (!idleWithTrack && hasDisplayableTrack(p, stoppedState)) idleWithTrack = p
    if (!idle) idle = p
  }

  return idleWithTrack || idle
}

// Native clients are listed ahead of the web player, so they win a tie.
// `spotifyWeb` is spotifyWebApp() of the open Spotify web-app window, or null.
function findSpotify(players, stoppedState, spotifyWeb) {
  var list = players && players.length !== undefined ? players : []
  var native = [], web = []
  for (var i = 0; i < list.length; i++) {
    if (isSpotify(list[i])) native.push(list[i])
    else if (isSpotifyWeb(list[i], spotifyWeb)) web.push(list[i])
  }
  return pickPlayer(native.concat(web), stoppedState)
}

function findYoutube(players, youtubeWindowTitle, stoppedState, browserName) {
  return findSource(players, "youtube", youtubeWindowTitle, stoppedState, browserName)
}

// Single-line cap for untrusted MPRIS title, artist and album text.
var trackFieldLimit = 300

function capCodePoints(text, max) {
  var count = 0
  var last = 0
  for (var i = 0; i < text.length;) {
    var code = text.charCodeAt(i)
    var step = code >= 0xd800 && code <= 0xdbff && i + 1 < text.length
      && text.charCodeAt(i + 1) >= 0xdc00 && text.charCodeAt(i + 1) <= 0xdfff ? 2 : 1
    if (count === max) return text.slice(0, last) + "\u2026"
    last = i
    count++
    i += step
  }
  return text
}

// One untrusted MPRIS metadata field for single-line labels and IPC status:
// line breaks and control characters become spaces, outer blanks are trimmed,
// and anything past `limit` (`trackFieldLimit`) ends in "…" within that cap.
function trackField(value, cap, limit) {
  var max = limit > 0 ? limit : trackFieldLimit
  return singleLineField(value, cap, max, true)
}

function singleLineField(value, cap, max, trim) {
  var raw = typeof value === "string" ? value : ""
  var end = metadataInputLimit
  // Complete a split surrogate pair so the kit recognizes a trailing skin
  // tone or other cluster continuation when it drops the final character.
  if (raw.length > end && raw.charCodeAt(end - 1) >= 0xd800 && raw.charCodeAt(end - 1) <= 0xdbff
      && raw.charCodeAt(end) >= 0xdc00 && raw.charCodeAt(end) <= 0xdfff) end++
  var text = raw.slice(0, end)
    .replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g, " ")
  if (trim) text = text.trim()
  if (raw.length > metadataInputLimit) {
    // The last character of the prefix may continue beyond the slice.
    // Let the display cap drop its entire cluster before adding the ellipsis.
    if (text.length <= max * 2)
      max = Math.min(max, Math.max(1, [...text].length))
    text += "……"
  }
  return typeof cap === "function" ? cap(text, 1, max) : capCodePoints(text, max)
}

function barLabel(player, showArtist, cap) {
  if (!player) return ""

  var title = trackField(player.trackTitle, cap)
  var artist = trackField(player.trackArtist, cap)

  if (!title) return artist
  if (!showArtist || !artist) return title
  return title + "  ·  " + artist
}

// ------------------------------------------------------------------ tooltip
//
// The hover tooltip is the one place the widget hands track metadata to a
// sink it does not own: the host bar's tooltip Text. Omarchy 4.5 draws it as
// plain text, but the plugin API only promises "text", and a Text left on
// AutoText would read a title like `<img src=…>` as markup. So the tooltip is
// built here, bounded and made literal for both readings.

// Code points per field, ellipsis included. YouTube titles stop at 100, so a
// title is only cut when a player publishes something no store would; a long
// list of featured artists gives way first. The whole tooltip stays narrower
// than a 1366-pixel screen.
var tooltipTitleLimit = 100
var tooltipArtistLimit = 60

// One untrusted metadata field for the tooltip: line breaks and other control
// characters become a space (a title cannot grow the tooltip into a column),
// and anything longer than `limit` code points ends in an ellipsis within it.
// `cap` is the kit's FoamyText.cap, which cuts where a reader sees a
// character end: a letter keeps its marks, an emoji sequence or a flag goes
// whole.
function tooltipField(value, limit, cap) {
  return singleLineField(value, cap, limit, false)
}

// Qt's AutoText test (Qt::mightBeRichText) looks only at the first `<` (and an
// earlier `&lt;`). A WORD JOINER after every `<` and `&` fails that test, so
// AutoText falls back to plain text, while a PlainText sink (4.5) draws the
// joiner as nothing: the string reads the same either way. Escaping would not:
// plain text would show `&amp;` and AutoText would still guess per string.
function literalTooltip(text) {
  return String(text === undefined || text === null ? "" : text).replace(/[<&]/g, "$&\u2060")
}

// The hover text for a live player: `prefix` (the translated "Paused — ")
// then title and artist, each bounded, made literal as a whole. `foamyText`
// is the kit's FoamyText (Panel passes it): its cap() bounds each field, and
// its tooltip(), the cap every plugin applies to app text it hands the host
// tooltip, bounds the whole line, prefix included. The line is bounded
// before the guard is added, so the word joiners never count against it or
// get cut off.
function tooltipLabel(player, prefix, foamyText) {
  if (!player) return ""

  var title = tooltipField(player.trackTitle, tooltipTitleLimit, foamyText.cap)
  var artist = tooltipField(player.trackArtist, tooltipArtistLimit, foamyText.cap)
  return literalTooltip(foamyText.tooltip(String(prefix || "") + (!title ? artist : !artist ? title : title + "  ·  " + artist)))
}

// An open web-app window is not itself a track. YouTube clears these fields
// after playback ends, which lets the panel keep its tab without leaving an
// empty source in charge of the bar.
function hasTrackInformation(player) {
  return barLabel(player, true) !== ""
}

function hasDisplayableTrack(player, stoppedState) {
  if (!hasTrackInformation(player)) return false
  return stoppedState === undefined || player.playbackState !== stoppedState
}

// Paused tracks still belong in the bar. A player is empty once it has no
// track metadata or explicitly reports that playback is stopped.
function shouldShowWidget(spotifyPlayer, youtubePlayer, hideWhenStopped, stoppedState) {
  return !hideWhenStopped
    || hasDisplayableTrack(spotifyPlayer, stoppedState)
    || hasDisplayableTrack(youtubePlayer, stoppedState)
}

function formatTime(seconds) {
  var total = Math.floor(Number(seconds) || 0)
  if (total < 0) total = 0

  var hours = Math.floor(total / 3600)
  var minutes = Math.floor((total % 3600) / 60)
  var secs = total % 60

  if (hours > 0) return hours + ":" + pad(minutes) + ":" + pad(secs)
  return minutes + ":" + pad(secs)
}

function pad(value) {
  return value < 10 ? "0" + value : String(value)
}

// ---------------------------------------------------------------- album art
//
// The panel wears the current cover as its background. Two numbers drive
// that: the cover's mean luminance, which sets how heavily the scrim has to
// cover it for text to stay readable, and its dominant colour, which tints
// the scrim so the panel reads as part of the artwork rather than a window
// sitting on top of it. Both come from one probe — the native helper, which
// runs ImageMagick (see `artProbeArgs`) — and everything below is the parsing
// and the maths.

// Album art is metadata published by another process, so the whole of the
// probe treats it as hostile input: this decides what may be fetched at all,
// and the helper bounds what happens to the bytes that come back.

// The only hosts whose images are fetched. Matched on a label boundary, so a
// registered lookalike like "evilscdn.co" is not taken for a subdomain. The
// helper checks the same list again (native/src/main.rs `HOSTS`).
var artHosts = ["scdn.co", "ytimg.com"]

function artHostAllowed(host) {
  for (var i = 0; i < artHosts.length; i++) {
    var allowed = artHosts[i]
    if (host === allowed) return true
    var suffix = "." + allowed
    if (host.length > suffix.length && host.slice(-suffix.length) === suffix) return true
  }
  return false
}

// A raw space or control character in a URL has no legitimate meaning and
// serves only to make one thing parse as another.
function artUnprintable(value) {
  for (var i = 0; i < value.length; i++) {
    var code = value.charCodeAt(i)
    if (code <= 0x20 || code === 0x7f) return true
  }
  return false
}

// A decoded path is held to the same rule minus the space, because a file on
// disk is perfectly entitled to one.
function artControlChars(value) {
  for (var i = 0; i < value.length; i++) {
    var code = value.charCodeAt(i)
    if (code < 0x20 || code === 0x7f) return true
  }
  return false
}

// What to hand the probe, or null when there is nothing worth probing.
function artProbeTarget(artUrl) {
  var url = metadataUrl(artUrl)
  if (!url || artUnprintable(url)) return null

  if (url.indexOf("file://") === 0) {
    var path
    try {
      path = decodeURIComponent(url.substring(7))
    } catch (e) {
      return null
    }
    // A local absolute path only. file://host/path names another machine.
    if (path.indexOf("/") !== 0) return null
    if (artControlChars(path)) return null
    return path
  }

  if (url.indexOf("https://") !== 0) return null

  // The authority is everything before the first path, query or fragment.
  var authority = url.substring(8).split(/[/?#]/)[0]
  // A cover host is a plain ASCII name. Anything else (userinfo, a port, a
  // `\` or an encoded or fullwidth slash) can make another URL parser read
  // the URL as a host other than the one checked here.
  if (!/^[a-z0-9.-]+$/i.test(authority)) return null
  if (!artHostAllowed(authority.toLowerCase())) return null

  return url
}

// The probe itself is the plugin's native helper, `foamy-media-helper
// art-probe <target>` (native/src/main.rs has its contract), run with the
// target as an argument so no metadata ever reaches a command line as code.
//
// Clearing the host check is the start of the argument and not the end of it,
// because everything after it is still attacker-shaped: the response body, its
// size, and whatever ImageMagick decides the bytes are. So the helper checks
// the target again, does not follow redirects away from the host that was
// checked, bounds the download by the declared size and again by the bytes
// received, names the format from the magic bytes rather than letting the
// decoder guess, takes a PNG's text chunks out before the decoder sees them,
// and decodes under explicit resource limits with a deadline.
function artProbeArgs(target) {
  return ["art-probe", String(target)]
}

// The helper's one JSON line: { ok: true, mean, file, swatches } or
// { ok: false, code, error }. Null when it is neither.
function artProbeReply(text) {
  var reply
  try {
    reply = JSON.parse(String(text || "").trim())
  } catch (e) {
    return null
  }
  return reply !== null && typeof reply === "object" && !Array.isArray(reply) ? reply : null
}

// The failure code of a reply ("TLS_UNSUPPORTED", "TOO_LARGE", …), "" for a
// success or for output that is no reply at all.
function artProbeFailure(text) {
  var reply = artProbeReply(text)
  return reply && reply.ok === false && typeof reply.code === "string" ? reply.code : ""
}

// Turns the helper's reply into { mean, dominant, luma, file } or null.
function parseArtProbe(text) {
  var reply = artProbeReply(text)
  if (!reply || reply.ok !== true) return null

  var hex = /^#[0-9a-f]{6}$/
  var mean = typeof reply.mean === "string" && hex.test(reply.mean) ? reply.mean : null
  // The normalised copy the panel is allowed to display. Only ever a path
  // the helper just wrote, under the cache directory it just made.
  var file = typeof reply.file === "string" && reply.file.charAt(0) === "/"
    && !artControlChars(reply.file) ? reply.file : ""

  var swatches = []
  var list = Array.isArray(reply.swatches) ? reply.swatches : []
  for (var i = 0; i < list.length; i++) {
    var swatch = list[i]
    if (!swatch || typeof swatch.hex !== "string" || !hex.test(swatch.hex)) continue
    var count = Number(swatch.count)
    if (!isFinite(count) || count < 0) continue
    swatches.push({ count: count, hex: swatch.hex })
  }

  var dominant = pickDominant(swatches)
  if (!mean && !dominant) return null
  if (!mean) mean = dominant
  if (!dominant) dominant = mean

  return { mean: mean, dominant: dominant, luma: luminance(mean), file: file }
}

// A path turned into a URL a QML Image will accept, with every segment encoded
// so a space or a "#" in it cannot end the path early.
function fileUrl(path) {
  var value = String(path || "")
  if (!value) return ""
  return "file://" + value.split("/").map(encodeURIComponent).join("/")
}

// The colour a person would name if asked what colour the cover is: usually
// not the most common one, because backgrounds are grey and skies are large.
// Weight area sub-linearly, reward saturation hard, and prefer mid tones —
// then fall back to sheer area when the cover really is monochrome.
function pickDominant(swatches) {
  if (!swatches || !swatches.length) return null

  var best = null
  var bestScore = 0
  var biggest = null

  for (var i = 0; i < swatches.length; i++) {
    var swatch = swatches[i]
    if (!biggest || swatch.count > biggest.count) biggest = swatch

    var hsl = toHsl(swatch.hex)
    if (hsl.l < 0.10 || hsl.l > 0.94) continue

    // Peaks at l = 0.5 and falls off towards either end.
    var midness = 1 - Math.abs(hsl.l - 0.5) * 1.6
    if (midness < 0.1) midness = 0.1

    var score = Math.sqrt(swatch.count) * Math.pow(hsl.s, 1.4) * midness
    if (score > bestScore) {
      bestScore = score
      best = swatch
    }
  }

  // A washed-out cover scores near zero everywhere; area is the better answer.
  if (!best || bestScore < 0.35) return biggest ? biggest.hex : null
  return best.hex
}

// How opaque the scrim over the cover has to be. `intensity` is the user's
// 0-100 "how much cover shows through"; the luminance term is the adaptive
// half — a bright cover needs more covering than a dark one to hold the same
// contrast under light theme text.
function scrimAlpha(luma, intensity) {
  var showing = clamp(Number(intensity), 0, 100) / 100
  var base = 1 - 0.72 * showing
  var lift = Math.max(0, clamp(Number(luma), 0, 1) - 0.30) * 0.45
  return clamp(base + lift, 0.18, 0.97)
}

// Bright covers also get pulled down at the source, so the blur underneath
// the scrim is not a wall of white.
function artBrightness(luma) {
  return -clamp(Math.max(0, clamp(Number(luma), 0, 1) - 0.25) * 0.55, 0, 0.42)
}

// Nudge a colour's lightness until it clears `target` against the panel, so
// an accent taken from a near-black cover is still visible as an accent.
function ensureContrast(hex, target) {
  var hsl = toHsl(hex)
  var want = clamp(Number(target), 0, 1)
  if (hsl.l >= want) return normalizeHex(hex)

  // Saturated colours can afford to stay a little darker than grey ones.
  var lifted = want + hsl.s * 0.05
  return fromHsl(hsl.h, Math.max(hsl.s, 0.25), clamp(lifted, 0, 0.92))
}

// Rec. 709 luminance on gamma-encoded values. Close enough for deciding how
// dark to make a scrim, and far cheaper than linearising first.
function luminance(hex) {
  var rgb = toRgb(hex)
  if (!rgb) return 0
  return (0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b) / 255
}

function toRgb(hex) {
  var match = /^#?([0-9A-Fa-f]{6})$/.exec(String(hex || "").trim())
  if (!match) return null

  var value = parseInt(match[1], 16)
  return { r: (value >> 16) & 255, g: (value >> 8) & 255, b: value & 255 }
}

function normalizeHex(hex) {
  var rgb = toRgb(hex)
  if (!rgb) return "#000000" // foamy-lint: allow hex-colour — parse fallback for an invalid input, never drawn as a theme colour
  return "#" + hexPair(rgb.r) + hexPair(rgb.g) + hexPair(rgb.b)
}

function hexPair(value) {
  var out = Math.round(clamp(value, 0, 255)).toString(16)
  return out.length < 2 ? "0" + out : out
}

function toHsl(hex) {
  var rgb = toRgb(hex)
  if (!rgb) return { h: 0, s: 0, l: 0 }

  var r = rgb.r / 255
  var g = rgb.g / 255
  var b = rgb.b / 255
  var max = Math.max(r, g, b)
  var min = Math.min(r, g, b)
  var l = (max + min) / 2

  if (max === min) return { h: 0, s: 0, l: l }

  var d = max - min
  var s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
  var h = 0

  if (max === r) h = ((g - b) / d + (g < b ? 6 : 0)) / 6
  else if (max === g) h = ((b - r) / d + 2) / 6
  else h = ((r - g) / d + 4) / 6

  return { h: h, s: s, l: l }
}

function fromHsl(h, s, l) {
  if (s <= 0) {
    var grey = Math.round(clamp(l, 0, 1) * 255)
    return "#" + hexPair(grey) + hexPair(grey) + hexPair(grey)
  }

  var q = l < 0.5 ? l * (1 + s) : l + s - l * s
  var p = 2 * l - q

  return "#" + hexPair(hueToByte(p, q, h + 1 / 3))
    + hexPair(hueToByte(p, q, h))
    + hexPair(hueToByte(p, q, h - 1 / 3))
}

function hueToByte(p, q, t) {
  if (t < 0) t += 1
  if (t > 1) t -= 1

  var value = p
  if (t < 1 / 6) value = p + (q - p) * 6 * t
  else if (t < 1 / 2) value = q
  else if (t < 2 / 3) value = p + (q - p) * (2 / 3 - t) * 6

  return value * 255
}

function clamp(value, low, high) {
  var number = Number(value)
  if (!isFinite(number)) return low
  return number < low ? low : number > high ? high : number
}

// The source to show when the widget starts: a playing source first (the
// focused YouTube window wins a tie), then one holding a track, then an open
// one. "" keeps the current choice.
function initialSource(bothPlaying, youtubeActivated, youtubePlaying, spotifyHasTrack, youtubeHasTrack, spotifyOpen, youtubeOpen) {
  if (bothPlaying) return youtubeActivated ? "youtube" : "spotify"
  if (youtubePlaying) return "youtube"
  if (spotifyHasTrack) return "spotify"
  if (youtubeHasTrack) return "youtube"
  if (spotifyOpen) return "spotify"
  if (youtubeOpen) return "youtube"
  return ""
}

// The source to keep after a player appears, disappears or changes state.
// A single playing source wins; otherwise a paused track stays selected over
// an open-but-empty app, so the bar never falls back to a lonely launcher icon.
function reconcileSource(current, state) {
  if (state.youtubePlaying && !state.spotifyPlaying) return "youtube"
  if (state.spotifyPlaying && !state.youtubePlaying) return "spotify"
  var currentHasTrack = current === "youtube" ? state.youtubeHasTrack : state.spotifyHasTrack
  if (!currentHasTrack && state.spotifyHasTrack) return "spotify"
  if (!currentHasTrack && state.youtubeHasTrack) return "youtube"
  var currentOpen = current === "youtube" ? state.youtubeOpen : state.spotifyOpen
  if (currentOpen) return current
  return state.spotifyOpen ? "spotify" : state.youtubeOpen ? "youtube" : "spotify"
}

// Whether a bar instance is on screen for animation and the progress tick.
// Omarchy 4.6 slides a hidden bar off screen and keeps drawing it under the
// lock screen (bar.barHidden, bar.sessionLocked), and tells a widget when a
// fullscreen window covers its own monitor's bar (underFullscreen, injected
// per widget). Omarchy 4.5 has none of these: missing means shown.
function barSurfaceShown(bar, underFullscreen) {
  return !(bar && bar.barHidden === true) && !(bar && bar.sessionLocked === true) && underFullscreen !== true
}

// How often (ms) the bar re-reads the playback position: about once per
// pixel the progress underline gains, at most once a second and at least
// every five seconds.
function progressTickInterval(lengthSeconds, widthPixels) {
  var length = Number(lengthSeconds), width = Number(widthPixels)
  if (!isFinite(length) || length <= 0 || !isFinite(width) || width <= 0) return 5000
  return Math.round(clamp(length * 1000 / width, 1000, 5000))
}

// Nothing here touches Qt, so the whole file also loads under node and the
// tests in tests/model-test.js exercise it directly. QML's .js import ignores
// this block.
if (typeof module !== "undefined") {
  module.exports = {
    isSpotify: isSpotify,
    metadataUrl: metadataUrl,
    urlHost: urlHost,
    isYoutubePageUrl: isYoutubePageUrl,
    youtubeWindowTitleMatches: youtubeWindowTitleMatches,
    isYoutube: isYoutube,
    sourceKind: sourceKind,
    findSource: findSource,
    findSpotify: findSpotify,
    spotifyWebApp: spotifyWebApp,
    findSpotifyWebWindow: findSpotifyWebWindow,
    isSpotifyWeb: isSpotifyWeb,
    barSurfaceShown: barSurfaceShown,
    findYoutube: findYoutube,
    trackFieldLimit: trackFieldLimit,
    trackField: trackField,
    barLabel: barLabel,
    tooltipTitleLimit: tooltipTitleLimit,
    tooltipArtistLimit: tooltipArtistLimit,
    tooltipField: tooltipField,
    literalTooltip: literalTooltip,
    tooltipLabel: tooltipLabel,
    hasTrackInformation: hasTrackInformation,
    hasDisplayableTrack: hasDisplayableTrack,
    shouldShowWidget: shouldShowWidget,
    formatTime: formatTime,
    artHostAllowed: artHostAllowed,
    artProbeTarget: artProbeTarget,
    artProbeArgs: artProbeArgs,
    artProbeFailure: artProbeFailure,
    parseArtProbe: parseArtProbe,
    fileUrl: fileUrl,
    pickDominant: pickDominant,
    scrimAlpha: scrimAlpha,
    artBrightness: artBrightness,
    ensureContrast: ensureContrast,
    luminance: luminance,
    toHsl: toHsl,
    fromHsl: fromHsl,
    normalizeHex: normalizeHex,
    initialSource: initialSource,
    reconcileSource: reconcileSource,
    progressTickInterval: progressTickInterval
  }
}
