import json
import os
from pathlib import Path
import tempfile
import subprocess
import time
import unittest

import test_media_queue as backend

SHELL = backend.TESTS.parent / "config/quickshell/rice-shell"
QML = r"""
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import @SERVICES@
import @DASHBOARD@ as Dashboard

ShellRoot {
    id: root

    property int stage: 0
    property bool opened: false
    property double switchedAt: 0

    function button(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children) {
            const found = button(child, name);
            if (found) return found;
        }
        return null;
    }

    IpcHandler {
        target: "fixture"
        function metadataStarted(): void {
            if (root.stage !== 6 || drawer.tracks.length) {
                console.error("QUEUE_TEST fixture did not delay the reply");
                Qt.exit(1);
                return;
            }
            Media.choose(Media.players.find(p => p.dbusName === @UNSUPPORTED@));
            root.switchedAt = Date.now();
            root.stage = 7;
        }
    }

    FloatingWindow {
        visible: true
        implicitWidth: 380
        implicitHeight: 460

        Dashboard.PlayerCard {
            id: card
            anchors.fill: parent
            visible: !root.opened
            onRequestSideDrawer: type => {
                if (type === "media-queue") root.opened = true;
            }
        }

        Dashboard.MediaQueueDrawer {
            id: drawer
            anchors.fill: parent
            visible: root.opened
            active: root.opened
            onCloseRequested: root.opened = false
        }
    }

    Timer {
        interval: 20
        running: true
        repeat: true
        onTriggered: {
            const queue = root.button(card, "player-queue");
            const unsupported = Media.players.find(player => player.dbusName === @UNSUPPORTED@);
            const editable = Media.players.find(player => player.dbusName === @EDITABLE@);
            if (root.stage === 0 && unsupported && editable) {
                if (Media.queueEnabled !== false || Media.queueBusName || queue.visible) {
                    console.error("QUEUE_TEST queue should start disabled");
                    Qt.exit(1);
                    return;
                }
                Media.queueEnabled = true;
                Media.choose(unsupported);
                root.switchedAt = Date.now();
                root.stage = 1;
            } else if (root.stage === 1 && Date.now() - root.switchedAt >= 550) {
                if (queue.visible || !root.button(card, "player-toggle").visible) {
                    console.error("QUEUE_TEST gate failed");
                    Qt.exit(1);
                    return;
                }
                Media.choose(editable);
                root.stage = 2;
            } else if (root.stage === 2 && queue.visible) {
                queue.clicked();
                root.stage = 3;
            } else if (root.stage === 3 && drawer.tracks.length === 2) {
                const remove = root.button(drawer, "queue-remove-1");
                if (!remove || !remove.visible || !remove.enabled) return;
                remove.clicked();
                root.stage = 4;
            } else if (root.stage === 4 && drawer.tracks.length === 1) {
                drawer.closeRequested();
                console.info("QUEUE_TEST closed");
                root.switchedAt = Date.now();
                root.stage = 5;
            } else if (root.stage === 5 && Date.now() - root.switchedAt >= 650 && queue.visible) {
                if (drawer.tracks.length !== 0) {
                    console.error("QUEUE_TEST close retained rows");
                    Qt.exit(1);
                    return;
                }
                root.stage = 6;
                queue.clicked();
                console.info("QUEUE_TEST reopened");
            } else if (root.stage === 7 && Date.now() - root.switchedAt >= 650) {
                if (drawer.tracks.length !== 0 || drawer.supported) {
                    console.error("QUEUE_TEST stale rows after player switch");
                    Qt.exit(1);
                    return;
                }
                console.info("QUEUE_TEST passed");
                Qt.quit();
            }
        }
    }

    Timer {
        interval: 6500
        running: true
        onTriggered: {
            console.error("QUEUE_TEST timeout at stage", root.stage, Media.queueBusName,
                Media.activePlayer?.dbusName, card.queueAvailable, card.queueCapability?.owner,
                drawer.selectionMatches, drawer.message(), drawer.tracks.length, drawer.editable,
                drawer.selection?.busName, drawer.selection?.owner);
            Qt.exit(1);
        }
    }
}
"""


@unittest.skipUnless(backend.LAB_READY, "requires Gio and the isolated Rice lab")
class MediaQueueQmlTest(unittest.TestCase):
    launch = backend.MediaQueueTest.launch
    stop = backend.MediaQueueTest.stop
    provider = backend.MediaQueueTest.provider
    fixture = backend.MediaQueueTest.fixture
    names = backend.MediaQueueTest.names
    setUp = backend.MediaQueueTest.setUp

    def test_native_card_gate_drawer_actions_close_and_player_switch(self):
        editable, _, _ = self.provider()
        unsupported, _, _ = self.provider("unsupported")
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "shell.qml"
            source = QML.replace("@EDITABLE@", json.dumps(editable)).replace("@UNSUPPORTED@", json.dumps(unsupported))
            source = source.replace("@SERVICES@", json.dumps((SHELL / "services").as_uri()))
            source = source.replace("@DASHBOARD@", json.dumps((SHELL / "dashboard").as_uri()))
            config.write_text(source)
            process = self.launch(["bash", "-c", 'exec "$0" -p "$1" 2>&1',
                                   os.environ["RICE_TEST_QUICKSHELL"], str(config)])
            logs = []
            for _ in range(150):
                try:
                    line = process.line(timeout=8)
                except (AssertionError, backend.queue.Empty) as error:
                    self.fail(f"{error}\n{''.join(logs)}")
                logs.append(line)
                if "QUEUE_TEST closed" in line:
                    reads, actions = self.fixture(editable, "Stats")
                    self.assertEqual(actions, 1)
                    self.fixture(editable, "HoldMetadata", backend.GLib.Variant("(u)", (450,)))
                    self.fixture(editable, "Burst")
                if "QUEUE_TEST reopened" in line:
                    deadline = time.monotonic() + 2
                    while self.fixture(editable, "Stats")[0] == reads and time.monotonic() < deadline:
                        time.sleep(.015)
                    self.assertEqual(self.fixture(editable, "Stats"), (reads + 1, 1))
                    subprocess.run([os.environ["RICE_TEST_QUICKSHELL"], "ipc", "--pid", str(process.process.pid),
                                    "call", "fixture", "metadataStarted"], check=True, capture_output=True, timeout=2)
                if "QUEUE_TEST passed" in line:
                    break
            self.assertIn("QUEUE_TEST passed", "".join(logs))
            self.assertEqual(process.process.wait(timeout=3), 0)
            errors = [line for line in logs if "Error:" in line and
                      any(name in line for name in ("PlayerCard.qml", "MediaQueueDrawer.qml", "Media.qml"))]
            self.assertEqual(errors, [])
            later_reads, actions = self.fixture(editable, "Stats")
            self.assertEqual(later_reads, reads + 1)
            self.assertEqual(actions, 1)
