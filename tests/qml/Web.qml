import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "harness"
import "plugin" as Media

// Spotify's web player (run by tests/web-runtime.py). A scripted Chromium
// player plays on the private session bus; the widget reads the real MPRIS
// list and a stand-in for the compositor's windows. The player is Spotify
// only next to the open.spotify.com web-app window and while its track is
// the one that window names; another tab's media of the same browser never
// is, and a native client is not required.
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

  FloatingWindow {
    implicitWidth: 1280
    implicitHeight: 720
    color: "black"
    ScreenSim {
      id: sim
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

  function browserPlayer() {
    var list = panel.players
    for (var i = 0; i < list.length; i++)
      if (String(list[i].dbusName) === "org.mpris.MediaPlayer2.chromium.instance4242")
        return list[i]
    return null
  }

  function noPlayer() {
    eq(panel.spotifyOpen, false, "no Spotify before anything plays")
    console.log("FOAMY WAITING FOR PLAYER")
    wait.waitFor(function () {
      var p = shell.browserPlayer()
      return p !== null && p.trackTitle === "Instant Crush" && p.isPlaying
    }, 60000, withoutWindow, "the browser player arrives")
  }

  // Without the web app's window, the browser's media is any tab's.
  function withoutWindow() {
    eq(panel.spotifyOpen, false, "a browser player alone is not Spotify")
    eq(panel.live, false, "and nothing is controllable")
    panel.toplevelModel = {
      values: [webWindow]
    }
    wait.waitFor(function () {
      return panel.live
    }, 10000, withWindow, "next to the web app's window, the player is Spotify")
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
    eq(JSON.stringify(recordingBar.ran), JSON.stringify(["omarchy launch spotify"]), "launch hands Omarchy its launch-or-focus command")
    // The window names something else: the player can no longer be shown as
    // Spotify's, but Spotify is still open.
    webWindow.title = "Spotify – Web Player"
    eq(panel.live, false, "a window title that names no track: nothing to control")
    eq(panel.spotifyOpen, true, "Spotify's window is still open")
    eq(panel.tooltipText, "Nothing playing", "the tooltip says nothing plays")
    webWindow.title = "Instant Crush • Daft Punk"
    eq(panel.live, true, "the track's title again: Spotify")
    // Another tab of the same browser takes the media session.
    var player = panel.player
    player.next()
    wait.waitFor(function () {
      var p = shell.browserPlayer()
      return p !== null && p.trackTitle === "Other video"
    }, 10000, otherTab, "the fake moves to another tab's video")
  }

  function otherTab() {
    eq(panel.live, false, "another tab's video is not Spotify")
    eq(panel.trackTitle, "", "and its title is not shown")
    eq(panel.spotifyOpen, true, "the web app stays open")
    panel.toplevelModel = {
      values: []
    }
    eq(panel.spotifyOpen, false, "the web app closed: Spotify is not running")
    finish()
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
