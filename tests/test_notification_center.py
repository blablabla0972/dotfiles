"""Smoke-test the actual Notifications tab using an isolated Qt QML engine."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


CENTER_QML = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dashboard/NotificationCenter.qml"


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
class NotificationCenterTest(unittest.TestCase):
    def test_history_list_and_clear_all(self):
        with tempfile.TemporaryDirectory(prefix="rice-notification-center-") as tmp:
            base = Path(tmp)
            for folder in ("dashboard", "theme", "services"):
                (base / folder).mkdir()

            source = CENTER_QML.read_text()
            self.assertEqual(source.count("textFormat: Text.PlainText"), 4)
            self.assertIn("id: notificationList", source)
            (base / "dashboard/NotificationCenter.qml").write_text(
                source.replace("    ColumnLayout {", "    readonly property alias probeList: notificationList\n\n    ColumnLayout {", 1)
            )
            (base / "theme/qmldir").write_text("singleton Tokens 1.0 Tokens.qml\n")
            (base / "theme/Tokens.qml").write_text(
                "pragma Singleton\nimport QtQuick\nQtObject {\n" +
                "\n".join(f'property color {name}: "#8799ab"' for name in
                           ("surface", "surface_high", "surface_low", "outline", "accent",
                            "text_primary", "text_secondary")) + "\n}\n"
            )
            (base / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\n")
            (base / "services/DesktopControls.qml").write_text('''pragma Singleton
import QtQuick
QtObject {
    property bool doNotDisturb: false
    property string dndReason: doNotDisturb ? "Manual" : ""
    function setDndEnabled(value) { doNotDisturb = value; }
    property var notificationHistory: [
        { id: 1, summary: "Mail", body: "One", appName: "Inbox", time: "12:00", appIcon: "", actions: [], active: false },
        { id: 2, summary: "Update", body: "Two", appName: "", time: "12:01", appIcon: "", actions: [], active: false }
    ]
    function clearNotificationHistory() { notificationHistory = []; }
}
''')
            from qml_fixture import offline_material, copy_component
            offline_material(base)
            copy_component(base, "dashboard/AlertButton.qml")
            copy_component(base, "settings/Registry.js")
            copy_component(base, "services/NotificationPolicy.js")
            copy_component(base, "launcher/LauncherSearch.js")
            (base / "Main.qml").write_text('''import QtQuick
import "./dashboard"
import "./services"
import Quickshell
Window {
    visible: true
    width: 760; height: 440
    NotificationCenter { id: center; anchors.fill: parent }
    Timer {
        interval: 160; running: true
        onTriggered: {
            if (center.probeList.count !== 3) {
                console.error("NOTIFICATION_CENTER_FAIL: list did not display two alerts");
                Qt.exit(1);
                return;
            }
            const group = center.probeList.itemAtIndex(0);
            if (!group) {
                console.error("NOTIFICATION_CENTER_FAIL: app group delegate is missing");
                Qt.exit(1);
                return;
            }
            center.expandedGroups = { "app:inbox": true };
            DesktopControls.notificationHistory = [
                { id: 3, summary: "Later", body: "Three", appName: "Inbox", time: "12:02", actions: [] },
                ...DesktopControls.notificationHistory
            ];
            center.probeList.forceLayout();
            if (center.probeList.count !== 4 || center.probeList.itemAtIndex(0) !== group) {
                console.error("NOTIFICATION_CENTER_FAIL: arrival rebuilt or collapsed the app group");
                Qt.exit(1);
                return;
            }
            DesktopControls.clearNotificationHistory();
            if (center.probeList.count !== 0) {
                console.error("NOTIFICATION_CENTER_FAIL: clear did not empty the list");
                Qt.exit(1);
                return;
            }
            Qt.exit(73);
        }
    }
}
''')
            from qml_fixture import isolated_qs_env
            env = isolated_qs_env(base)
            run = subprocess.run(["quickshell", "--path", str(base / "Main.qml"), "--no-color"],
                                 capture_output=True, text=True, env=env, timeout=5)
            self.assertEqual(run.returncode, 73, (run.stdout + run.stderr)[-1600:])
            self.assertNotIn("ReferenceError", run.stderr)
            self.assertNotIn("TypeError", run.stderr)


if __name__ == "__main__":
    unittest.main()
