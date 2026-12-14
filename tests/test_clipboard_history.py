import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


BACKEND = Path(__file__).resolve().parents[1] / "config/quickshell/clipboard-history/clipboard.py"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")


@unittest.skipUnless(shutil.which("cliphist") and shutil.which("file"), "cliphist and file required")
class ClipboardHistoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        bindir = self.home / "bin"
        bindir.mkdir()
        copier = bindir / "wl-copy"
        copier.write_text(f"#!{sys.executable}\nimport json, os, pathlib, sys\n"
                          "root = pathlib.Path(os.environ['HOME'])\n"
                          "(root / 'copied').write_bytes(sys.stdin.buffer.read())\n"
                          "(root / 'copy-args').write_text(json.dumps(sys.argv[1:]))\n")
        copier.chmod(0o755)
        self.env = {**os.environ, "HOME": str(self.home), "XDG_CACHE_HOME": str(self.home / "cache"),
                    "XDG_CONFIG_HOME": str(self.home / "config"), "PATH": f"{bindir}:{os.environ['PATH']}"}
        self.env.pop("CLIPHIST_DB_PATH", None)

    def backend(self, action, entry=None):
        command = [sys.executable, str(BACKEND), action]
        if entry is not None:
            command.append(entry)
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr or result.stdout)
        return json.loads(result.stdout)

    def store(self, payload):
        subprocess.run(["cliphist", "store"], input=payload, env=self.env, check=True, capture_output=True)
        return self.backend("list")["entries"][0]["id"]

    def test_empty_history(self):
        self.assertEqual(self.backend("list"), {"entries": []})

    def test_text_preview_never_executes_content_or_changes_clipboard(self):
        text = "Tiếng Việt\n$(touch unsafe); <b>plain text</b>\t'quoted'"
        entry = self.store(text.encode())
        preview = self.backend("preview", entry)
        self.assertEqual(preview["text"], text)
        self.assertEqual(preview["kind"], "text")
        self.assertFalse((self.home / "copied").exists())

    def test_image_preview_and_copy_keep_original_bytes(self):
        entry = self.store(PNG)
        preview = self.backend("preview", entry)
        self.assertEqual(base64.b64decode(preview["source"].split(",", 1)[1]), PNG)
        self.assertEqual(preview["kind"], "image")
        self.backend("copy", entry)
        self.assertEqual((self.home / "copied").read_bytes(), PNG)
        self.assertEqual(json.loads((self.home / "copy-args").read_text()), ["--type", "image/png"])

    def test_text_copy_keeps_newlines(self):
        for payload in ("Tiếng Việt\nline two\n".encode(), b'{"message": "clipboard"}\n'):
            with self.subTest(payload=payload):
                self.backend("copy", self.store(payload))
                self.assertEqual((self.home / "copied").read_bytes(), payload)
                self.assertEqual(json.loads((self.home / "copy-args").read_text()), ["--type", "text/plain;charset=utf-8"])

    def test_paste_checks_focus_and_uses_the_target_apps_shortcut(self):
        for name, body in {
            "hyprctl": 'test "$*" = "activewindow -j" && cat "$HOME/active-window"',
            "wtype": 'printf "%s\\n" "$@" > "$HOME/paste-args"',
        }.items():
            script = self.home / "bin" / name
            script.write_text("#!/bin/sh\n" + body + "\n")
            script.chmod(0o755)

        active = self.home / "active-window"
        args = self.home / "paste-args"
        active.write_text(json.dumps({"address": "0x20", "initialClass": "editor"}))
        result = subprocess.run([sys.executable, str(BACKEND), "paste", "0x10"], env=self.env,
                                capture_output=True, text=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("error", json.loads(result.stdout))
        self.assertFalse(args.exists())
        for app, expected in (
                ("editor", ["-M", "ctrl", "-k", "v", "-m", "ctrl"]),
                ("kitty", ["-M", "ctrl", "-M", "shift", "-k", "v", "-m", "shift", "-m", "ctrl"])):
            with self.subTest(app=app):
                active.write_text(json.dumps({"address": "0x10", "initialClass": app}))
                self.assertEqual(self.backend("paste", "0x10"), {"ok": True})
                self.assertEqual(args.read_text().splitlines(), expected)

    def test_delete_preserves_other_entries(self):
        keep = self.store(b"keep this")
        remove = self.store(b"delete this")
        self.backend("delete", remove)
        self.assertEqual([entry["id"] for entry in self.backend("list")["entries"]], [keep])

    def test_clear_only_affects_isolated_history(self):
        self.store(b"first")
        self.store(b"second")
        self.backend("wipe")
        self.assertEqual(self.backend("list"), {"entries": []})

    def test_invalid_id_does_not_delete_history(self):
        self.store(b"keep")
        result = subprocess.run([sys.executable, str(BACKEND), "delete", "1; echo unsafe"],
                                env=self.env, capture_output=True, text=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("error", json.loads(result.stdout))
        self.assertEqual(len(self.backend("list")["entries"]), 1)



@unittest.skipUnless(shutil.which("qml6"), "qml6 required")
class ClipboardPasteTimerTest(unittest.TestCase):
    def test_deferred_paste_reserves_work_process_and_runs_once(self):
        from test_island_monitor_dispatch import extract_qml_block
        source = (BACKEND.parent.parent / "rice-shell/overlays/ClipboardHistory.qml").read_text()
        restore = extract_qml_block(source, "Timer {\n        id: restoreFocus;")
        reload = extract_qml_block(source, "Timer {\n        id: reload;")
        settled = extract_qml_block(source, "function settled(")
        qml = '''import QtQuick
Item {
    id: root
    property bool pastePending: true
    property bool pasteStarted: false
    property bool presented: false
    property bool standalone: false
    property var previews: new Map()
    property var preview: ({})
    property string target: "0x123"
    QtObject { id: search; function clear() {} }
    QtObject {
        id: work
        property bool running: true
        property int pastes: 0
        property int lists: 0
        function start(action, arg) {
            if (action === "paste" && arg === root.target) pastes++;
            else if (action === "list") lists++;
            running = true;
        }
    }
''' + restore + "\n" + reload + "\n" + settled + '''
    Component.onCompleted: {
        reload.restart();
        settled();
    }
    Timer {
        interval: 90; running: true
        onTriggered: {
            if (work.pastes || work.lists || !restoreFocus.running)
                throw new Error("pending paste did not reserve work or retry");
            work.running = false;
        }
    }
    Timer {
        interval: 180; running: true
        onTriggered: {
            if (work.pastes !== 1 || work.lists || !root.pasteStarted)
                throw new Error("paste not dispatched exactly once");
            root.settled();
            work.running = false;
        }
    }
    Timer {
        interval: 260; running: true
        onTriggered: {
            if (work.pastes !== 1 || work.lists || restoreFocus.running)
                throw new Error("stale settle restarted paste");
            root.pastePending = false;
        }
    }
    Timer {
        interval: 340; running: true
        onTriggered: {
            if (work.pastes !== 1 || work.lists !== 1)
                throw new Error("list did not resume after paste");
            Qt.exit(73);
        }
    }
}
'''
        with tempfile.TemporaryDirectory(prefix="rice-clipboard-timer-") as directory:
            path = Path(directory) / "main.qml"
            path.write_text(qml)
            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")
            result = subprocess.run(["qml6", "-f", str(path), "--quit-after", "2000"],
                                    env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 73, result.stdout + result.stderr)


    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_hung_paste_releases_modal_and_kills_worker_group(self):
        from qml_fixture import isolated_qs_env
        from test_island_monitor_dispatch import extract_qml_block

        source = (BACKEND.parent.parent / "rice-shell/overlays/ClipboardHistory.qml").read_text()
        request = extract_qml_block(source, "component Request: Process").replace('"5s"', '"0.2s"')
        work = extract_qml_block(source, "Request {\n        id: work")
        parse = extract_qml_block(source, "function parse(")
        with tempfile.TemporaryDirectory(prefix="rice-clipboard-hang-") as directory:
            base = Path(directory)
            backend = base / "hang.py"
            backend.write_text(
                "import os, signal, subprocess, time\n"
                "child = subprocess.Popen(['sleep', '30'], "
                "preexec_fn=lambda: signal.signal(signal.SIGTERM, signal.SIG_IGN))\n"
                "open(os.path.join(os.environ['HOME'], 'starts'), 'a').write(str(child.pid) + '\\n')\n"
                "time.sleep(30)\n"
            )
            qml = base / "shell.qml"
            qml.write_text('''import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
    id: root
    property bool standalone: false
    property bool presented: false
    property bool pastePending: true
    property bool pasteStarted: true
    property string error: ""
    property string backend: Quickshell.shellDir + "/hang.py"
    property bool busy: work.running
    QtObject { id: search; function forceActiveFocus(): void {} }
    Component.onCompleted: work.start("paste", "0x123")
    Timer {
        interval: 1600; running: true
        onTriggered: {
            if (!root.busy && !root.pastePending && !root.pasteStarted && root.presented && root.error
                    && root.parse("null").error)
                console.log("PASTE_RELEASED");
            Qt.quit();
        }
    }
''' + parse + "\n" + request + "\n" + work + "\n}\n")
            result = subprocess.run(["quickshell", "-p", str(qml), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=4)
            self.assertIn("PASTE_RELEASED", result.stdout + result.stderr)
            starts = (base / "starts").read_text().splitlines()
            self.assertEqual(len(starts), 1)
            stat = Path("/proc") / starts[0] / "stat"
            try:
                self.assertEqual(stat.read_text().rsplit(")", 1)[1].split()[0], "Z")
            except FileNotFoundError:
                pass


if __name__ == "__main__":
    unittest.main()
