"""Dashboard layout storage and actual editor behavior with private settings."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import SHELL, copy_component, isolated_qs_env, offline_material

CONTROLS = ["volume", "brightness", "wifi", "bluetooth", "hotspot", "dnd", "audio", "night-light", "awake", "record",
            "power-profile", "vpn", "airplane"]
CARDS = ["profile", "clock", "calendar", "power", "player", "system", "controls"]
DEFAULT = dict(version=1, controlOrder=CONTROLS, hiddenControls=[], cardOrder=CARDS,
               hiddenCards=[], homePreset="balanced")


class ControlLayoutTest(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.base = Path(fixture.name)
        self.env = isolated_qs_env(self.base)

    def helper(self, op, revision="missing", **fields):
        res = subprocess.run(["python3", str(SHELL/"settings/preferences.py"), op],
                             input=json.dumps(dict(revision=revision, **fields)), env=self.env, text=True,
                             capture_output=True, timeout=5, check=True)
        return json.loads(res.stdout)

    def test_defaults_migration_and_atomic_import_with_mute_map(self):
        location = self.base/"config/rice-settings/preferences.json"
        location.parent.mkdir(parents=True, mode=0o700)
        original = b'{"version":1,"ui":{"notificationMutes":{"mail":true}}}'
        location.write_bytes(original)
        location.chmod(0o600)
        before = self.helper("read")
        self.assertEqual(before["values"]["dashboardLayout"], DEFAULT)
        self.assertEqual(location.read_bytes(), original)
        changed = dict(DEFAULT, homePreset="media", hiddenCards=["power"], hiddenControls=["hotspot"],
                       controlOrder=CONTROLS[::-1], cardOrder=CARDS[::-1])
        saved = self.helper("update", before["revision"], patch={"dashboardLayout": changed})
        self.assertEqual(saved["status"], "applied")
        self.assertEqual(saved["values"]["dashboardLayout"], changed)
        self.assertEqual(saved["values"]["notificationMutes"], {"mail": True})
        self.assertEqual(self.helper("update", before["revision"], patch={"dashboardLayout": DEFAULT})["status"], "conflict")
        url = (self.base / "export.json").as_uri()
        self.assertEqual(self.helper("export", saved["revision"], url=url)["status"], "exported")
        self.assertEqual(self.helper("inspect", saved["revision"], url=url)["values"], saved["values"])
        self.assertEqual(self.helper("restore", saved["revision"])["values"], before["values"])

    def test_saved_control_order_receives_new_tiles_without_rewriting(self):
        location = self.base / "config/rice-settings/preferences.json"
        location.parent.mkdir(parents=True, mode=0o700)
        order = CONTROLS[:10][::-1]
        legacy = dict(DEFAULT, controlOrder=order, hiddenControls=["wifi"], homePreset="media")
        original = json.dumps({"version": 1, "ui": {"dashboardLayout": legacy}}).encode()
        location.write_bytes(original)
        location.chmod(0o600)
        loaded = self.helper("read")
        self.assertEqual(loaded["values"]["dashboardLayout"], dict(legacy, controlOrder=order + CONTROLS[10:]))
        self.assertEqual(location.read_bytes(), original)
        for invalid in [order[:-1], order[:-1] + ["vpn"], order[:-1] + [order[0]]]:
            legacy["controlOrder"] = invalid
            location.write_text(json.dumps({"version": 1, "ui": {"dashboardLayout": legacy}}))
            self.assertEqual(self.helper("read")["status"], "invalid")

    def test_bad_layout_cannot_overwrite_store(self):
        before = self.helper("read")
        for patch in [dict(version=True), dict(version=2), dict(command="ls"), dict(controlOrder=CONTROLS + ["any"]),
                      dict(hiddenControls=["record", "record"]), dict(hiddenCards=["unknown"]),
                      dict(homePreset="network"), dict(cardOrder=["player", "player"]), dict(hiddenCards=[{}])]:
            with self.subTest(patch=patch):
                result = self.helper("update", before["revision"], patch={"dashboardLayout": dict(DEFAULT, **patch)})
                self.assertEqual(result["status"], "invalid")
        self.assertEqual(before, self.helper("read"))

    def test_editor_draft_move_cancel_reset_and_done_write_once(self):
        offline_material(self.base)
        for name in ("dashboard/ControlGallery.qml", "dashboard/ControlRegistry.js", "dashboard/WidgetRegistry.js",
                     "dashboard/AlertButton.qml", "dashboard/DrawerHeader.qml", "dashboard/RoundedButton.qml",
                     "settings/SettingsPreferences.qml", "widgets/WidgetPlacement.js", "settings/preferences.py"):
            copy_component(self.base, name)
        script = self.base / "shell.qml"
        script.write_text("""pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "dashboard"
import "dashboard/ControlRegistry.js" as Controls
import "dashboard/WidgetRegistry.js" as Cards
import "settings"
ShellRoot {
    id: owner
    property int writes: 0
    property int stage: 0
    property var baseline
    SettingsPreferences {
        id: prefs
        watching: true
        onActionChanged: if (action === "update") owner.writes++
    }
    Window {
        visible: true; width: 320; height: 440
        ControlGallery {
            id: editor
            anchors.fill: parent
            preferences: prefs
        }
    }
    Timer {
        running: true; repeat: true; interval: 50
        onTriggered: {
            if (prefs.status === "invalid") { console.error(prefs.issue); Qt.exit(9); return; }
            if (!prefs.editable) return;
            if (owner.stage === 0) {
                editor.begin();
                owner.baseline = JSON.stringify(prefs.values.dashboardLayout);
                const safe = Controls.normalizeControlOrder(["dnd","dnd","bogus","wifi"]);
                if (safe.length !== 13 || safe[0] !== "dnd" || safe[1] !== "wifi"
                        || safe.slice(-3).join() !== "power-profile,vpn,airplane") { Qt.exit(3); return; }
                editor.moveEntry(false, 1, 0);
                editor.toggleEntry(true, "calendar");
                if (editor.draft.controlOrder[0] !== "brightness" || !editor.draft.hiddenCards.includes("calendar"))
                    { Qt.exit(4); return; }
                editor.cancel();
                if (owner.writes || JSON.stringify(prefs.values.dashboardLayout) !== owner.baseline)
                    { Qt.exit(5); return; }
                editor.begin();
                editor.preset("media");
                if (editor.order.slice(0,4).join() !== "volume,brightness,audio,bluetooth") return Qt.exit(10);
                editor.moveEntry(false, 2, 0);
                if (editor.order[2] !== "audio") return Qt.exit(11);
                editor.moveEntry(false, 3, 2);
                if (editor.draft.controlOrder.slice(0,4).join() !== "volume,brightness,bluetooth,audio") return Qt.exit(12);
                editor.preset("balanced");
                if (editor.draft.hiddenCards.length || editor.draft.cardOrder[0] !== "profile") { Qt.exit(6); return; }
                editor.moveEntry(true, 4, 0);
                editor.toggleEntry(false, "hotspot");
                editor.done(); editor.done();
                owner.stage++;
            } else {
                const saved = prefs.values.dashboardLayout;
                if (owner.writes !== 1 || saved.cardOrder[0] !== "player"
                      || !saved.hiddenControls.includes("hotspot") || !!prefs.draft) { Qt.exit(7); return; }
                console.log("LAYOUT_VERIFIED");
                Qt.quit();
            }
        }
    }
    Timer { interval: 4000; running: true; onTriggered: Qt.exit(8) }
}
""")
        res = subprocess.run(["quickshell", "-p", str(script), "--no-color"], capture_output=True,
                             text=True, timeout=7, env=self.env)
        output = res.stderr + res.stdout
        self.assertIn("LAYOUT_VERIFIED", output, output[-1200:])
        self.assertNotRegex(output, r"TypeError|ReferenceError|Binding loop")
        self.assertEqual(self.helper("read")["values"]["dashboardLayout"]["cardOrder"][0], "player")
