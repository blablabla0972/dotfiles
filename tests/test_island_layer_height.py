"""Check the native QML layer span and delayed buffer release across reversals."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ISLAND = ROOT / "config/quickshell/rice-shell/island/Island.qml"


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell native runtime required")
class IslandLayerHeightTest(unittest.TestCase):
    def test_surface_only_grows_for_destination_and_shrinks_after_motion(self):
        source = ISLAND.read_text()
        bounds = source[
            source.index("    readonly property int dashboardLayerHeight:")
            :source.index("    onDashboardShowingChanged:")
        ]
        state = ISLAND.with_name("IslandState.js")
        qml = """pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "IslandState.js" as IslandState

ShellRoot {
    Item {
        id: islandWindow
        property QtObject targetScreen: QtObject {
            property int width: 1920
            property int height: 1080
        }
        readonly property var dashboardDimensions: IslandState.dashboardGeometry(targetScreen.width, targetScreen.height, 7)
        readonly property var dashboard: ({ drawerOffsetDistance: dashboardDimensions.sideBySide ? 156 : 0 })
        readonly property var currentDims: activeMode === IslandState.State.POWER_MENU
            ? ({ width: 512, height: 216, radius: 26 }) : IslandState.targetDimensions(activeMode)
        QtObject {
            id: islandShape
            property bool morphing: false
        }
        readonly property int trackingHeight: 160
        readonly property int topGap: 6
        readonly property int extraTopGap: 12
        readonly property real targetTopGap: activeMode === IslandState.State.OSD ? 6.52 : 6
        property string activeMode: IslandState.State.IDLE
        readonly property bool expandedCard: activeMode === IslandState.State.EXPANDED
            || activeMode === IslandState.State.ACTIVITY_EXPANDED
        property bool trayOpen: false
        property bool showingShelf: false
        property bool hasMedia: false
        property bool dashboardShowing: false
        property var samples: []
        property int step: 0

        function capsuleWidth(mode: string): real {
            return IslandState.targetDimensions(mode).width;
        }
        @@BOUNDS@@
        function sample() {
            samples.push([layerLeftMargin, capsuleCenterX, implicitWidth, implicitHeight]);
        }
        Timer {
            id: clock
            interval: 35
            running: true
            onTriggered: {
                let delay = 35;
                islandWindow.sample();
                switch (islandWindow.step++) {
                    case 0:
                        islandWindow.activeMode = IslandState.State.OSD;
                        islandShape.morphing = true;
                        break;
                    case 1:
                        islandWindow.dashboardShowing = true;
                        break;
                    case 2:
                        islandWindow.dashboardShowing = false;
                        islandWindow.activeMode = IslandState.State.IDLE;
                        break;
                    case 3:
                        islandWindow.hasMedia = true;
                        islandWindow.activeMode = IslandState.State.EXPANDED;
                        delay = 1150;
                        break;
                    case 4:
                        islandShape.morphing = false;
                        break;
                    case 5:
                        delay = 1150;
                        break;
                    case 6:
                        islandWindow.targetScreen.width = 1101;
                        break;
                    case 7:
                        islandWindow.hasMedia = false;
                        islandWindow.activeMode = IslandState.State.ACTIVITY_EXPANDED;
                        break;
                    case 8:
                        islandWindow.showingShelf = true;
                        break;
                    case 9:
                        islandWindow.hasMedia = true;
                        islandWindow.activeMode = IslandState.State.POWER_MENU;
                        break;
                    case 10:
                        console.log("LAYER_BOUNDS:" + JSON.stringify(islandWindow.samples));
                        Qt.quit();
                        return;
                }
                clock.interval = delay;
                clock.restart();
            }
        }
    }
}
""".replace("@@BOUNDS@@", bounds)
        with tempfile.TemporaryDirectory(prefix="island-bounds-") as directory:
            shutil.copy2(state, directory)
            shell = Path(directory) / "shell.qml"
            shell.write_text(qml)
            result = subprocess.run(
                ["quickshell", "--path", str(shell), "--no-color"],
                env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software"),
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=8,
            )
        self.assertEqual(result.returncode, 0, result.stdout[-1800:])
        self.assertNotIn("Binding loop", result.stdout)
        self.assertNotIn("ReferenceError", result.stdout)
        lines = [line.split("LAYER_BOUNDS:", 1)[1] for line in result.stdout.splitlines()
                 if "LAYER_BOUNDS:" in line]
        self.assertEqual(len(lines), 1, result.stdout[-1800:])
        idle, osd, dashboard, closing, reversed_motion, settled, media, narrow, activity, shelf, power = json.loads(lines[0])
        self.assertEqual(power, [*narrow[:3], 254])
        # Hyprland can scale a previous buffer as the layer resizes. A fixed
        # QML center alone cannot prevent a horizontal jump in that frame.
        for sample in (idle, osd, dashboard, closing, reversed_motion, settled, media):
            self.assertEqual(sample[:3], [248, 712, 1622], sample)
            self.assertEqual(sample[0] + sample[1], 960, sample)
        self.assertEqual((idle[3], osd[3], dashboard[3], media[3]), (46, 65, 602, 198))
        self.assertEqual(closing, dashboard)
        self.assertEqual(reversed_motion, dashboard)
        self.assertEqual(settled, dashboard)
        self.assertEqual(narrow[0] + narrow[1], 550.5)
        self.assertLessEqual(narrow[0] + narrow[2], 1101)
        self.assertEqual(activity[:3], narrow[:3])
        self.assertGreaterEqual(activity[3], 206)
        self.assertEqual(shelf[:3], activity[:3])
        self.assertEqual(shelf, activity, "The hidden shortcut bar must not reserve a layer strip")
