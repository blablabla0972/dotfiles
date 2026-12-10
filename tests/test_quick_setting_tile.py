"""Native pointer and keyboard regression for Control Center tiles."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


DASHBOARD = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dashboard"
RUNNER = shutil.which("qmltestrunner") or shutil.which("/usr/lib/qt6/bin/qmltestrunner")


@unittest.skipUnless(RUNNER, "Qt Quick Test runner required")
class QuickSettingTileTests(unittest.TestCase):
    def test_tile_routes_primary_and_secondary_actions(self):
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)
            for name in ("QuickSettingTile.qml", "QuickSettingAction.qml"):
                shutil.copyfile(DASHBOARD / name, fixture / name)

            # Stub palette values so the test runs without the Quickshell host.
            material = fixture / "material"
            material.mkdir()
            (material / "qmldir").write_text("singleton Tokens 1.0 Tokens.qml\n")
            (material / "Tokens.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property real controlRadius: 12
    property real cardRadius: 16
    property color selectedFill: "blue"
    property color panelFill: "white"
    property color panelLine: "gray"
    property color cardLine: "gray"
    property color pressedFill: "gray"
    property color hoverFill: "gray"
    property color outline: "blue"
    property int fastMotion: 0
    property int spaceSm: 8
    property int spaceXs: 4
    property color accent: "blue"
    property color cardFill: "gray"
    property color on_accent: "white"
    property color text_secondary: "gray"
    property color text_primary: "black"
    property string iconFamily: ""
    property string fontFamily: ""
    property int textSmall: 12
}
""")
            test = fixture / "tst_tile.qml"
            test.write_text("""import QtQuick
import QtTest

TestCase {
    name: "QuickSettingTile"
    when: windowShown
    visible: true
    width: 160
    height: 80

    QuickSettingTile {
        id: tile
        width: 160
        height: 56
        hasDetails: true
        label: "Wi-Fi"
    }

    SignalSpy { id: activation; target: tile; signalName: "activated" }
    SignalSpy { id: details; target: tile; signalName: "detailsRequested" }

    function test_clicksAndKeyboard() {
        mouseClick(tile, tile.width - 12, 28, Qt.LeftButton);
        compare(activation.count, 1);
        compare(details.count, 0);

        mouseClick(tile, 12, 28, Qt.RightButton);
        compare(activation.count, 1);
        compare(details.count, 1);

        tile.available = false;
        mouseClick(tile, 12, 28, Qt.LeftButton);
        compare(activation.count, 1);
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        compare(details.count, 2);
    }
}
""")
            result = subprocess.run(
                [RUNNER, "-input", str(test)], env={**os.environ, "QT_QPA_PLATFORM": "offscreen"},
                capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
