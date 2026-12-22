"""Exercise config-specific Quickshell startup and notification gating."""
import os
from pathlib import Path
import re
import select
import shutil
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
START_SCRIPT = ROOT / "config/hypr/scripts/start-rice-shell.sh"
SHELL_QML = ROOT / "config/quickshell/rice-shell/shell.qml"


class AutostartOwnershipTest(unittest.TestCase):
    def run_control(self, *args, **settings):
        with tempfile.TemporaryDirectory(prefix="rice-startup-") as directory:
            base = Path(directory)
            stub_bin = base / "bin"
            stub_bin.mkdir()
            trace = base / "trace"
            commands = {
                "hyprctl": """#!/bin/bash
printf 'hyprctl %s\\n' "$*" >> "$TRACE"
case "$*" in
  '-j locked') printf '{"locked":%s}\\n' "${LOCKED:-false}" ;;
  '-j version') printf '{"commit":"%s","buildHyprgraphics":"0.8.0","systemHyprgraphics":"0.9.0"}\\n' "${COMMIT:-}" ;;
  '-j plugin list') printf '%s\\n' "${PLUGINS:-[]}" ;;
  'plugin load '*) [[ ${PLUGIN_STATUS:-0} == 0 ]] && touch "$HOME/loaded"; exit "${PLUGIN_STATUS:-0}" ;;
  'plugin list') [[ ! -e "$HOME/loaded" ]] || echo 'Plugin cod29_top_edge_drag test' ;;
esac
""",
                "fcitx5-remote": '#!/bin/bash\nprintf "fcitx %s\\n" "$*" >> "$TRACE"\nexit 1\n',
                "hyprlock": """#!/bin/bash
echo 'hyprlock' >> "$TRACE"
exit "${LOCK_STATUS:-0}"
""",
                "quickshell": """#!/bin/bash
printf 'quickshell %s\n' "$*" >> "$TRACE"
case "$1" in
    --private-check-compat) exit "${COMPAT_STATUS:-0}" ;;
    ipc) echo ok ;;
    *) printf 'notifications=%s\n' "${ENABLE_NOTIFICATIONS:-unset}" >> "$TRACE"
       printf 'allocator=%s crash_handler=%s\n' "$MALLOC_CONF" "$QS_DISABLE_CRASH_HANDLER" >> "$TRACE" ;;
esac
""",
                "systemctl": """#!/bin/bash
printf 'systemctl %s\n' "$*" >> "$TRACE"
if [[ "$*" == "--user start hypridle.service" ]]; then
    exit "${IDLE_STATUS:-0}"
fi
if [[ "$*" == *" is-active "* ]]; then
    exit "${SAFE_STATUS:-1}"
fi
""",
            }
            for name, contents in commands.items():
                path = stub_bin / name
                path.write_text(contents)
                path.chmod(0o755)
            env = dict(os.environ, HOME=str(base), XDG_CONFIG_HOME=str(base / "config"),
                       XDG_RUNTIME_DIR=str(base), TRACE=str(trace), PATH=str(stub_bin) + os.pathsep + os.environ["PATH"])
            env.pop("MALLOC_CONF", None)
            env.pop("QS_DISABLE_CRASH_HANDLER", None)
            if settings.pop("idle_link", False):
                link = base / "config/systemd/user/graphical-session.target.wants/hypridle.service"
                link.parent.mkdir(parents=True)
                link.symlink_to(stub_bin / "systemctl")
            env.update(settings)
            result = subprocess.run([shutil.which("bash"), str(START_SCRIPT), *args],
                                    env=env, capture_output=True, text=True, timeout=5)
            return result, trace.read_text() if trace.exists() else ""

    def test_foreground_launch_uses_live_config_and_preserves_notification_opt_out(self):
        result, trace = self.run_control("run", ENABLE_NOTIFICATIONS="0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("quickshell --private-check-compat", trace)
        self.assertIn("quickshell --no-duplicate --no-color --path ", trace)
        self.assertIn("/config/quickshell/rice-shell", trace)
        self.assertIn("notifications=0", trace)
        self.assertNotIn("--daemonize", trace)

    def test_allocator_defaults_and_explicit_override(self):
        for settings, expected in (({}, "narenas:8"), ({"MALLOC_CONF": "narenas:2"}, "narenas:2"), ({"MALLOC_CONF": ""}, "")):
            with self.subTest(settings=settings):
                result, trace = self.run_control("run", **settings)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"allocator={expected} crash_handler=1", trace)

    def test_qt_mismatch_prevents_launch(self):
        result, trace = self.run_control("run", COMPAT_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(trace, "quickshell --private-check-compat\n")

    def test_readiness_targets_managed_pid(self):
        pid = str(os.getpid())
        result, trace = self.run_control("ready", pid)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"quickshell ipc --pid {pid} prop get rice status", trace)

    def test_start_respects_safe_mode_and_resume_clears_the_limit(self):
        result, trace = self.run_control("start", SAFE_STATUS="0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("systemctl --user start rice-shell.service", trace)
        result, trace = self.run_control("resume")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(trace.splitlines(), [
            "systemctl --user reset-failed rice-shell.service",
            "systemctl --user restart rice-shell.service",
        ])

    def test_safe_mode_help_replays_without_starting_rice(self):
        result, trace = self.run_control("safe", SAFE_STATUS="0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("hyprctl notify", trace)
        self.assertIn("Super+Enter", trace)
        self.assertNotIn("restart rice-shell", trace)
        self.assertNotIn("start rice-shell", trace)

    def test_lock_failure_notifies_and_existing_lock_is_left_alone(self):
        result, trace = self.run_control("lock", LOCK_STATUS="3")
        self.assertLess(trace.index("fcitx -c"), trace.index("hyprlock"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("hyprctl notify", trace)
        self.assertIn("hypridle.service", result.stderr)
        result, trace = self.run_control("lock", LOCKED="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("hyprlock", trace)
        self.assertNotIn("fcitx -c", trace)
        self.assertNotIn("notify", trace)

    def test_sleep_delay_requires_compositor_lock_confirmation(self):
        # hypridle's automatic detection cannot see hyprlock inside the wrapper.
        source = (ROOT / "config/hypr/hypridle.conf").read_text()
        general = source.split("general {", 1)[1].split("\n}", 1)[0]
        settings = dict(re.findall(r"^\s*(\w+)\s*=\s*(.+)$", general, re.M))
        # Do not wait for a round trip through login1 before starting the locker.
        self.assertEqual(settings["before_sleep_cmd"], settings["lock_cmd"])
        self.assertIn("on-timeout = loginctl lock-session", source)
        self.assertIn("start-rice-shell.sh", settings["lock_cmd"])
        self.assertTrue(settings["lock_cmd"].endswith(" lock"))
        self.assertEqual(settings.get("inhibit_sleep"), "3")
        self.assertEqual(settings.get("ignore_systemd_inhibit"), "false")

    def test_status_reports_optional_plugin_and_unit_readiness(self):
        result, trace = self.run_control("status", COMPAT_STATUS="1")
        self.assertEqual(result.returncode, 0)
        for name in ("hymission", "cod29_top_edge_drag"):
            self.assertIn(f"{name}: unavailable", result.stdout)
        self.assertIn("rice-shell.service rice-shell-safe.service hypridle.service", trace)
        self.assertIn("docs/RESTORE.md", result.stdout)

    def test_status_reports_native_abi_and_legacy_mission_control_conflict(self):
        commit = "e" * 40
        result, _ = self.run_control("status", COMMIT=commit, XDG_DATA_HOME="/data root",
                                     PLUGINS='[{"name":"cod29_top_edge_drag","version":"0.1.5"}]')
        self.assertEqual(result.returncode, 0)
        self.assertIn(f"/data root/hymission/{commit}/libhymission-rice26-hg0.8.so", result.stdout)
        self.assertIn("Hyprgraphics (build): 0.8.0", result.stdout)
        self.assertIn("Mission Control", result.stdout)
        self.assertIn("0.1.5", result.stdout)
        result, _ = self.run_control("status", COMMIT=commit,
                                     PLUGINS='[{"name":"hymission","version":"0.13.0-rice26"}]')
        self.assertEqual(result.returncode, 0)
        self.assertIn("build/libcod29_top_edge_drag.so", result.stdout)
        self.assertIn("hymission: 0.13.0-rice26", result.stdout)
        self.assertNotIn("0.1.5", result.stdout)

    def test_session_uses_distro_idle_unit_until_target_link_is_installed(self):
        for installed in (False, True):
            with self.subTest(installed=installed):
                result, trace = self.run_control("session", idle_link=installed)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(trace.splitlines().count("systemctl --user start hypridle.service"),
                                 0 if installed else 1)
                if not installed:
                    self.assertLess(trace.index("import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE"),
                                    trace.index("start hypridle.service"))
                self.assertNotIn("start rice-shell.service", trace)
        result, trace = self.run_control("session", IDLE_STATUS="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("hypridle.service", result.stderr)
        self.assertIn("hyprctl plugin list", trace)

    def test_native_candidate_matches_running_commit_before_load(self):
        commit = "d" * 40
        with tempfile.TemporaryDirectory() as directory:
            checkout = Path(directory)
            script = checkout / "config/hypr/scripts/start-rice-shell.sh"
            script.parent.mkdir(parents=True)
            shutil.copy2(START_SCRIPT, script)
            build = checkout / "build"
            build.mkdir()
            stale = build / "libcod29_top_edge_drag-hg0.8.so"
            stale.write_text("a" * 40)
            generic = build / "libcod29_top_edge_drag.so"
            generic.write_text(commit)
            with patch.dict(globals(), START_SCRIPT=script):
                result, trace = self.run_control("session", COMMIT=commit)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("plugin load " + str(generic), trace)
                self.assertNotIn(stale.name, trace)
                result, trace = self.run_control("session", COMMIT=commit, PLUGIN_STATUS="1")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("plugin load " + str(generic), trace)
                self.assertNotIn(stale.name, trace)
                self.assertIn("COD-29 unavailable", result.stderr)
                self.assertIn("docs/RESTORE.md", result.stderr)
                generic.unlink()
                result, trace = self.run_control("session", COMMIT=commit)
                self.assertEqual(result.returncode, 0)
                self.assertNotIn("plugin load ", trace)
                self.assertIn("unavailable", result.stderr)

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_notification_loader_defaults_on_and_can_be_disabled(self):
        source = SHELL_QML.read_text()
        match = re.search(r'Loader\s*\{\s*id: notificationLoader\s*\n\s*(active: [^\n]+)', source)
        self.assertIsNotNone(match, "production notification loader is missing its active binding")
        binding = match.group(1)
        for setting, expected in ((None, "true:true"), ("0", "false:false"), ("1", "true:true")):
            with self.subTest(setting=setting), tempfile.TemporaryDirectory(prefix="rice-notification-gate-") as directory:
                base = Path(directory)
                main = base / "main.qml"
                main.write_text('''import QtQuick
import Quickshell
ShellRoot {
    Loader {
        id: notificationLoader
        __BINDING__
        sourceComponent: Component { Item { } }
    }
    Timer {
        interval: 100; running: true; repeat: false
        onTriggered: console.log("NOTIFICATION_GATE:" + notificationLoader.active
            + ":" + (notificationLoader.item !== null))
    }
}
'''.replace("__BINDING__", binding))
                runtime = base / "runtime"
                runtime.mkdir(mode=0o700)
                env = dict(os.environ, HOME=str(base), XDG_CONFIG_HOME=str(base / "config"),
                           XDG_STATE_HOME=str(base / "state"), XDG_RUNTIME_DIR=str(runtime),
                           QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
                if setting is None:
                    env.pop("ENABLE_NOTIFICATIONS", None)
                else:
                    env["ENABLE_NOTIFICATIONS"] = setting
                for name in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE"):
                    env.pop(name, None)
                process = subprocess.Popen(["quickshell", "--path", str(main), "--no-color"],
                                           env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                           text=True, bufsize=1)
                output = ""
                deadline = time.monotonic() + 3
                try:
                    while time.monotonic() < deadline:
                        ready, _, _ = select.select([process.stdout], [], [], 0.1)
                        if not ready:
                            if process.poll() is not None:
                                break
                            continue
                        line = process.stdout.readline()
                        output += line
                        if "NOTIFICATION_GATE:" in line:
                            break
                finally:
                    process.terminate()
                    process.wait(timeout=2)
                    process.stdout.close()
                self.assertIn("NOTIFICATION_GATE:" + expected, output, output)


if __name__ == "__main__":
    unittest.main()
