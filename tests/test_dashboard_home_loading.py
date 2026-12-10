"""Native QML regression check for Dashboard Home loading across open and close."""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


DASHBOARD = (
    Path(__file__).resolve().parents[1]
    / "config/quickshell/rice-shell/dashboard/Dashboard.qml"
)


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell native runtime required")
class DashboardHomeLoadingTest(unittest.TestCase):
    def test_home_loading_waits_for_opening_swaps_and_resets_after_close(self):
        source = DASHBOARD.read_text()
        timing = source.split("    property real revealProgress: 0\n", 1)[1]
        timing = timing.split("    readonly property real headerReveal:", 1)[0]
        reduced = source[source.index("    onReduceMotionChanged:") : source.index("    property string activeSideDrawer")]
        opened = source[source.index("    onExpandedChanged:") : source.index("    Keys.onEscapePressed:")]
        loader = re.search(r"id: homeLoader\b(?P<properties>.*?)sourceComponent:", source, re.S)
        self.assertIsNotNone(loader)
        qml = """pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import Quickshell

ShellRoot {
    Window {
        id: window
        visible: true
        width: 120
        height: 80

        Item {
            id: dashboardWindow
            property bool expanded: false
            property bool closing: false
            property bool reduceMotion: false
            property real revealProgress: 0
            property real tabEntranceProgress: 1
            property string currentTab: "Home"
            visible: expanded || closing
            NumberAnimation { id: tabEntrance }

            @@TIMING@@
            @@REDUCED@@
            @@OPENED@@
            Loader {
                id: homeLoader
                @@PROPERTIES@@
                sourceComponent: Item {}
            }

            function expect(active: bool, reason: string): void {
                if (homeLoader.active !== active)
                    throw new Error(reason);
            }

            Component.onCompleted: Qt.callLater(() => {
                try {
                    expect(false, "Home loaded at idle");
                    expanded = true;
                    expect(false, "Home loaded with the initial opening");
                    window.frameSwapped();
                    expect(false, "Home loaded after a single swap");
                    closing = true;
                    expanded = false;
                    window.frameSwapped();
                    expect(false, "A closing swap started Home loading");
                    expanded = true;
                    closing = false;
                    window.frameSwapped();
                    expect(true, "The second opening swap did not start Home");
                    closing = true;
                    expanded = false;
                    expect(true, "Home was unloaded before the close finished");
                    expanded = true;
                    closing = false;
                    expect(true, "An interrupted close unloaded Home");

                    currentTab = "System";
                    expect(false, "Home stayed loaded off its tab");
                    currentTab = "Home";
                    expect(true, "Returning to Home waited for opening swaps");
                    expanded = false;
                    expect(false, "Home remained loaded after close");

                    expanded = true;
                    expect(false, "A new opening reused the old frame count");
                    reduceMotion = true;
                    expect(true, "Reduced motion delayed Home");
                    reduceMotion = false;
                    expect(true, "Disabling reduced motion unloaded Home");
                    expanded = false;
                    reduceMotion = true;
                    expanded = true;
                    expect(true, "A reduced-motion open did not start Home");
                    console.log("HOME_LOADING_OK");
                    Qt.quit();
                } catch (error) {
                    console.error(error);
                    Qt.exit(1);
                }
            })
        }
    }
}
"""
        qml = qml.replace("@@TIMING@@", timing).replace("@@REDUCED@@", reduced)
        qml = qml.replace("@@OPENED@@", opened).replace("@@PROPERTIES@@", loader["properties"])
        with tempfile.TemporaryDirectory(prefix="dashboard-home-loading-") as directory:
            shell = Path(directory) / "shell.qml"
            shell.write_text(qml)
            result = subprocess.run(
                ["quickshell", "--path", str(shell), "--no-color"],
                env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software"),
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                timeout=8,
            )
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("HOME_LOADING_OK", result.stdout)
        self.assertNotIn("Binding loop", result.stdout)

