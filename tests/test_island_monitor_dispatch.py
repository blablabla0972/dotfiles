"""Exercise production Island IPC dispatch with two simulated monitors."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SHELL = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/shell.qml"


def extract_qml_block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"unterminated QML block: {marker}")


@unittest.skipUnless(shutil.which("qml6"), "qml6 required")
class IslandMonitorDispatchTest(unittest.TestCase):
    def test_activity_registry_uses_global_outputs(self):
        source = SHELL.read_text()
        registry = extract_qml_block(source, "    LiveActivities {")
        self.assertIn("Quickshell.screens.map(screen => screen.name)", registry)
        self.assertEqual(source.count("    LiveActivities {"), 1)
        self.assertIn("activities: liveActivityRegistry.activities", source)

    def test_feedback_only_appears_on_focused_monitor(self):
        source = SHELL.read_text()
        instance_fn = extract_qml_block(source, "    function instanceOnScreen(")
        instance_fn += "\n" + extract_qml_block(source, "    function dispatchOsd(")
        feedback_fns = source[source.index("        function islandOsd("):
                              source.index("        function toggleLauncher()")]
        audio_connection = extract_qml_block(source, "Connections {\n        target: Audio")
        audio_connection = audio_connection.replace("target: Audio", "target: root.audio")

        # Replace the external Hyprland singleton with an isolated test object.
        instance_fn = instance_fn.replace("Hyprland.focusedMonitor", "fakeHyprland.focusedMonitor")
        self.assertIn("fakeHyprland.focusedMonitor", instance_fn)
        self.assertEqual(feedback_fns.count("root.instanceOnScreen(islandInstances, null)"), 2)

        harness = """import QtQuick
Item {
    id: root
    property var islandInstances: [left, right]
    property QtObject audio: QtObject {
        signal osdRequested(string icon, real progress)
        signal volumeChanged()
        signal changeBusyChanged()
        signal micMuteChangedByBackend(bool muted)
    }
    QtObject { id: launcherVolume; function acknowledge() {} }
    QtObject { id: presentationState; property bool blocked: false; function allowsOsd(kind) { return !blocked; } }
    QtObject {
        id: fakeHyprland
        property var focusedMonitor: ({ name: "DP-2" })
    }
    QtObject {
        id: left
        property var targetScreen: ({ name: "HDMI-A-1" })
        property int osds: 0
        property int alerts: 0
        property real lastProgress: -1
        property string lastKind: ""
        function triggerOsd(icon, progress, kind) { osds++; lastProgress = progress; lastKind = kind; }
        function hasNotification(notificationId) { return false; }
        function triggerNotification(summary, body, app, icon, notificationId, actions) { alerts++; }
    }
    QtObject {
        id: right
        property var targetScreen: ({ name: "DP-2" })
        property int osds: 0
        property int alerts: 0
        property real lastProgress: -1
        property string lastKind: ""
        function triggerOsd(icon, progress, kind) { osds++; lastProgress = progress; lastKind = kind; }
        function hasNotification(notificationId) { return false; }
        function triggerNotification(summary, body, app, icon, notificationId, actions) { alerts++; }
    }
""" + instance_fn + """
    QtObject {
        id: riceIpc
""" + feedback_fns + """
    }
""" + audio_connection + """
    function check(ok, message) {
        if (!ok) { console.error("MONITOR_DISPATCH_FAIL: " + message); Qt.exit(1); throw new Error(message); }
    }
    Component.onCompleted: Qt.callLater(() => {
        audio.osdRequested("volume", 1.25);
        check(left.osds === 0 && right.osds === 1, "Audio signal did not target focused monitor once");
        check(right.lastProgress === 1.25 && right.lastKind === "volume", "Audio OSD data was altered");

        presentationState.blocked = true;
        audio.osdRequested("volume", 0.8);
        check(right.osds === 1, "Presentation mode must suppress OSD");
        presentationState.blocked = false;
        riceIpc.islandOsd("brightness", 0.65);
        riceIpc.islandNotify("Error", "details");
        riceIpc.islandNotification(42, "Hello", "body", "app", "icon", "[]");
        for (const invalid of ["{", "{}", "null", " ".repeat(16385),
                JSON.stringify(Array(17).fill({id:"a", text:"b"})),
                JSON.stringify([{id:"a", text:"b".repeat(257)}])])
            check(!riceIpc.islandNotification(42, "Test", "", "", "", invalid), "invalid actions");
        check(!riceIpc.islandNotify("a".repeat(513), ""), "oversize title");
        check(!riceIpc.islandNotification(42, "", "b".repeat(4097), "", "", "[]"), "oversize body");
        check(left.osds === 0 && left.alerts === 0, "unfocused monitor received feedback");
        check(right.osds === 2 && right.alerts === 2, "focused monitor missed feedback");

        fakeHyprland.focusedMonitor = { name: "HDMI-A-1" };
        audio.osdRequested("volume", 0.3);
        check(left.osds === 1 && right.osds === 2, "Audio focus switch failed");
        check(left.lastProgress === 0.3 && left.lastKind === "volume", "switched Audio OSD targeted wrong state");

        riceIpc.islandOsd("volume", 0.3);
        riceIpc.islandNotification(42, "Hello", "body", "app", "icon", "[]");
        check(left.osds === 2 && left.alerts === 1, "focus switch failed");
        check(right.osds === 2 && right.alerts === 2, "previous monitor received feedback");

        fakeHyprland.focusedMonitor = null;
        riceIpc.islandNotify("Fallback", "body");
        check(left.alerts === 2 && right.alerts === 2, "fallback must target one monitor");
        root.islandInstances = [];
        riceIpc.islandOsd("brightness", 0.9);
        riceIpc.islandNotification(43, "None", "body", "app", "icon", "[]");
        check(left.osds === 2 && right.osds === 2, "detached monitors received feedback");
        Qt.exit(73);
    });
}
"""
        with tempfile.TemporaryDirectory(prefix="rice-island-monitors-") as tmp:
            path = Path(tmp) / "Main.qml"
            path.write_text(harness)
            env = os.environ.copy()
            env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
            result = subprocess.run(
                ["qml6", "-f", str(path), "--quit-after", "3000"],
                env=env, capture_output=True, text=True, timeout=6,
            )
            self.assertEqual(result.returncode, 73, (result.stdout + result.stderr)[-2000:])


if __name__ == "__main__":
    unittest.main()
