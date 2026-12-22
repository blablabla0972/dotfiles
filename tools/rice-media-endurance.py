"""Measure PSS and queue reads for 30 minutes on private PipeWire and D-Bus."""
import argparse
import json
import os
from pathlib import Path
import time

import sys

TESTS = Path(__file__).resolve().parents[1] / "tests"
sys.path.insert(0, str(TESTS))
from test_audio_pipewire import AudioPipeWireTests
from media_queue_provider import PATH

PLAYER = "org.mpris.MediaPlayer2.RiceEndurance"


class Endurance(AudioPipeWireTests):
    probe = """
//@ pragma DefaultEnv QS_PIPEWIRE_IMMEDIATE_RECONNECT = 1
import QtQuick
import Quickshell
import Quickshell.Io
import "./services"
import "./dashboard"

ShellRoot {
    Component.onCompleted: Media.queueEnabled = true
    Window {
        visible: true
        width: 380; height: 460
        PlayerCard { id: player; anchors.fill: parent; visible: !drawer.active }
        MediaQueueDrawer { id: drawer; anchors.fill: parent; visible: active }
    }
    IpcHandler {
        target: "probe"
        function snapshot(): string {
            return JSON.stringify({sink: Audio.sink?.name, worker: Audio._metadataWatch.processId,
                player: player.queueAvailable, tracks: drawer.tracks.length})
        }
        function open(): void {
            Media.queueSelection = player.queueCapability
            drawer.active = true
        }
        function close(): void { drawer.active = false }
    }
}
"""

    def provider(self, method):
        return self.command("gdbus", "call", "--session", "--dest", PLAYER, "--object-path", PATH,
                            "--method", "org.rice.QueueFixture." + method).stdout

    def reads(self):
        return int(self.provider("Stats").split(",")[0].split()[-1])

    def run_workload(self, cycles):
        self.setUp()
        self.start_graph()
        self.add_node("speaker-a", "Sink")
        self.add_node("speaker-b", "Sink")
        self.start("python3", str(TESTS / "media_queue_provider.py"), PLAYER, "editable")
        worker = self.state(lambda s: s["player"] and s.get("worker", 0) > 0)["worker"]
        self.ipc("open")
        self.state(lambda s: s["tracks"] == 2)
        reads = self.reads()
        proc = Path(f"/proc/{self.shell.pid}")
        start = time.monotonic()
        for i in range(cycles + 1):
            time.sleep(max(0, start + i * 10 - time.monotonic()))
            state = self.state(lambda s: s["worker"] == worker)
            self.assertEqual((state["worker"], state["tracks"]), (worker, 2))
            self.assertEqual(self.reads(), reads + i)
            memory = {k[:-1]: int(v) for k, v, *_ in (line.split() for line in
                      (proc / "smaps_rollup").read_text().splitlines())
                      if k in ("Pss:", "SwapPss:", "Rss:")}
            print(json.dumps(dict(seconds=round(time.monotonic() - start, 2), reads=reads + i,
                                  fds=len(os.listdir(proc / "fd")), **memory)), flush=True)
            if i == cycles:
                break
            sink = "speaker-b" if i % 2 else "speaker-a"
            self.command("wpctl", "set-default", self.node_id(sink))
            self.state(lambda s: s.get("sink") == sink)
            self.provider("Burst")
        self.ipc("close")
        self.state(lambda s: s["player"] and not s["tracks"])
        self.provider("Burst")
        time.sleep(1)
        self.assertEqual(self.reads(), reads + cycles)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cycles", type=int, default=180)
    args = parser.parse_args()
    if args.cycles < 1:
        parser.error("at least one cycle required")
    lab = Endurance()
    try:
        lab.run_workload(args.cycles)
    finally:
        lab.doCleanups()
