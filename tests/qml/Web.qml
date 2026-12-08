import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "harness"
import "plugin" as Media

// Read both private-bus players through Quickshell. They have identical
// track metadata. Only the integration can identify its active tab.
ShellRoot {
  id: shell
  readonly property string host: Quickshell.env("FOAMY_HOST")
  property int checks: 0
  property int failures: 0

  function check(ok, label) {
    checks++
    if (!ok) {
      failures++
      console.log("FOAMY FAIL web " + label)
    }
  }
  function eq(actual, expected, label) {
    check(actual === expected, label + ": got " + JSON.stringify(actual) + ", expected " + JSON.stringify(expected))
  }

  MockBar {
    id: recordingBar
    moduleName: "foamy.media"
    property var ran: []
    function run(command) {
      ran = ran.concat([String(command)])
    }
  }

  // The web app's window as ToplevelManager lists it.
  QtObject {
    id: webWindow
    property string appId: "chrome-open.spotify.com__-Default"
    property string title: "Instant Crush • Daft Punk"
    property int activations: 0
    function activate() {
      activations++
    }
  }

  QtObject {
    id: otherWindow
    property string appId: "brave-open.spotify.com__-Profile_2"
    property string title: "Instant Crush • Daft Punk"
    property int activations: 0
    function activate() {
      activations++
    }
  }

  FloatingWindow {
    implicitWidth: 1280
    implicitHeight: 720
    color: "black"
    ScreenSim {
      id: sim
    }
    Media.MediaView {
      id: view
      y: 80
      width: 420
      media: panel
    }
    Media.Panel {
      id: panel
      y: 4
      x: 400
      bar: recordingBar
      moduleName: "foamy.media"
      toplevelModel: ({
          values: []
        })
      settings: ({
          id: "foamy.media",
          hideWhenClosed: false
        })
    }
  }

  FoamyWait {
    id: wait
  }
  Component.onCompleted: Qt.callLater(noPlayer)

  function busPlayer(name) {
    var list = panel.players
    for (var i = 0; i < list.length; i++)
      if (String(list[i].dbusName) === name)
        return list[i]
    return null
  }

  function noPlayer() {
    eq(panel.spotifyOpen, false, "no Spotify before anything plays")
    console.log("FOAMY WAITING FOR PLAYER")
    wait.waitFor(function () {
      var p = shell.busPlayer("org.mpris.MediaPlayer2.chromium.instance4242")
      var bridge = shell.busPlayer("org.mpris.MediaPlayer2.plasma-browser-integration-4243")
      return p && bridge && p.trackTitle === "Instant Crush" && bridge.trackTitle === p.trackTitle
    }, 10000, withoutWindow, "both browser players arrive")
  }

  function checkUnavailable(label) {
    eq(panel.live, false, label + ": no playback target")
    eq(panel.statusObject().running, true, label + ": Spotify is open")
    eq(panel.tooltipText, "Playback controls unavailable", label + ": honest about unknown playback")
    eq(view.stops.join(","), "settings,tab:spotify,launch", label + ": the popup offers Show Spotify")
    eq(panel.statusObject().title, "", label + ": no other tab's track")
    eq(panel.playPause(), false, label + ": play/pause only shows the app")
    eq(panel.skipNext(), false, label + ": no next")
    eq(panel.skipPrevious(), false, label + ": no previous")
    eq(panel.seekBy(5), false, label + ": no seek")
    eq(panel.nudgeVolume(0.1), false, label + ": no volume")
    eq(panel.toggleShuffle(), false, label + ": no shuffle")
    eq(panel.cycleLoop(), false, label + ": no repeat")
  }

  function withoutWindow() {
    eq(panel.spotifyOpen, false, "a browser player alone is not Spotify")
    panel.toplevelModel = {
      values: [webWindow, otherWindow]
    }
    checkUnavailable("same title in the Spotify window and another origin")
    eq(webWindow.activations, 1, "play/pause showed an open Spotify window")
    // The integration now reports the Spotify tab. Only this fixture step
    // drives the bridge directly. The next step goes through the widget.
    panel.toplevelModel = {
      values: [otherWindow, webWindow]
    }
    shell.busPlayer("org.mpris.MediaPlayer2.plasma-browser-integration-4243").next()
    wait.waitFor(function () {
      return panel.live && panel.player.dbusName === "org.mpris.MediaPlayer2.plasma-browser-integration-4243"
    }, 3000, withWindow, "match the second browser's web app")
  }

  function withWindow() {
    eq(panel.sourceKind, "spotify", "the source is Spotify")
    eq(panel.spotifyWeb, true, "the web player stands in for the native client")
    eq(panel.trackTitle, "Instant Crush", "its title")
    eq(panel.trackArtist, "Daft Punk", "its artist")
    eq(panel.playing, true, "it plays")
    eq(panel.shown, true, "the widget shows")
    eq(panel.shuffleSupported, false, "no shuffle: the browser ignores it")
    eq(panel.loopSupported, false, "no repeat: the browser ignores it")
    eq(panel.statusObject().running, true, "IPC status says Spotify runs")
    eq(panel.statusObject().title, "Instant Crush", "and names the track")
    // The bar entry as drawn, for a look (web-runtime.py keeps it).
    var grabbed = panel.grabToImage(function (result) {
      shell.check(result.saveToFile(Quickshell.env("FOAMY_OUT") + "/web-bar.png"), "the bar entry is saved")
      shell.afterGrab()
    }, Qt.size(panel.width * 2, panel.height * 2))
    check(grabbed, "the bar entry can be drawn")
  }

  function afterGrab() {
    panel.launch()
    eq(webWindow.activations, 2, "Show raises the matching browser's window")
    eq(otherWindow.activations, 0, "the other browser keeps its place")
    eq(recordingBar.ran.length, 0, "no new app was launched")
    eq(panel.playPause(), true, "pause the identified Spotify page")
    wait.waitFor(function () {
      var bridge = shell.busPlayer("org.mpris.MediaPlayer2.plasma-browser-integration-4243")
      return bridge && !bridge.isPlaying && !bridge.trackTitle
    }, 3000, paused, "the provider pauses and clears its track title")
  }

  function paused() {
    webWindow.title = "Spotify – Web Player"
    panel.settings = {
      id: "foamy.media",
      hideWhenClosed: true
    }
    eq(panel.live, true, "the paused page URL still identifies Spotify")
    eq(panel.shown, true, "the identified paused session keeps its bar entry")
    eq(panel.tooltipText, "Paused", "status survives empty display fields")
    eq(panel.playPause(), true, "Play works with the idle window title")
    wait.waitFor(function () {
      return panel.playing
    }, 3000, resumed, "the identified page resumed")
  }

  function resumed() {
    webWindow.title = "Instant Crush • Daft Punk"
    eq(panel.skipNext(), true, "the identified player receives Next")
    wait.waitFor(function () {
      var bridge = shell.busPlayer("org.mpris.MediaPlayer2.plasma-browser-integration-4243")
      return bridge && !bridge.metadata["xesam:url"]
    }, 3000, otherTab, "the active session no longer exposes its origin")
  }

  function otherTab() {
    checkUnavailable("origin withdrawn with the same track, title, and artist")
    panel.toplevelModel = {
      values: []
    }
    eq(panel.spotifyOpen, false, "the web app closed: Spotify is not running")
    checkYoutubeTransport()
    finish()
  }

  function setWindowPids(appPid, otherPid) {
    panel.hyprlandModel = {
      values: [
        {
          wayland: webWindow,
          lastIpcObject: {
            pid: appPid
          }
        },
        {
          wayland: otherWindow,
          lastIpcObject: {
            pid: otherPid
          }
        }
      ]
    }
  }

  function checkYoutubeTransport() {
    webWindow.appId = "chrome-youtube.com__-Default"
    webWindow.title = "Instant Crush - YouTube"
    otherWindow.appId = "firefox"
    otherWindow.title = webWindow.title + " — Mozilla Firefox"
    panel.settings = {
      id: "foamy.media",
      youtubeAppId: webWindow.appId,
      youtubeMprisName: "chromium"
    }
    panel.toplevelModel = {
      values: [otherWindow, webWindow]
    }
    setWindowPids(4242, 5000)
    panel.selectSource("youtube")
    eq(panel.skipNext(), true, "Firefox showing the same video leaves Chromium transport available")
    otherWindow.appId = "chromium"
    eq(panel.skipNext(), true, "a different Chromium process leaves the app controllable")
    otherWindow.title = "Inbox - Chromium"
    setWindowPids(4242, 4242)
    eq(panel.skipPrevious(), false, "a background tab in the app's browser process could own playback")
    setWindowPids(5000, 4242)
    eq(panel.skipPrevious(), false, "the browser player belongs to the other process")
    panel.hyprlandModel = {
      values: []
    }
    eq(panel.skipPrevious(), false, "without compositor PIDs a Chromium window could own playback")
    otherWindow.appId = "firefox"
    otherWindow.title = webWindow.title
    eq(panel.skipNext(), true, "without compositor PIDs Firefox does not claim Chromium transport")
  }

  function finish() {
    console.log("FOAMY RESULT " + host + " " + checks + " checks, " + failures + " failures")
    finishTimer.start()
  }
  Timer {
    id: finishTimer
    interval: 500
    onTriggered: {
      console.log("FOAMY DONE")
      Qt.quit()
    }
  }
}
