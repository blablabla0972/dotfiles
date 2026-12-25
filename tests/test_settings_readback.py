"""Exercise startup, dimming and Settings reads without a desktop or hardware."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest

from qml_fixture import ROOT, SHELL, copy_component, isolated_qs_env
from test_island_monitor_dispatch import extract_qml_block

HYPR = ROOT / "config/hypr"
LUA = shutil.which("lua")


def bindings(home, xdg):
    config = Path(xdg) if xdg else home / ".config"
    (config / "hypr").mkdir(parents=True)
    (config / "hypr/colors.conf").write_text("$primary = rgba(111111ff)\n$shadow = rgba(222222ff)\n")
    (config / "rice-settings").mkdir()
    (config / "rice-settings/window-layout.conf").write_text(
        "gaps_in 3 3 3 3\ngaps_out 8 8 8 8\nborder_size 4\n")
    env = {"HOME": str(home)}
    if xdg is not None:
        env["XDG_CONFIG_HOME"] = xdg
    harness = """
package.path = arg[1] .. "/?.lua"
for _, mod in ipairs({"animations", "autostart", "misc", "monitors", "windowrules",
                       "workspaces", "hymission", "rice-session-restore"}) do
    package.preload["config." .. mod] = function() end
end
package.preload["rice-theme"] = function() return {apply_theme=function() end} end
local input, spacing = false, false
local noop = {}
setmetatable(noop, {__index=function() return noop end, __call=function() end})
hl = setmetatable({
    config=function(data)
        if data.input then input = true end
        if data.general and data.general.border_size == 4 then spacing = true end
    end,
    bind=function(chord, action, opts)
        if opts and opts.description then print(chord, opts.description) end
    end
}, {__index=function() return noop end})
dofile(arg[1] .. "/hyprland.lua")
assert(input and spacing and package.loaded["config.rice-settings-outputs"])
assert(package.loaded["config.colors"].primary == "rgba(111111ff)")
"""
    result = subprocess.run([LUA, "-E", "-", HYPR], env=env, input=harness,
                            capture_output=True, text=True, timeout=3)
    if result.returncode:
        raise AssertionError(result.stderr)
    return dict(row.split("\t") for row in result.stdout.splitlines())


class SettingsReadbackTest(unittest.TestCase):
    @unittest.skipUnless(LUA, "offline Lua interpreter unavailable")
    def test_palette_does_not_interrupt_later_modules(self):
        for mode in ("unset", "empty", "absolute"):
            with self.subTest(mode=mode), TemporaryDirectory() as tmp:
                home = Path(tmp)
                xdg = {"unset": None, "empty": "", "absolute": str(home / "custom")}[mode]
                self.assertEqual(bindings(home, xdg)["SUPER + L"], "Lock screen")

    def test_dim_and_restore_uses_saved_device_units(self):
        source = (HYPR / "hypridle.conf").read_text()
        dim, resume = re.findall(r"^\s*on-(?:timeout|resume) = (.*)$", source, re.M)[:2]
        with TemporaryDirectory() as tmp:
            base = Path(tmp)
            command = base / "brightnessctl"
            command.write_text("""#!/bin/sh
set -eu
case "$1" in
    get) read -r value < current; echo "$value" ;;
    max) echo 500 ;;
    -s) [ "$2" = set ]; read -r value < current; echo "$value" > saved; echo "$3" > current ;;
    -r) read -r value < saved; echo "$value" > current ;;
    *) exit 2 ;;
esac
""")
            command.chmod(0o700)
            for initial, expected in ((50, 50), (350, 100)):
                (base / "current").write_text(f"{initial}\n")
                for action, level in ((dim, expected), (resume, initial)):
                    subprocess.run(["/bin/sh", "-ec", action], cwd=base, env={"PATH": tmp}, timeout=2,
                                   capture_output=True, check=True)
                    self.assertEqual(int((base / "current").read_text()), level)

    @unittest.skipUnless(shutil.which("quickshell") and LUA, "Quickshell and Lua required")
    def test_shortcuts_refresh_and_diagnostics_recover_after_timeout(self):
        source = (SHELL / "settings/SettingsPage.qml").read_text()
        with TemporaryDirectory() as tmp:
            base = Path(tmp)
            copy_component(base, "settings/Registry.js")
            copy_component(base, "launcher/LauncherSearch.js")
            descriptions = bindings(base, None)
            rows = []
            for prefix, mask, key in [("SUPER", 64, "Space"), ("SUPER", 64, "L"),
                                       ("SUPER + CONTROL + SHIFT", 69, "F12"),
                                       ("SUPER", 64, "Escape"), ("SUPER", 64, "code:10")]:
                rows.append(dict(modmask=mask, dispatcher="exec", description=descriptions[f"{prefix} + {key}"],
                                 key=key if key != "code:10" else "", keycode=10 if key == "code:10" else 0))
            (base / "bindings").write_text(json.dumps(rows))
            tools = base / "tools"
            tools.mkdir()
            backend = tools / "hyprctl"
            backend.write_text("""#!/bin/sh
set -eu
case "$0" in
    */quickshell) action=runtime ;;
    */wl-copy) printf '%s' "$2" > "$HOME/copied"; exit ;;
    *) action=$2 ;;
esac
count="$HOME/$action-count"
n=0
if [ -e "$count" ]; then read -r n < "$count"; fi
echo $((n+1)) > "$count"
case "$n" in
    1) exec /usr/bin/sleep 6 ;;
    2) if [ "$action" != binds ]; then exit 7; fi ;;
    3) exit 0 ;;
    4) echo malformed; exit 0 ;;
esac
case "$action" in
    binds)
        if [ "$n" -eq 0 ]; then /usr/bin/cat "$HOME/bindings"
        else echo '[{"modmask":64,"key":"K","description":"New binding","dispatcher":"exec"}]'; fi ;;
    version) echo "{\\"version\\":\\"version-$n\\"}" ;;
    runtime) echo "runtime-$n" ;;
    *) exit 8 ;;
esac
""")
            backend.chmod(0o700)
            for name in ("quickshell", "wl-copy"):
                (tools / name).symlink_to(backend)
            readers = extract_qml_block(source, "component ReadCommand: Process")
            commands = extract_qml_block(source, "ReadCommand {\n                id: binds")
            commands += "\n" + source[source.index("function copyDiagnostics()"):source.index("FileView { id: maintenanceGenerator")]
            shortcuts = extract_qml_block(source, 'SettingRow {\n                objectName: "shortcuts"')
            diagnostics = extract_qml_block(source, 'SettingRow {\n                objectName: "diagnostics"')
            main = base / "shell.qml"
            main.write_text('''pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "settings/Registry.js" as Registry
ShellRoot {
    id: maintenancePage
    component SettingRow: Item {
        property bool stacked
        property string label
        property string description
        property Item detail
    }
    component SettingsActionButton: Button {}
    component SettingsField: TextField { property bool search }
    property string copyStatus: ""
    property var stubs: ({ready: false, isValid: true, brightnessAvailable: false,
        refreshBrightness: () => {}, monitors: {values: []}, surface: "black", text_primary: "white"})
    property var root: ({rule: "black"})
    property int stage: 0
    function findButton(item, title) {
        if (item.text === title) return item;
        for (const child of item.children) {
            const result = findButton(child, title);
            if (result) return result;
        }
    }
    function click(item, title) {
        const button = findButton(item, title);
        if (!button?.enabled) return Qt.exit(71);
        button.clicked();
    }
    function lookup(term, chord) {
        keyFilter.text = term;
        return shortcutList.model.length === 1 && shortcutList.model[0].combination === chord;
    }
''' + readers + commands + "\n" + shortcuts + "\n" + diagnostics.replace(
                "SettingRow {", "SettingRow { id: diagnostics;") + '''
    Timer {
        interval: 50; repeat: true; running: true
        onTriggered: {
            if (runtime.running || compositor.running || binds.running || clipboard.running) return;
            if (stage === 0) {
                if (runtime.value !== "runtime-0" || compositor.value?.version !== "version-0") return Qt.exit(72);
                if (!lookup("launcher", "Super+Space") || !lookup("lock", "Super+L")
                        || !lookup("Safe Mode", "Shift+Ctrl+Super+F12")
                        || !lookup("workspace", "Super+1 (code:10)") || !lookup("code:10", "Super+1 (code:10)")
                        || !lookup("Cancel switcher or enter window kill mode", "Super+Escape")) return Qt.exit(73);
                click(keyFilter.parent, "Refresh shortcuts");
                click(diagnostics.detail, "Recheck");
                if (runtime.value || compositor.value || binds.value) return Qt.exit(74);
            } else if (stage === 1) {
                if (!binds.error.includes("timed out") || !runtime.error.includes("timed out")
                    || !compositor.error.includes("timed out") || shortcutList.model.length) return Qt.exit(75);
                if (diagnostics.detail.children[0].text !== runtime.error ||
                    diagnostics.detail.children[1].text !== compositor.error) return Qt.exit(76);
                click(diagnostics.detail, "Copy diagnostics");
            } else if (stage === 2) {
                if (!copyStatus.includes("copied")) return Qt.exit(77);
                click(keyFilter.parent, "Refresh shortcuts");
                click(diagnostics.detail, "Recheck");
            } else if (stage >= 3 && stage <= 5) {
                if (binds.error || !lookup("new binding", "Super+K") || lookup("launcher", "Super+Space"))
                    return Qt.exit(78);
                if (compositor.value || !compositor.error || (stage < 5 && (runtime.value || !runtime.error)))
                    return Qt.exit(79);
                click(diagnostics.detail, "Recheck");
            } else {
                if (runtime.error || compositor.error || runtime.value !== "runtime-5"
                        || compositor.value?.version !== "version-5") return Qt.exit(80);
                Qt.quit();
            }
            stage++;
        }
    }
    Timer { running: true; interval: 7000; onTriggered: Qt.exit(81) }
}
''')
            main.write_text(re.sub(r"\b(Audio|DesktopControls|Tokens|Hyprland)\.", "stubs.", main.read_text()))
            for name in ("bash", "dirname", "realpath"):
                (tools / name).symlink_to(shutil.which(name))
            env = dict(isolated_qs_env(base), PATH=str(tools))
            result = subprocess.run([shutil.which("quickshell"), "-p", main, "--no-color"], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotRegex(result.stdout + result.stderr, r"ReferenceError|TypeError|Binding loop")
            text = (base / "copied").read_text()
            self.assertIn("Quickshell version unavailable", text)
            self.assertIn("Hyprland version unavailable", text)
            self.assertNotIn("version-0", text)
            self.assertNotIn("runtime-0", text)
