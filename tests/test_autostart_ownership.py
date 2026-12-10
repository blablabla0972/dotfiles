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
                       TRACE=str(trace), PATH=str(stub_bin) + os.pathsep + os.environ["PATH"])
            env.pop("MALLOC_CONF", None)
            env.pop("QS_DISABLE_CRASH_HANDLER", None)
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
