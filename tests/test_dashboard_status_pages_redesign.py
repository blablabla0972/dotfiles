"""Exercise the production status pages in an isolated Quickshell QML host."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
DASHBOARD = ROOT / "config/quickshell/rice-shell/dashboard"
SERVICES = ROOT / "config/quickshell/rice-shell/services"
RESULT_PREFIX = "STATUS_PAGES_RESULT="


class DashboardStatusPagesRedesignTests(unittest.TestCase):
    def test_real_pages_keep_partial_telemetry_and_notification_states(self):
        quickshell = shutil.which("quickshell")
        if not quickshell:
            self.skipTest("Quickshell runtime is unavailable")

        with tempfile.TemporaryDirectory(prefix="status-pages-") as tmp:
            temp = Path(tmp)
            from qml_fixture import status_dependencies, isolated_qs_env
            status_dependencies(temp)
            system = temp / "dashboard/System.qml"
            system.write_text(system.read_text().replace("id: root", "id: root\n    readonly property int probeColumns: metricsGrid.columns", 1))
            center = temp / "dashboard/NotificationCenter.qml"
            center.write_text(center.read_text().replace("id: root", "id: root\n    readonly property Item probeEmpty: emptyState.children[0]", 1))
            (temp / "dashboard/telemetry.py").write_text(
                "import json, sys, time\n"
                "if '--processes' in sys.argv: print('[]', flush=True)\n"
                "else:\n"
                "    for cpu in (None, 37, None): print(json.dumps({'cpu_pct': cpu}), flush=True); time.sleep(.03)\n"
                "    time.sleep(10)\n"
            )
            config = temp / "config"
            config.mkdir()
            harness = temp / "status-pages.qml"
            harness.write_text(
                f'''import QtQuick
import QtQuick.Window
import Quickshell
import "./dashboard" as Pages
import "./services" as Services

Window {{
    id: host
    visible: true
    width: 724
    height: 370

    Pages.System {{
        id: systemPage
        width: host.width
        height: host.height
        visible: false
    }}

    Pages.NotificationCenter {{
        id: alertsPage
        width: host.width
        height: host.height
        visible: false
    }}

    Component.onCompleted: Services.SystemTelemetry.start()
    Timer {{
        interval: 50; running: true; repeat: true
        onTriggered: {{
        if (Services.SystemTelemetry.history.length < 3) return;
        stop();
        const startsEmpty = !alertsPage.hasNotifications;
        const emptyContent = alertsPage.probeEmpty;
        const emptyCenter = emptyContent.mapToItem(
            alertsPage, emptyContent.width / 2, emptyContent.height / 2);
        const emptyCentered = Math.abs(emptyCenter.x - alertsPage.width / 2) < 1;
        Services.DesktopControls.notificationHistory = [{{
            id: 41,
            appName: "Fixture app",
            appIcon: "",
            time: "12:34",
            summary: "Fixture summary",
            body: "Fixture body",
            actions: [], desktopEntry: ""
        }}];
        Services.DesktopControls.setDndEnabled(true);
        Qt.callLater(function() {{
            const populated = alertsPage.hasNotifications
                && alertsPage.notificationCount === 1
                && alertsPage.dndActive;
            Services.DesktopControls.clearNotificationHistory();
            Qt.callLater(function() {{
                console.log("{RESULT_PREFIX}" + JSON.stringify({{
                    pageWidth: systemPage.width,
                    columns: systemPage.probeColumns,
                    cpuUnavailable: systemPage.cpuPct === null,
                    partialNullAccepted: Services.SystemTelemetry.validSnapshot({{ cpu_pct: null }}),
                    historySamples: systemPage.history.length,
                    startsEmpty: startsEmpty,
                    emptyCentered: emptyCentered,
                    populated: populated,
                    cleared: !alertsPage.hasNotifications
                        && alertsPage.notificationCount === 0
                }}));
                Qt.quit();
            }});
        }});
        }}
    }}
}}
''',
                encoding="utf-8",
            )
            env = isolated_qs_env(temp)
            result = subprocess.run(
                [quickshell, "--path", str(harness), "--no-duplicate"],
                env=env,
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )

        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output[-4000:])
        self.assertNotIn("ReferenceError", output, output[-4000:])
        self.assertNotIn("TypeError", output, output[-4000:])
        payloads = [line.split(RESULT_PREFIX, 1)[1]
                    for line in output.splitlines() if RESULT_PREFIX in line]
        self.assertTrue(payloads, output[-4000:])
        state = json.loads(payloads[-1])
        self.assertEqual(state["columns"], 3, state)
        self.assertTrue(state["cpuUnavailable"])
        self.assertTrue(state["partialNullAccepted"])
        self.assertEqual(state["historySamples"], 3)
        self.assertTrue(state["startsEmpty"])
        self.assertTrue(state["emptyCentered"], state)
        self.assertTrue(state["populated"])
        self.assertTrue(state["cleared"])


if __name__ == "__main__":
    unittest.main()
