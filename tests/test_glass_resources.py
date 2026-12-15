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

    @unittest.skipUnless(os.environ.get("RICE_PRIVATE_GLASS_TEST") == "1",
                         "requires the private Wayland rendering fixture")
    def test_scaled_wallpaper_crop_clears_corrupt_and_missing_sources(self):
        for scale in (1, 2):
            with self.subTest(scale=scale), tempfile.TemporaryDirectory(prefix="rice-glass-scale-") as directory:
                base = Path(directory)
                self.check_wallpaper_sequence(base, scale)

    def check_wallpaper_sequence(self, base, scale):
        material = base / "theme"
        material.mkdir()
        for stage in ("vert", "frag"):
            shutil.copyfile(THEME / f"glass-rim.{stage}.qsb", material / f"glass-rim.{stage}.qsb")
        source = (THEME / "GlassSurface.qml").read_text().replace("    id: root", """    id: root
    readonly property alias image: wallpaperImage
    readonly property alias strip: wallpaperStrip
    readonly property alias shader: glassShader""", 1)
        source = source.replace("    ShaderEffect {", "    ShaderEffect {\n        id: glassShader", 1)
        (material / "GlassSurface.qml").write_text(source)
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
        for file, size, color in (("wide.ppm", "1920x320", "#f00000"), ("portrait.ppm", "320x1920", "#0000f0")):
            subprocess.run(["magick", "-size", size, f"xc:{color}", str(base / file)],
                           check=True, capture_output=True, timeout=5)
        (base / "corrupt.ppm").write_bytes(b"small invalid image")
        wallpaper = base / "config/hypr/current_wallpaper"
        wallpaper.parent.mkdir(parents=True)
        wallpaper.symlink_to(base / "wide.ppm")
        (base / "set-wallpaper.py").write_text("""from pathlib import Path
import os
import sys

base = Path(__file__).parent
wallpaper = base / 'config/hypr/current_wallpaper'
staged = wallpaper.with_name('staged')
staged.symlink_to(base / sys.argv[1])
os.replace(staged, wallpaper)
""")
        (base / "shell.qml").write_text('''pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "theme"

ShellRoot {
    id: root
    property string step: "wide"
    property bool capturing: false
    function fail(message) {
        console.error("GLASS_SEQUENCE_FAIL " + message);
        Qt.exit(1);
    }
    function revise(revision) { Tokens.parsedData = {wallpaper_sha256: revision}; }
    function capture(name, after) {
        capturing = true;
        if (name === "wide") console.log("GLASS_DPR " + frame.Screen.devicePixelRatio);
        settleFrame.pending = () => {
            if (!frame.grabToImage(result => {
                if (!result.saveToFile(Quickshell.shellDir + "/" + name + ".png")) return fail("could not save frame");
                capturing = false;
                after();
            }, Qt.size(frame.width, frame.height))) fail("could not request frame");
        };
        settleFrame.start();
    }
    Timer { id: settleFrame; interval: 150; property var pending; onTriggered: pending() }
    Component.onCompleted: revise("wide")
    Window {
        visible: true
        width: 280; height: 180
        Rectangle {
            id: frame
            anchors.fill: parent
            color: "black"
            GlassSurface {
                id: glass
                anchors.centerIn: parent
                width: 200; height: 100; radius: 10
                wallpaperScreen: Quickshell.screens[0] ?? null
                wallpaperOrigin: Qt.point(x, y)
                reduceMotion: true
            }
        }
    }
    Process {
        id: installer
        property string variant: ""
        command: ["python3", Quickshell.shellDir + "/set-wallpaper.py", variant + ".ppm"]
        onExited: code => {
            if (code !== 0) return root.fail("could not update fixture wallpaper");
            root.step = variant;
            root.revise(variant);
        }
    }
    Timer {
        interval: 40; running: true; repeat: true
        onTriggered: {
            if (root.capturing || installer.running || !glass.wallpaperScreen) return;
            const image = glass.image;
            if (root.step === "wide" && image.status === Image.Ready) {
                if (!(image.paintedWidth > image.width && Math.abs(image.paintedHeight - image.height) < 1
                        && glass.wallpaperWeight === 1 && glass.strip.sourceRect.x === glass.x - 10))
                    return root.fail("wide crop or logical coordinates");
                root.capture("wide", () => { installer.variant = "corrupt"; installer.running = true; });
            } else if (root.step === "corrupt" && image.status === Image.Error) {
                if (glass.wallpaperWeight !== 0 || glass.color.a < 0.93)
                    return root.fail("corrupt source did not clear wallpaper sampling");
                root.capture("corrupt", () => { root.step = "empty"; root.revise(""); });
            } else if (root.step === "empty" && image.status === Image.Null) {
                if (image.source.toString() || glass.wallpaperWeight !== 0)
                    return root.fail("empty revision kept the wallpaper source");
                root.capture("empty", () => { installer.variant = "portrait"; installer.running = true; });
            } else if (root.step === "portrait" && image.status === Image.Ready) {
                if (!(image.paintedHeight > image.height && Math.abs(image.paintedWidth - image.width) < 1
                        && glass.wallpaperWeight === 1)) return root.fail("portrait crop did not recover");
                root.capture("portrait", () => {
                    root.step = "rim";
                    glass.wallpaperStrength = 0;
                    glass.panelWeight = 1;
                    glass.panelRefraction = 0.6;
                });
            } else if (root.step === "rim" && image.status === Image.Ready) {
                const view = glass.shader.sceneView;
                const expectedX = (glass.x + (image.paintedWidth - image.width) / 2) / image.paintedWidth;
                const expectedY = (glass.y + (image.paintedHeight - image.height) / 2) / image.paintedHeight;
                if (!glass.shader.rimMesh || glass.strip.sourceItem !== null
                    || Math.abs(view.x - expectedX) > 0.001 || Math.abs(view.y - expectedY) > 0.001)
                    return root.fail("rim sampling drifted from logical origin");
                console.log("GLASS_SEQUENCE_PASS"); Qt.quit();
            }
        }
    }
    Timer {
        interval: 5000; running: true
        onTriggered: root.fail("stalled at " + root.step + "/" + glass.image.status)
    }
}
''')
        env = dict(os.environ, QT_QPA_PLATFORM="wayland", QT_SCALE_FACTOR=str(scale), LIBGL_ALWAYS_SOFTWARE="1",
                   QSG_RHI_BACKEND="opengl", XDG_CONFIG_HOME=str(base / "config"), XDG_CACHE_HOME=str(base / "cache"),
                   XDG_STATE_HOME=str(base / "state"), QT_QPA_PLATFORMTHEME="generic")
        env.pop("QT_QUICK_BACKEND", None)
        result = subprocess.run(["quickshell", "--path", str(base / "shell.qml"), "--no-color"],
                                env=env, capture_output=True, text=True, timeout=8)
        output = result.stdout + result.stderr
        self.assertIn("GLASS_SEQUENCE_PASS", output[-3500:])
        self.assertEqual(result.returncode, 0, output[-3500:])
        self.assertRegex(output, rf"GLASS_DPR {scale}(?:\.0)?\s")

        def center(name):
            pixels = subprocess.check_output(["magick", str(base / f"{name}.png"), "-gravity", "center", "-crop", "1x1+0+0",
                                              "+repage", "-alpha", "off", "-depth", "8", "rgb:-"], timeout=3)
            self.assertEqual(len(pixels), 3)
            return tuple(pixels)

        red, green, blue = center("wide")
        self.assertGreater(red, max(green, blue) + 20, output[-2500:])
        self.assertEqual(center("corrupt"), center("empty"))
        red, green, blue = center("portrait")
        self.assertGreater(blue, max(red, green) + 20, output[-2500:])


if __name__ == "__main__":
    unittest.main()
