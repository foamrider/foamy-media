// Browser setup suggestions use live windows and MPRIS names. The plugin only
// matches and focuses the YouTube web app (it never starts a browser), so a
// suggestion is the window's app ID and the MPRIS name its browser plays
// under. An unknown or ambiguous name stays unset so an existing setting is
// not guessed over.
function family(value) {
  return String(value || "").toLowerCase().replace(/\.desktop$/, "")
    .replace(/^(google-|org\.)/, "").replace(/-(stable|browser)$/, "")
    .replace(/^(?:msedge|microsoft-edge)(?:-beta|-dev)?$/, "edge")
}
function webApp(appId) {
  var match = /^([A-Za-z0-9._+-]+)-youtube\.com__-(.+)$/.exec(String(appId || ""))
  if (!match || /[\x00-\x1f\x7f]/.test(match[2])) return null
  return {browser:match[1], profile:match[2]}
}
// A readable browser and profile summary replaces raw app IDs in the window
// picker. Chromium sanitises the space of its "Profile N" directories to
// "Profile_N" in app IDs; that one form is shown as the directory name.
function description(appId) {
  var app = webApp(appId)
  if (!app) return ""
  var browser = family(app.browser)
  var profile = /^Profile_[0-9]+$/.test(app.profile) ? app.profile.replace("_", " ") : app.profile
  return browser.charAt(0).toUpperCase() + browser.slice(1) + " · " + profile
}
// The MPRIS name families a web-app window's browser can play under.
// Chromium and Google Chrome both name the window "chrome-<host>__-<profile>"
// (Omarchy's omarchy-webapp-window-class prints that form), but Chromium
// publishes MPRIS as "chromium" and Chrome as "chrome", so a chrome window
// matches either. Both running at once stays ambiguous (suggestion()).
function playerFamilies(browserFamily) {
  return browserFamily === "chrome" ? ["chrome", "chromium"] : [browserFamily]
}
// Native Chromium and Vivaldi put getpid() in their MPRIS instance names.
// Other providers can name instances independently of their process.
function nativePlayerPid(name) {
  if (typeof name !== "string" || name.length > 255) return 0
  var match = /^org\.mpris\.MediaPlayer2\.(?:chromium|vivaldi)\.instance([1-9][0-9]{0,9})$/.exec(name)
  return match ? Number(match[1]) : 0
}

function youtubeWindowOwner(target, windows, clients, browserName, titleMatches) {
  var pids = new Map()
  for (var client of clients) {
    var pid = client.lastIpcObject && client.lastIpcObject.pid
    if (client.wayland && Number.isInteger(pid) && pid > 0) pids.set(client.wayland, pid)
  }
  var targetPid = pids.get(target)
  var app = webApp(target.appId)
  var browser = family(browserName)
  var rivals = []
  for (var other of windows) {
    if (other === target) continue
    var id = typeof other.appId === "string" && other.appId.length <= 200 ? other.appId : ""
    var otherApp = webApp(id)
    var otherBrowser = family(otherApp ? otherApp.browser : id)
    var sameBrowser = id === target.appId || playerFamilies(otherBrowser).indexOf(browser) !== -1
      || (app && otherBrowser === family(app.browser))
    // Omarchy gives Chromium --app windows a host and profile in their ID.
    var appWindow = /^[A-Za-z0-9._+-]+-[A-Za-z0-9.-]+\.[A-Za-z0-9-]+__-[^\x00-\x1f\x7f]+$/.test(id)
    rivals.push({window:other, pid:pids.get(other), sameBrowser:sameBrowser, appWindow:appWindow})
  }

  return function(player) {
    var owner = nativePlayerPid(player.dbusName)
    if (owner && targetPid && owner !== targetPid) return false
    for (var rival of rivals) {
      if (owner && rival.pid) {
        if (owner !== rival.pid) continue
      } else if (!rival.sameBrowser && !(targetPid && targetPid === rival.pid)) continue
      // A regular browser can play a hidden tab while its title differs.
      if (!rival.appWindow || titleMatches(player, rival.window.title)) return false
    }
    return true
  }
}

// Omarchy opens Spotify as an --app window. Keep every profile and browser:
// the current media session can belong to any of them.
function spotifyWindows(windows) {
  var result = []
  for (var i = 0; i < windows.length; i++) {
    var window = windows[i]
    var id = window && window.appId
    if (typeof id !== "string" || id.length > 200) continue
    var app = /^([A-Za-z0-9._+-]+)-open\.spotify\.com__-([^\x00-\x1f\x7f]+)$/.exec(id)
    if (app) result.push({window:window, families:playerFamilies(family(app[1]))})
  }
  return result
}

// Plasma Browser Integration reports its browser in DesktopEntry. Each
// additional instance appends its PID to the integration's bus name.
function spotifyWindowFor(windows, player) {
  var browser = ""
  if (player) {
    var name = player.dbusName
    if (typeof name !== "string" || name.length > 255) return null
    if (/^org\.mpris\.MediaPlayer2\.plasma-browser-integration(?:-[0-9]+)?$/.test(name)) {
      var entry = player.desktopEntry
      if (typeof entry !== "string" || entry.length > 255) return null
      browser = family(entry)
    } else {
      var match = /^org\.mpris\.MediaPlayer2\.([A-Za-z0-9_+-]+)(?:\.|$)/.exec(name)
      if (match) browser = family(match[1])
    }
    if (!browser) return null
  }
  var first = null
  for (var i = 0; i < windows.length; i++) {
    var app = windows[i]
    if (player && app.families.indexOf(browser) === -1) continue
    if (app.window.activated) return app.window
    if (!first) first = app.window
  }
  return first
}
function suggestion(window, players) {
  var appId = String(window && window.appId || "")
  if (appId.length > 200) return null
  var app = webApp(appId)
  if (!app) return null
  var patch = {youtubeAppId:appId}
  var families = playerFamilies(family(app.browser))
  var names = new Set()
  for (var i = 0; i < (players || []).length; i++) {
    var match = /^org\.mpris\.MediaPlayer2\.([A-Za-z0-9_+-]+)(?:\.|$)/i.exec(String(players[i].dbusName || ""))
    if (match && families.indexOf(family(match[1])) !== -1) names.add(match[1])
  }
  if (names.size === 1) patch.youtubeMprisName = names.values().next().value
  var missing = patch.youtubeMprisName ? [] : ["youtubeMprisName"]
  // The profile still identifies the row when a window supplies no usable label.
  var title = window.title
  if (typeof title !== "string" || !title || title.length > 300) title = "YouTube"
  return {id:appId, title:title, values:patch, missing:missing}
}
// The app ID in what `omarchy-webapp-window-class https://youtube.com/`
// printed (at most 512 bytes; Panel bounds the read), or "". Only one line
// naming a Chromium YouTube web app ("chrome-youtube.com__-Default") counts:
// anything else, an empty or partial answer included, gives no hint.
function omarchyAppId(text) {
  var value = String(text === undefined || text === null ? "" : text).replace(/\n$/, "")
  if (value.length > 200 || /[\x00-\x1f\x7f]/.test(value)) return ""
  var app = webApp(value)
  return app && family(app.browser) === "chrome" ? value : ""
}
// The window rows, by title. `hint` is the app ID of Omarchy's YouTube web
// app (Panel passes it only while it applies): its row comes first and is
// marked `hinted`, so one click on it sets that window.
function candidates(windows, players, hint) {
  var result = [], seen = []
  for (var i = 0; i < windows.length; i++) {
    var row = suggestion(windows[i], players)
    if (!row || seen.indexOf(row.id) !== -1) continue
    seen.push(row.id)
    row.hinted = !!hint && row.id === hint
    result.push(row)
  }
  return result.sort(function(a,b) {
    return Number(b.hinted) - Number(a.hinted) || a.title.localeCompare(b.title) || a.id.localeCompare(b.id)
  })
}
if (typeof module !== "undefined") module.exports = {spotifyWindows:spotifyWindows, spotifyWindowFor:spotifyWindowFor, description:description, webApp:webApp, suggestion:suggestion, candidates:candidates, omarchyAppId:omarchyAppId}
