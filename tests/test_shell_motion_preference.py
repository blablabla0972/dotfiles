"""Check the production preferences watcher before the Settings window is loaded."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import SHELL, copy_component, isolated_qs_env, offline_material, requires_quickshell
from test_island_monitor_dispatch import extract_qml_block


@requires_quickshell
class ShellMotionPreferenceTest(unittest.TestCase):
    def test_saved_preference_loads_and_updates_with_settings_closed(self):
        host = (SHELL / "settings/SettingsHost.qml").read_text()
        preferences = extract_qml_block(host, "    property SettingsPreferences preferences:")
        wiring = (SHELL / "shell.qml").read_text()
        # Exercise the same binding as the shell without creating its real panels.
        binding = next((part.split("\n    }", 1)[0] + "\n    }"
                        for part in wiring.split("\n\n") if part.startswith("    Binding {")
                        and 'property: "reduceMotion"' in part), "")
        with tempfile.TemporaryDirectory(prefix="rice-motion-preference-") as directory:
            base = Path(directory)
            for name in ("settings/SettingsPreferences.qml", "settings/preferences.py", "services/ShellPresentation.qml"):
                copy_component(base, name)
            offline_material(base)
            config = base / "config/rice-settings"
            config.mkdir(parents=True, mode=0o700)
            initial = config / "preferences.json"
            initial.write_text(json.dumps({"version": 1, "ui": {"reduceMotion": True}}))
            initial.chmod(0o600)
            update = config / "update.json"
            update.write_text(json.dumps({"version": 1, "ui": {"reduceMotion": False, "liveActivities": False, "showExternalActivities": False}}))
            update.chmod(0o600)
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import "./settings"
import "./theme"
import "./services"

ShellRoot {
    id: root
    property bool updated: false
    QtObject {
        id: settingsHost
        property bool active: false
@PREFERENCES@
    }
    ShellPresentation { id: presentation; preferences: settingsHost.preferences }
    QtObject {
        id: host
        property bool active: false
    }
@BINDING@
    Process {
        id: replaceFile
        command: ["mv", Quickshell.env("XDG_CONFIG_HOME") + "/rice-settings/update.json",
                        Quickshell.env("XDG_CONFIG_HOME") + "/rice-settings/preferences.json"]
    }
    Timer {
        interval: 15; repeat: true; running: true
        onTriggered: {
            if (!root.updated && settingsHost.preferences.reduceMotion && Tokens.reduceMotion) {
                if (!presentation.liveActivities || !presentation.showExternalActivities)
                    Qt.exit(42);
                root.updated = true;
                replaceFile.running = true;
            } else if (root.updated && !settingsHost.preferences.reduceMotion && !Tokens.reduceMotion) {
                if (presentation.liveActivities || presentation.showExternalActivities
                        || !presentation.showFocusActivity) Qt.exit(43);
                else console.log("PREFERENCE_PROPAGATION_PASS");
                Qt.quit();
            }
        }
    }
    Timer { interval: 3000; running: true; onTriggered: Qt.exit(41) }
}
'''.replace("@PREFERENCES@", preferences).replace("@BINDING@", binding))
            result = subprocess.run(
                ["quickshell", "--path", str(base / "shell.qml"), "--no-color"],
                env=isolated_qs_env(base), capture_output=True, text=True, timeout=6,
            )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("PREFERENCE_PROPAGATION_PASS", output)
        self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")
