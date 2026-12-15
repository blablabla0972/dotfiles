"""Exercise workspace selection against simulated per-monitor Hyprland state."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
WORKSPACES = ROOT / "config/quickshell/rice-shell/bar/Workspaces.qml"


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
class WorkspacesMonitorRoutingTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("lua"), "Lua is required")
    def test_persistent_workspace_groups_follow_physical_number_rows(self):
        script = """
MONITOR1, MONITOR2, MONITOR3, NUM_WPM = "A", "", "C", 5
PRIMARY_MONITOR = MONITOR1
local seen = {}
hl = { workspace_rule = function(rule)
    assert(not seen[rule.workspace])
    seen[rule.workspace] = rule
end }
dofile(arg[1])
assert(seen["name:gaming"].monitor == "A")
for i = 1, 5 do
    for _,offset in ipairs({0,10}) do
        local row = seen[tostring(offset+i)]
        assert(row.monitor == (offset == 0 and "A" or "C"))
        assert(row.persistent and row.default == (i == 1))
    end
    assert(not seen[tostring(5+i)])
end
"""
        result = subprocess.run(["lua", "-", str(ROOT / "config/hypr/config/workspaces.lua")],
                                input=script, capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("lua"), "Lua is required")
    def test_terminal_height_leaves_room_for_panel_on_small_outputs(self):
        script = """
package.loaded["config.colors"] = {primary = "rgba(ffffffff)"}
local height
hl = {layer_rule = function() end, window_rule = function(rule)
    if rule.center and rule.size and (rule.match.class or ""):find("cb_console", 1, true) then
        height = rule.size[2]
    end
end}
dofile(arg[1])
local evaluate = assert(load("return " .. height, "size", "t", {min=math.min,monitor_h=360}))
assert(evaluate() == 360 - 40 - 2 * 20)
assert(load("return " .. height, "size", "t", {min=math.min,monitor_h=1080})() == 500)
"""
        result = subprocess.run(["lua", "-", str(ROOT / "config/hypr/config/windowrules.lua")],
                                input=script, capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("lua"), "Lua is required")
    def test_game_rules_do_not_reset_fullscreen_on_map(self):
        # Read the actual Lua predicates in declaration order. Hyprland checks
        # static effects at map time, when Steam's title can still be empty.
        script = """
package.loaded["config.colors"] = {primary = "rgba(ffffffff)"}
hl = {layer_rule = function() end, window_rule = function(rule)
    if not (rule.float or rule.fullscreen_state or rule.tag) then return end
    local m = rule.match
    print(m.class or "", m.title or "", m.initial_title or "", m.xdg_tag or "",
          m.tag or "", m.content or "", tostring(m.modal), rule.tag or "",
          tostring(rule.float == true), rule.fullscreen_state or "")
end}
dofile(arg[1])
"""
        output = subprocess.check_output(["lua", "-", str(ROOT / "config/hypr/config/windowrules.lua")],
                                         input=script, text=True, timeout=5)
        rules = [line.split("\t") for line in output.splitlines()]

        def matches(pattern, value):
            if not pattern:
                return True
            if value is None:  # An absent XDG tag fails even negative regexes.
                return False
            return bool(re.fullmatch(pattern.removeprefix("negative:"), value)) != pattern.startswith("negative:")

        def mapped(app, title="", xdg=None, modal=False, content=""):
            tag, floating, fullscreen = "", False, None
            for cls, current, initial, xdg_tag, wanted, kind, dialog, add, floats, state in rules:
                if (matches(cls, app) and matches(current, title) and matches(initial, title)
                        and matches(xdg_tag, xdg) and matches(wanted, tag) and matches(kind, content)
                        and dialog in ("nil", str(modal).lower())):
                    tag = add.removeprefix("+") or tag
                    floating |= floats == "true"
                    fullscreen = state or fullscreen
            return floating, fullscreen

        self.assertEqual(mapped("steam_app_123"), (False, "2 2"))
        self.assertEqual(mapped("steam_app_123", "Game"), (False, "2 2"))
        self.assertEqual(mapped("steam_app_123", "Setup", modal=True), (True, None))
        self.assertEqual(mapped("steam", "Launching..."), (True, None))
        self.assertEqual(mapped("Launcher.exe", xdg="game"), (False, "2 2"))
        self.assertEqual(mapped("Game.exe", content="game"), (False, None))
        self.assertEqual(mapped("Setup.exe"), (True, None))
        self.assertEqual(mapped("Setup.exe", xdg="utility"), (True, None))

    def test_click_scroll_special_workspace_and_monitor_hotplug(self):
        source = WORKSPACES.read_text()
        self.assertIn("required property var targetMonitor", source)
        self.assertIn("required property var workspaceList", source)
        self.assertIn("function activateWorkspace", source)
        self.assertIn("function cycleWorkspace", source)

        with tempfile.TemporaryDirectory(prefix="rice-workspaces-") as directory:
            base = Path(directory)
            (base / "bar").mkdir()
            (base / "theme").mkdir()
            shutil.copyfile(WORKSPACES, base / "bar/Workspaces.qml")
            (base / "theme/qmldir").write_text("singleton Tokens 1.0 Tokens.qml\n")
            (base / "theme/Tokens.qml").write_text('''pragma Singleton
import QtQuick
QtObject { property color accent: "#80aaff"; property color outline: "#505060" }
''')
            from qml_fixture import offline_material, isolated_qs_env
            offline_material(base)
            main = base / "main.qml"
            main.write_text('''import QtQuick
import QtQuick.Window
import "./bar"
Window {
    id: root
    visible: true; width: 500; height: 80
    QtObject { id: monitorA; property string name: "A"; property var activeWorkspace: wsA3 }
    QtObject { id: monitorB; property string name: "B"; property var activeWorkspace: wsB4 }
    QtObject { id: wsA1; property int id: 1; property var monitor: monitorA; property var lastIpcObject: ({windows: 1}); property int activations: 0; function activate() { activations++; } }
    QtObject { id: wsA3; property int id: 3; property var monitor: monitorA; property var lastIpcObject: ({windows: 0}); property int activations: 0; function activate() { activations++; } }
    QtObject { id: wsA5; property int id: 5; property var monitor: monitorA; property var lastIpcObject: ({windows: 2}); property int activations: 0; function activate() { activations++; } }
    QtObject { id: wsB2; property int id: 2; property var monitor: monitorB; property var lastIpcObject: ({windows: 0}); property int activations: 0; function activate() { activations++; } }
    QtObject { id: wsB4; property int id: 4; property var monitor: monitorB; property var lastIpcObject: ({windows: 1}); property int activations: 0; function activate() { activations++; } }
    QtObject { id: special; property int id: -99; property var monitor: monitorA; property var lastIpcObject: ({windows: 1}); function activate() {} }
    QtObject { id: scratchpad; property int id: -98; property string name: "special:tmp"; property var monitor: monitorA }
    QtObject { id: gaming; property int id: -1338; property string name: "gaming"; property var monitor: monitorA; property int activations: 0; function activate() { activations++; } }
    Workspaces {
        id: bar
        anchors.centerIn: parent
        targetMonitor: monitorA
        workspaceList: [wsA1, wsA3, wsA5, wsB2, wsB4, special, scratchpad, gaming]
    }
    Timer {
        interval: 50; running: true; repeat: false
        onTriggered: {
            const idsA = bar.workspaceItems.map(workspace => workspace.id);
            if (JSON.stringify(idsA) !== "[1,3,5,-1338]") throw new Error("wrong monitor A set: " + idsA);
            if (bar.workspaceItems[1].lastIpcObject.windows !== 0) throw new Error("workspace occupancy missing");
            bar.activateWorkspace(bar.workspaceItems[1]);
            if (wsA3.activations !== 1 || wsB2.activations !== 0) throw new Error("click crossed monitors");
            bar.cycleWorkspace(1);
            if (wsA5.activations !== 1) throw new Error("scroll did not cycle on monitor A");
            monitorA.activeWorkspace = wsA5;
            bar.cycleWorkspace(-1);
            if (wsA3.activations !== 2) throw new Error("reverse scroll targeted the wrong workspace");
            bar.activateWorkspace(gaming);
            for (let i = 0; i < 7; ++i) bar.scroll(15, 0);
            if (gaming.activations !== 1) throw Error("subthreshold movement");
            bar.scroll(15, 0);
            bar.scroll(120, 0);
            bar.scroll(0, bar.height / 2);
            bar.scroll(0, bar.height / 2);
            if (gaming.activations !== 4) throw Error("named workspace scroll");
            monitorA.activeWorkspace = gaming;
            bar.workspaceList = [wsA1, wsA5, wsB2, wsB4, scratchpad];
            if (bar.focusedWsId !== -1338 || bar.workspaceItems[2] !== gaming) throw Error("named backfill");
            bar.scroll(0, -bar.height);
            if (wsA5.activations !== 2) throw Error("pixel reverse");
            bar.targetMonitor = monitorB;
            const idsB = bar.workspaceItems.map(workspace => workspace.id);
            if (JSON.stringify(idsB) !== "[2,4]") throw new Error("hotplug target retained stale workspaces: " + idsB);
            bar.activateWorkspace(wsA1);
            bar.cycleWorkspace(1);
            if (wsA1.activations !== 0 || wsB2.activations !== 1) throw new Error("monitor B routing failed");
            bar.targetMonitor = null;
            bar.cycleWorkspace(1);
            if (wsB2.activations !== 1) throw new Error("missing monitor must be a no-op");
            console.log("WORKSPACE_RESULT:" + JSON.stringify({idsA, idsB, a1: wsA1.activations,
                a3: wsA3.activations, a5: wsA5.activations, b2: wsB2.activations, b4: wsB4.activations}));
            Qt.exit(73);
        }
    }
}
''')
            env = isolated_qs_env(base)
            result = subprocess.run(["quickshell", "--path", str(main), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=4)
            self.assertEqual(result.returncode, 73, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
