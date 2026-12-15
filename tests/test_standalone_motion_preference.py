"""Check that independently launched overlays can read and watch Reduced Motion."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import copy_component, isolated_qs_env, requires_quickshell


@requires_quickshell
class StandaloneMotionPreferenceTest(unittest.TestCase):
    def test_initial_value_and_atomic_preference_replacement(self):
        with tempfile.TemporaryDirectory(prefix="rice-standalone-motion-") as directory:
            base = Path(directory)
            copy_component(base, "theme/MotionPreference.qml")
            config = base / "config/rice-settings"
            config.mkdir(parents=True)
            (config / "preferences.json").write_text('{"version": 1, "ui": {"reduceMotion": true}}')
            (config / "updated.json").write_text('{"version": 1, "ui": {"reduceMotion": false}}')
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import "./theme"

ShellRoot {
    MotionPreference {
        id: motion
    }
    Process {
        id: update
        command: ["mv", motion.path.replace("preferences.json", "updated.json"), motion.path]
    }
    Component.onCompleted: {
        if (!motion.reduceMotion) {
            console.error("Saved preference was unavailable during initialization");
            Qt.exit(31);
            return;
        }
        update.running = true;
    }
    Connections {
        target: motion
        function onReduceMotionChanged() {
            if (!motion.reduceMotion) {
                console.log("STANDALONE_MOTION_PREFERENCE_PASS");
                Qt.quit();
            }
        }
    }
    Timer { interval: 2500; running: true; onTriggered: Qt.exit(32) }
}
''')
            result = subprocess.run(
                ["quickshell", "--path", str(base / "shell.qml"), "--no-color"],
                env=isolated_qs_env(base), capture_output=True, text=True, timeout=6,
            )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("STANDALONE_MOTION_PREFERENCE_PASS", output)
        self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")
