#!/usr/bin/env python3
"""Spotify's web player on the installed Omarchy shell, offscreen.

Omarchy 4.6 opens https://open.spotify.com/ as a Chromium web app when no
native Spotify is installed. Scripted Chromium and Plasma Browser Integration
players publish the same song on a private session bus. Only the integration
publishes the active tab URL. The fixture switches its origin independently
of the song, and checks which D-Bus player received each transport command.

FOAMY_KIT (default ~/GitHub/Personal/foamy-kit) provides the harness.
FOAMY_HOST_45 and FOAMY_HOST_46 select packaged shells. Needs PyGObject and dbus-daemon."""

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
sys.path.insert(0, str(KIT / "preview"))
import harness
import hostenv

# The browser and the optional integration can publish the same track. Only
# the latter reports the active tab URL. A switch can change just that URL.
SONG = {"title": "Instant Crush", "artist": "Daft Punk", "status": "Playing"}
BROWSER = "org.mpris.MediaPlayer2.chromium.instance4242"
BRIDGE = "org.mpris.MediaPlayer2.plasma-browser-integration-4243"
BRIDGE_SONG = {**SONG, "trackId": "/org/kde/plasma/browser_integration/1337"}
SPOTIFY = {**BRIDGE_SONG, "url": "https://open.spotify.com/track/123"}
PLAYERS = {
    BROWSER: [{**SONG, "trackId": "/org/chromium/MediaPlayer2/TrackList/TrackA123", "art": "file:///tmp/test-cover"}],
    BRIDGE: [
        {**BRIDGE_SONG, "url": "https://elsewhere.test/listen"},
        {**SPOTIFY, "advanceOn": "Pause"},
        {**SPOTIFY, "status": "Paused", "title": "", "artist": "", "advanceOn": "Play"},
        SPOTIFY,
        BRIDGE_SONG,
    ],
}


def run_host(host):
    shell = (PLUGIN / "tests/qml/Web.qml").read_text()
    r = harness.Run(
        host,
        shell,
        plugin=PLUGIN,
        language="en",
        prefix="foamy-media-web-",
        fakebin={"omarchy": "#!/bin/sh\nexit 1\n"},
    )
    fakes = []
    ready = False
    try:
        r.start()
        ready = r.wait_for_log("FOAMY WAITING FOR PLAYER", 60)
        if ready:
            # On the run's private session bus, in its own process group.
            for name, tracks in PLAYERS.items():
                script = r.base / (name + ".json")
                script.write_text(json.dumps(tracks))
                with (r.base / (name + ".log")).open("w") as fake_log:
                    command = [
                        sys.executable,
                        "-I",
                        str(PLUGIN / "tests/fake-mpris.py"),
                        str(script),
                        name,
                        "Chromium",
                        "chromium",
                    ]
                    fakes.append(hostenv.ProcessGroup(command, env=r.env, stdout=fake_log, stderr=subprocess.STDOUT))
            r.wait(120)
    finally:
        for fake in fakes:
            fake.stop()
        r.stop()
    log = r.log
    result = next(
        (line.split("FOAMY RESULT ", 1)[1] for line in log.splitlines() if "FOAMY RESULT" in line), "no result"
    )
    failures = r.failures() + [f"FOAMY FAIL host command: {line}" for line in r.host_commands()]
    for name, expected in ((BROWSER, ["Next", "Next", "Next"]), (BRIDGE, ["Next", "Pause", "Play", "Next"])):
        logfile = r.base / (name + ".log")
        lines = logfile.read_text().splitlines() if logfile.exists() else []
        calls = [s.removeprefix("FAKE CALL ") for s in lines if s.startswith("FAKE CALL ")]
        if calls != expected:
            failures.append(f"FOAMY FAIL MPRIS calls to {name}: {calls} (expected {expected})")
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
    results = [run_host(host) for host in harness.available_hosts(what="Spotify web playback")]
    raise SystemExit(0 if all(results) else 1)
