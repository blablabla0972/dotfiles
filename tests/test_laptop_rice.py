"""Exercise laptop controls without touching the user's devices or compositor."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from qml_fixture import ROOT, SHELL, copy_component, isolated_qs_env, requires_quickshell


SCRIPTS = ROOT / "config/hypr/scripts"
spec = importlib.util.spec_from_file_location("controls", SHELL / "services/laptop_controls.py")
controls = importlib.util.module_from_spec(spec)
spec.loader.exec_module(controls)


class LaptopTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.base = Path(scratch.name)
        self.env = dict(isolated_qs_env(self.base), PATH=f"{self.base}:/usr/bin")
        for key in ("RICE_RECORD_SCRIPT", "INVOCATION_ID", "SERVICE_RESULT"):
            self.env.pop(key, None)

    def stub(self, name, script):
        path = self.base / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text("#!/bin/bash\nset -eu\n" + script + "\n")
        path.chmod(0o700)

    def recording(self, *args, **env):
        return subprocess.run([SCRIPTS / "screen-record.sh", *args], env=self.env | env,
                              text=True, capture_output=True, timeout=5)

    def prepare_recording(self):
        self.stub("xdg-user-dir", 'echo "$HOME/Videos"')
        self.stub("hyprctl", """echo '[{"name":"TEST","focused":true,"width":1920,"height":1080,
            "x":0,"y":0,"scale":1},{"name":"LEFT","width":1600,"height":1200,"x":-600,
            "y":0,"scale":2,"transform":1}]'""")
        self.stub("wf-recorder", """printf '%s\\n' "$@" > "$HOME/argv" """)
        self.stub("slurp", 'echo "$RECT"; exit "${CANCEL:-0}"')
        self.stub("notify-send", 'echo "$*" >> "$HOME/notices"')
        self.stub("pactl", r'''case "$1" in
            get-default-sink) echo speaker ;;
            get-default-source) echo input ;;
            load-module) printf '%s\t%s\t%s\n' "$RANDOM" "$2" "${*:3}" >> "$HOME/modules" ;;
            list) cat "$HOME/modules" ;;
            unload-module) echo "$2" >> "$HOME/unloaded" ;;
            *) exit 1 ;;
        esac''')

    def test_record_active_output_and_selected_scaled_rotated_output(self):
        self.prepare_recording()
        for audio, source in [("", None), ("system", "speaker.monitor"), ("mic", "input")]:
            with self.subTest(audio=audio):
                args = ["--region", "--audio=" + audio] if audio else []
                result = self.recording(*args, RECT="-600,0 600x800")
                self.assertEqual(result.returncode, 0, result.stderr)
                argv = (self.base / "argv").read_text().splitlines()
                self.assertEqual(argv[:2], ["-o", "LEFT" if args else "TEST"])
                self.assertEqual([a for a in argv if a.startswith("--audio")],
                                 ["--audio=" + source] if source else [])
                if args:
                    self.assertEqual(argv[argv.index("-g") + 1], "-600,0 600x800")
                else:
                    self.assertNotIn("-g", argv)

    def test_record_region_cancel_or_cross_output_never_captures_full_frame(self):
        self.prepare_recording()
        self.assertEqual(self.recording("--region", RECT="", CANCEL="1").returncode, 0)
        self.assertFalse((self.base / "notices").exists())
        for rect in ["-20,20 200x200", "-600,0 600x801", "1,2 0x0", "invalid"]:
            self.assertNotEqual(self.recording("--region", RECT=rect).returncode, 0)
        self.assertFalse((self.base / "argv").exists())

    def test_interactive_mix_cleans_up_with_inherited_invocation(self):
        self.prepare_recording()
        (self.base / "modules").write_text("1\tmodule-loopback\tsink=other source=input\n")
        result = self.recording("--audio=both", INVOCATION_ID="a" * 32)
        self.assertEqual(result.returncode, 0, result.stderr)
        ids = [line.split("\t")[0] for line in (self.base / "modules").read_text().splitlines()]
        self.assertEqual(len(ids), 4)
        self.assertEqual((self.base / "unloaded").read_text().splitlines(), ids[:0:-1])
        self.assertFalse(list((self.base / "runtime").glob("rice-recording-*")))

    def test_lid_dock_undock_and_reopen(self):
        # Run the actual callbacks with fake monitor objects and no dispatchers.
        lua = r'''
local outputs, calls, events, bindings = {}, {}, {}, {}
local dsp = setmetatable({}, {__index=function(self) return self end, __call=function() end})
hl = {
    dsp=dsp, config=function() end,
    get_monitors=function() return outputs end,
    monitor=function(rule)
        assert(rule.output == "eDP-1" and rule.mode == nil and rule.scale == nil)
        table.insert(calls, rule.disabled and "off" or "on")
    end,
    exec_cmd=function(cmd)
        assert(cmd:match('laptop%-sleep%.sh" lid$'))
        table.insert(calls, "sleep")
    end,
    bind=function(key, callback, flags)
        if key:match("^switch:") then assert(flags.locked); bindings[key] = callback end
    end,
    on=function(name, callback) events[name] = callback end
}
dofile("config/hypr/config/variables.lua")
dofile("config/hypr/config/binds.lua")
local close, open = bindings["switch:on:Lid Switch"], bindings["switch:off:Lid Switch"]
local panel, dock = {name="eDP-1", enabled=true}, {name="HDMI-A-1", enabled=true}
outputs = {panel, dock}
close()
events["monitor.removed"](panel)
assert(table.concat(calls, ",") == "off")
dock.enabled = false
outputs = {dock, {name="HEADLESS-1", enabled=true}}
events["monitor.removed"](dock)
assert(table.concat(calls, ",") == "off,on,sleep")
open()
dock.enabled = true
events["monitor.added"](dock)
assert(table.concat(calls, ",") == "off,on,sleep,on")
calls, outputs = {}, {panel}
close()
events["monitor.added"](dock)
open()
assert(table.concat(calls, ",") == "on,sleep,off,on")
'''
        result = subprocess.run(["lua", "-"], input=lua, cwd=ROOT, text=True, capture_output=True, timeout=4)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sleep_waits_for_confirmed_lock_and_respects_inhibitors(self):
        self.stub("hyprctl", '''if [[ -e "$HOME/locked" ]]; then echo '{"locked":true}'
            else echo '{"locked":false}'; fi''')
        self.stub("config/hypr/scripts/start-rice-shell.sh", 'echo "$1" >> "$HOME/log"; touch "$HOME/locked"')
        self.stub("busctl", '''echo check >> "$HOME/log"; printf 's "%s"\\n' "$CAP"''')
        self.stub("systemctl", 'echo "$*" >> "$HOME/log"')
        for cap, command in [("yes", "suspend-then-hibernate"), ("inhibited", None), ("na", "suspend")]:
            with self.subTest(cap=cap):
                (self.base / "log").write_text("")
                (self.base / "locked").unlink(missing_ok=True)
                result = subprocess.run([SCRIPTS / "laptop-sleep.sh", "idle"], env=self.env | {"CAP": cap},
                                        capture_output=True, timeout=7)
                self.assertEqual(result.returncode, 0 if command else 1, result.stderr)
                self.assertEqual((self.base / "log").read_text().splitlines(),
                                 ["lock", "check"] + (["--check-inhibitors=yes " + command] if command else []))

    def test_battery_sleep_rechecks_mock_power_before_suspend(self):
        supply = self.base / "power"
        battery = supply / "BAT0"
        battery.mkdir(parents=True)
        (battery / "status").write_text("Discharging\n")
        (battery / "energy_now").write_text("100\n")
        status_path = battery / "status"
        self.stub("hyprctl", 'printf "{\\"locked\\":true}\\n"')
        self.stub("busctl", f'echo check >> "$HOME/log"; printf Charging > "{status_path}"; echo \'s "yes"\'')
        self.stub("systemctl", 'echo "$*" >> "$HOME/log"')
        result = subprocess.run([SCRIPTS / "laptop-sleep.sh", "battery"],
                                env=self.env | {"RICE_POWER_SUPPLY_DIR": str(supply)},
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("suspend", (self.base / "log").read_text())

    def test_airplane_restores_only_previous_radios_after_hotplug(self):
        path = self.base / "saved"
        active = {"wlan:phy0": ("1", True), "bluetooth:hci0": ("2", False)}
        blocked = {k: (v[0], True) for k, v in active.items()}
        with patch.object(controls, "radios", side_effect=[active, blocked]), patch.object(controls, "run") as run:
            controls.airplane(True, path)
            run.assert_called_once_with("rfkill", "block", "2")
        blocked["bluetooth:hci0"] = ("7", True)
        with patch.object(controls, "radios", side_effect=[blocked, active]), patch.object(controls, "run") as run:
            controls.airplane(False, path)
            run.assert_called_once_with("rfkill", "unblock", "7")
        self.assertFalse(path.exists())

    def test_airplane_rolls_back_partial_failure(self):
        enabled = {"wlan:phy0": ("1", False), "bluetooth:hci0": ("2", False)}
        with patch.object(controls, "radios", return_value=enabled), patch.object(controls, "run") as run:
            run.side_effect = [subprocess.CalledProcessError(1, "rfkill"), ""]
            with self.assertRaises(subprocess.CalledProcessError):
                controls.airplane(True, self.base / "saved")
            self.assertEqual(run.call_args_list[-1].args, ("rfkill", "unblock", "1", "2"))

    def test_tailscale_failure_does_not_hide_radio_status_or_expose_peer_data(self):
        with patch.object(controls, "radios", return_value={"wlan:phy0": ("1", True)}), \
             patch.object(controls, "run") as run:
            for response, expected in [("{}", ""), ("invalid", ""), ('{"BackendState":"NeedsLogin"}', "login"),
                                       ('{"BackendState":"Running","Self":{"Online":true},"Peer":"private"}', "online")]:
                run.return_value = response
                self.assertEqual(controls.status(), {"vpn": expected, "airplane": True})
            run.side_effect = FileNotFoundError("tailscale")
            self.assertEqual(controls.status(), {"vpn": "", "airplane": True})

    @requires_quickshell
    def test_native_controls_serialize_refresh_changes_and_confirmation(self):
        for file in ("LaptopControls.qml", "laptop_controls.py"):
            copy_component(self.base, "services/" + file)
        (self.base / "services/qmldir").write_text(
            "singleton SystemTelemetry 1.0 SystemTelemetry.qml\n"
            "singleton LaptopControls 1.0 LaptopControls.qml\n")
        (self.base / "services/SystemTelemetry.qml").write_text("""pragma Singleton
import QtQuick
import Quickshell.Services.UPower
QtObject {
    property int profile: PowerProfile.Balanced
    property bool hasPerformanceProfile: true
}
""")
        self.stub("powerprofilesctl", 'echo "$*" >> "$HOME/log"')
        self.stub("tailscale", '''case "$1" in
            status) echo '{"BackendState":"Running","Self":{"Online":true}}' ;;
            down) echo denied >> "$HOME/log"; exit 1 ;;
            *) exit 2 ;;
        esac''')
        self.stub("rfkill", r'''case "$1" in
            --json)
                soft=unblocked
                if [[ -e "$HOME/off" ]]; then soft=blocked; fi
                printf '{"rfkilldevices":[{"id":2,"type":"wlan","device":"phy0","hard":"unblocked","soft":"%s"}]}\n' "$soft"
                ;;
            block) echo "$*" >> "$HOME/log"; touch "$HOME/off" ;;
            unblock) echo "$*" >> "$HOME/log"; unlink "$HOME/off" ;;
            *) exit 2 ;;
        esac''')
        script = self.base / "shell.qml"
        script.write_text("""import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "services"
ShellRoot {
    id: fixture
    property int stage: 0
    property int errors: 0
    Connections {
        target: LaptopControls
        function onErrorOccurred(message) { fixture.errors++; }
    }
    Component.onCompleted: {
        LaptopControls.refresh();
        LaptopControls.change("airplane-on");
        LaptopControls.change("airplane-off");
    }
    Timer {
        running: true; interval: 5000
        onTriggered: Qt.exit(20 + fixture.stage)
    }
    Timer {
        repeat: true; interval: 25; running: true
        onTriggered: {
            if (LaptopControls.busy || LaptopControls.reading) return;
            if (fixture.stage === 0) {
                if (LaptopControls.vpn !== "online" || LaptopControls.airplane !== true) {
                    console.error("state", LaptopControls.vpn, LaptopControls.airplane, LaptopControls.helper);
                    return Qt.exit(2);
                }
                LaptopControls.change("airplane-off");
            } else if (fixture.stage === 1) {
                if (LaptopControls.airplane !== false) return Qt.exit(3);
                LaptopControls.change("vpn-off");
            } else if (fixture.stage === 2) {
                if (fixture.errors !== 1 || LaptopControls.vpn !== "online") return Qt.exit(4);
                LaptopControls.cycleProfile();
                if (LaptopControls.requestedProfile !== PowerProfile.Performance) return Qt.exit(5);
            } else if (fixture.stage === 3) {
                if (!LaptopControls.profileTimeout.running) return;
                SystemTelemetry.profile = PowerProfile.Performance;
            } else if (fixture.stage === 4) {
                if (LaptopControls.requestedProfile !== -1) return;
                SystemTelemetry.profile = PowerProfile.Balanced;
                SystemTelemetry.hasPerformanceProfile = false;
                LaptopControls.cycleProfile();
                if (LaptopControls.requestedProfile !== PowerProfile.PowerSaver) return Qt.exit(6);
                SystemTelemetry.profile = PowerProfile.PowerSaver;
            } else if (LaptopControls.requestedProfile === -1) {
                Qt.exit(fixture.errors === 1 ? 0 : 7);
            } else return;
            fixture.stage++;
        }
    }
}
""")
        self.env["PATH"] = f"{self.base}:" + os.environ["PATH"]
        result = subprocess.run(["quickshell", "-p", str(script), "--no-color"], env=self.env,
                                capture_output=True, text=True, timeout=8)
        log = self.base / "log"
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr + (log.read_text() if log.exists() else ""))
        self.assertNotRegex(result.stdout + result.stderr, r"ReferenceError|TypeError|Binding loop")
        self.assertEqual((self.base / "log").read_text().splitlines(),
                         ["block 2", "unblock 2", "denied", "set performance", "set power-saver"])
