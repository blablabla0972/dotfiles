"""Exercise the additional Rice routes and reload gate with Qt's event loop."""
import subprocess
import tempfile
import unittest
from pathlib import Path

from qml_fixture import SHELL, isolated_qs_env
from test_island_monitor_dispatch import extract_qml_block


class UpgradeRoutesTest(unittest.TestCase):
    def test_drawers_reject_unknown_names_and_preserve_toggle(self):
        source = (SHELL / "dashboard/Dashboard.qml").read_text()
        toggle = extract_qml_block(source, "function toggleSideDrawer(")
        self.run_qml(f"""
            property bool sideDrawerOpen: true
            property string activeSideDrawer: ""
            property Item drawerReturnFocus
            {toggle}
            function check() {{
                for (const name of ["file-tray", "awake", "edit-home", "capture-results", "media-queue"]) {{
                    toggleSideDrawer(" " + name.toUpperCase());
                    if (activeSideDrawer !== name) throw new Error(name);
                    toggleSideDrawer("../wifi");
                    if (activeSideDrawer !== name) throw new Error("unrecognized route");
                    toggleSideDrawer(name);
                    if (activeSideDrawer) throw new Error("not closed");
                }}
            }}
        """)

    def test_capture_needs_hidden_source_and_rechecks_recording_state(self):
        source = (SHELL / "shell.qml").read_text()
        gate = extract_qml_block(source, "QtObject {\n        id: captureGate")
        gate = gate.replace("root.", "dashboardWindow.").replace("ScreenRecorder.", "recorder.")
        gate = gate.replace("Quickshell.execDetached(command)", "captures++")
        self.run_qml(f"""
            property int captures: 0
            property int recordings: 0
            property bool interactiveModal: false
            property int modalGeneration: 1
            QtObject {{
                id: recorder
                property bool pending: false
                property bool recording: false
                property bool statusKnown: true
                function toggle() {{ recordings++; }}
            }}
            QtObject {{
                id: panel
                property bool dashboardExpanded: false
                property bool dashboardShowing: true
                property bool visible: true
                property bool closing: true
                function dismiss() {{ closing = true; }}
                function dismissDashboard() {{ dashboardExpanded = false; }}
            }}
            {gate}
            function check() {{
                captureGate.waitFor(panel, ["screenshot"]);
                captureGate.finish();
                if (captures) throw new Error("before unmap");
                panel.visible = false; captureGate.finish(); captureGate.finish();
                if (captures !== 1) throw new Error("missing or duplicate");
                panel.visible = true; captureGate.waitFor(panel, ["screenshot"]);
                panel.closing = false; panel.visible = false; captureGate.finish();
                if (captures !== 1) throw new Error("stale screenshot");
                captureGate.waitFor(panel, null);
                captureGate.finish();
                if (recordings) throw new Error("during morph");
                panel.dashboardShowing = false; recorder.recording = true; captureGate.finish();
                if (recordings) throw new Error("stopped a different recording");
                panel.dashboardShowing = true; recorder.recording = false;
                captureGate.waitFor(panel, null); panel.dashboardShowing = false; captureGate.finish();
                if (recordings !== 1) throw new Error("missing recording");
                panel.dashboardShowing = true; captureGate.waitFor(panel, null); modalGeneration++;
                panel.dashboardShowing = false; captureGate.finish();
                if (recordings !== 1) throw new Error("new modal");
            }}
        """)

    def test_drag_rechecks_theme_readiness_before_single_reload(self):
        source = (SHELL / "shell.qml").read_text()
        gate = extract_qml_block(source, "function onReloadRequested()").replace("Quickshell.reload(false)", "reloads++")
        release = extract_qml_block(source, "function resumeReload()")
        self.run_qml(f"""
            property bool reloadAfterDrag: false
            property int reloads: 0
            property int rechecks: 0
            property var fileDrag: ({{busy:true}})
            function requestShellReload() {{ rechecks++; onReloadRequested(); }}
            {gate}
            {release.replace('ThemeCommandQueue.requestShellReload()', 'requestShellReload()')}
            function check() {{
                onReloadRequested(); onReloadRequested(); resumeReload();
                if (reloads || !reloadAfterDrag) throw new Error("reloaded inside drag");
                fileDrag = ({{busy:false}});
                resumeReload(); resumeReload();
                if (reloads !== 1 || rechecks !== 1 || reloadAfterDrag) throw new Error("lost reload");
            }}
        """)

    def run_qml(self, content):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / "IslandState.js").write_bytes((SHELL / "island/IslandState.js").read_bytes())
            main = p / "check.qml"
            main.write_text('import QtQuick\nimport "IslandState.js" as IslandState\nItem { id: dashboardWindow\n'
                            + content + """
                Component.onCompleted: Qt.callLater(() => {
                    try { check(); Qt.exit(19); } catch (e) { console.error(e); Qt.exit(1); }
                })
            }""")
            r = subprocess.run(["qml6", "-f", str(main), "--quit-after", "2500"], env=isolated_qs_env(p),
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=5)
            self.assertEqual(r.returncode, 19, r.stdout[-900:])
