import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from qml_fixture import copy_component, isolated_qs_env


@unittest.skipUnless(shutil.which("qs"), "Quickshell required")
class DeviceActivitiesTest(unittest.TestCase):
    def test_device_edges_and_privacy(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            copy_component(base, "services/DeviceActivities.qml")
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"

ShellRoot {
    DeviceActivities {
        id: source
        output: "DP-1"
        quiet: false
        modalOpen: false
        percentage: 64
        powerState: "unplugged"
        connected: []
        captures: []
    }
    Timer {
        id: afterExpiry
        interval: 200
        onTriggered: {
            if (source.notice) Qt.exit(11);
            console.log("DEVICE_EDGES_OK");
            Qt.quit();
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        source.reconcile();
        if (source.notice || source.privacy.length) Qt.exit(1);
        source.powerState = "charging";
        if (source.notice.status !== "charging" || !source.notice.title.includes("64%")) Qt.exit(2);
        source.connected = [{ id: "a", title: "Headset", audio: true, level: 77 }];
        source.reconcile();
        if (source.notice.status !== "connected" || !source.notice.title.includes("77%")) Qt.exit(3);
        source.connected = [];
        source.reconcile();
        if (source.notice.status !== "disconnected") Qt.exit(4);
        const pinned = source.notice;
        source.modalOpen = true;
        source.powerState = "connected";
        if (source.notice !== pinned) Qt.exit(7);
        source.modalOpen = false;
        source.quiet = true;
        source.powerState = "charged";
        source.captures = ["microphone", "screen"];
        if (source.notice || source.privacy.length !== 1 || !source.privacy[0].subtitle.includes("Microphone")) Qt.exit(5);
        source.captures = [];
        if (source.privacy.length) Qt.exit(6);
        source.quiet = false;
        source.expiry.interval = 100;
        source.connected = [{id: "a", title: "Headset"}];
        Qt.callLater(() => {
            source.connected = [{id: "b", title: "Mouse"}, {id: "c", title: "Keyboard"}];
            Qt.callLater(() => {
                if (!["Headset", "Mouse", "Keyboard"].every(s => source.notice.subtitle.includes(s))) Qt.exit(8);
                source.connected = [];
                Qt.callLater(() => {
                    const batch = source.notice;
                    if (!batch.subtitle.includes("Mouse, Keyboard") || batch.subtitle.includes("Headset")) Qt.exit(9);
                    source.connected = [];
                    Qt.callLater(() => {
                        if (source.notice !== batch) Qt.exit(10);
                        afterExpiry.start();
                    });
                });
            });
        });
    })
}
''')
            result = subprocess.run(["qs", "-p", str(base), "--no-color"], timeout=8,
                                    env=isolated_qs_env(base), capture_output=True, text=True)
            log = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, log[-1300:])
            self.assertIn("DEVICE_EDGES_OK", log)
            self.assertNotRegex(log, r"ReferenceError|TypeError|Binding loop")
