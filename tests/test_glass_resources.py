"""Check real shader packages and offscreen glass fallback, not GPU performance."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

THEME = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/theme"


class GlassResourcesTest(unittest.TestCase):
    def test_bundled_shader_packages_are_readable(self):
        qsb = shutil.which("qsb") or "/usr/lib/qt6/bin/qsb"
        if not Path(qsb).is_file():
            self.skipTest("Qt Shader Tools qsb required")
        for stage in ("vert", "frag"):
            with self.subTest(stage=stage):
                result = subprocess.run([qsb, "-d", str(THEME / f"glass-rim.{stage}.qsb")],
                                        capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("Shader", result.stdout + result.stderr)

    def test_offscreen_no_wallpaper_has_solid_fallback(self):
        if not shutil.which("quickshell"):
            self.skipTest("Quickshell required")
        with tempfile.TemporaryDirectory(prefix="rice-glass-") as directory:
            base = Path(directory)
            material = base / "theme"
            material.mkdir()
            for name in ("GlassSurface.qml", "glass-rim.vert.qsb", "glass-rim.frag.qsb"):
                shutil.copyfile(THEME / name, material / name)
            (material / "qmldir").write_text("singleton Tokens 1.0 Tokens.qml\nGlassSurface 1.0 GlassSurface.qml\n")
            (material / "Tokens.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property color panelFill: "#222222"
    property color panelLine: "#555555"
    property real panelOpacity: 0.94
    property color text_primary: "white"
    property color text_secondary: "gray"
    property color on_accent: "black"
    property var parsedData: ({})
}
""")
            shell = base / "shell.qml"
            shell.write_text("""import QtQuick
import Quickshell
import "./theme"
ShellRoot {
    GlassSurface {
        id: glass
        width: 400; height: 32
    }
    Timer {
        interval: 50; running: true
        onTriggered: {
            if (glass.wallpaperWeight !== 0 || glass.glassWeight !== 0
                    || Math.abs(glass.color.a - 0.94) > 0.01)
                Qt.exit(1);
            else Qt.exit(73);
        }
    }
}
""")
            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                       XDG_CONFIG_HOME=str(base / "config"), XDG_CACHE_HOME=str(base / "cache"),
                       XDG_STATE_HOME=str(base / "state"))
            result = subprocess.run(["quickshell", "--path", str(shell), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=5)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 73, output)
            self.assertNotIn("ReferenceError", output)
            self.assertNotIn("TypeError", output)


if __name__ == "__main__":
    unittest.main()
