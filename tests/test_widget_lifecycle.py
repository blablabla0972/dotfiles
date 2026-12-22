"""Use actual layer-shell input, persistent preferences and an isolated compositor."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

from qml_fixture import SHELL


@unittest.skipUnless(os.environ.get("RICE_PRIVATE_OUTPUT_TEST") == "1" and os.environ.get("SWAYSOCK"),
                     "requires private Wayland compositor")
class WidgetLifecycleTest(unittest.TestCase):
    def test_keyboard_cancel_save_dialog_unload_and_restore(self):
        with tempfile.TemporaryDirectory(prefix="rice-widget-") as tmp:
            base = Path(tmp)
            for name in ("widgets", "settings", "dashboard", "island", "theme", "services"):
                (base / name).symlink_to(SHELL / name)
            (base / "shell.qml").write_text("""
import QtQuick
import Quickshell
import Quickshell.Io
import "./settings"
import "./widgets"

ShellRoot {
    id: root
    SettingsPreferences { id: store; watching: true }
    Loader {
        id: host
        active: true
        sourceComponent: WidgetHost {
            targetScreen: Quickshell.screens[0]
            preferences: store
        }
    }
    IpcHandler {
        target: "widgets"
        function begin(): void { host.item.begin(); }
        function dialog(up: bool): void { host.item.dialogOpen = up; }
        function enable(value: bool): void { host.active = value; }
        function state(): string {
            const view = host.item;
            return JSON.stringify({loaded: !!view, ready: store.editable, saved: store.values.widgetPlacements,
                editing: view?.editing, input: view?.interactive, draft: view?.draft, rendered: view?.rendered,
                revision: store.revision});
        }
    }
}
""")
            env = dict(os.environ, HOME=tmp, XDG_CONFIG_HOME=str(base / ".config"), XDG_STATE_HOME=str(base / "state"),
                       XDG_CACHE_HOME=str(base / "cache"), QT_QUICK_BACKEND="software")
            qs = os.environ.get("RICE_TEST_QUICKSHELL", "quickshell")
            keyboard = subprocess.Popen(["wtype", "-s", "20000"], env=env)
            with (base / "output").open("w") as output:
                proc = subprocess.Popen([qs, "--path", str(base / "shell.qml"), "--no-color"], env=env,
                                        stdout=output, stderr=subprocess.STDOUT)
            def ipc(method, *args):
                cmd = [qs, "ipc", "--pid", str(proc.pid), "call", "widgets", method, *args]
                return subprocess.run(cmd, capture_output=True, text=True, timeout=3, env=env).stdout
            def wait_for(predicate):
                deadline = time.monotonic() + 5
                last = {}
                while time.monotonic() < deadline and proc.poll() is None:
                    raw = ipc("state").strip()
                    last = json.loads(raw) if raw.startswith("{") else {}
                    if predicate(last):
                        return last
                    time.sleep(.05)
                self.fail(f"Widget state {last}. " + (base / "output").read_text()[-1400:])
            def keys(*args):
                subprocess.run(["wtype", *args], env=env, capture_output=True, check=True, timeout=3)
            try:
                orig = wait_for(lambda s: s.get("ready") and s.get("rendered") == 3)
                self.assertFalse(orig["input"])
                ipc("begin")
                st = wait_for(lambda s: s.get("input"))
                x = st["draft"][0]["x"]
                time.sleep(.24)
                keys("-k", "Right")
                wait_for(lambda s: s["draft"][0]["x"] > x)
                ipc("dialog", "true")
                self.assertTrue(wait_for(lambda s: not s.get("input"))["editing"])
                ipc("dialog", "false")
                wait_for(lambda s: s.get("input"))
                time.sleep(.18)
                keys("-k", "Escape")
                cancelled = wait_for(lambda s: not s["editing"])
                self.assertEqual(cancelled["revision"], orig["revision"])
                ipc("begin")
                width = wait_for(lambda s: s["input"])["draft"][0]["width"]
                time.sleep(.22)
                keys("-M", "shift", "-k", "Right", "-m", "shift")
                wait_for(lambda s: s["draft"][0]["width"] > width)
                keys("-k", "Return")
                saved = wait_for(lambda s: not s["editing"] and s["ready"] and s["saved"])
                self.assertEqual(saved["saved"][0]["x"], x)
                self.assertGreater(saved["saved"][0]["width"], width)
                ipc("enable", "false")
                wait_for(lambda s: s.get("loaded") is False)
                ipc("enable", "true")
                restored = wait_for(lambda s: s.get("rendered") == 3)
                self.assertEqual(restored["saved"], saved["saved"])
                self.assertFalse(restored["input"])
            finally:
                for child in (proc, keyboard):
                    child.terminate()
                    child.wait(timeout=4)
            output = (base / "output").read_text()
            for error in ("TypeError", "ReferenceError", "Binding loop", "Cannot assign", "is not a type"):
                self.assertNotIn(error, output, output[-1200:])
