import base64
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest


BACKEND = Path(__file__).resolve().parents[1] / "config/quickshell/clipboard-history/clipboard.py"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", "."))
PRIVATE_COMPOSITOR = (os.environ.get("RICE_PRIVATE_CLIPBOARD_TEST") == "1"
                      and RUNTIME.parent == Path("/tmp") and RUNTIME.name.startswith("rice-lab.")
                      and Path.home() == RUNTIME / "home"
                      and os.environ.get("WAYLAND_DISPLAY") == "wayland-1"
                      and (RUNTIME / "wayland-1").is_socket())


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
                    "XDG_CONFIG_HOME": str(self.home / "config"), "XDG_STATE_HOME": str(self.home / "state"),
                    "XDG_RUNTIME_DIR": str(self.home), "PATH": f"{bindir}:{os.environ['PATH']}"}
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
        paste_script = self.home / "bin" / "wl-paste"
        paste_script.write_text("#!/bin/sh\ncat \"$HOME/copied\"\n")
        paste_script.chmod(0o755)
        entry = self.store(b"owned")
        active.write_text(json.dumps({"address": "0x10", "initialClass": "editor"}))
        self.backend("copy", entry)
        self.assertEqual(self.backend("paste", "0x10|" + entry), {"ok": True})
        (self.home / "copied").write_bytes(b"replaced")
        rejected = subprocess.run([sys.executable, str(BACKEND), "paste", "0x10|" + entry], env=self.env, capture_output=True, text=True)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("error", json.loads(rejected.stdout))
        self.backend("copy", entry)
        for app, expected in (
                ("editor", ["-M", "ctrl", "-k", "v", "-m", "ctrl"]),
                ("kitty", ["-M", "ctrl", "-M", "shift", "-k", "v", "-m", "shift", "-m", "ctrl"])):
            with self.subTest(app=app):
                active.write_text(json.dumps({"address": "0x10", "initialClass": app}))
                self.assertEqual(self.backend("paste", "0x10|" + entry), {"ok": True})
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

    def test_privacy_markers_never_reach_the_history_command(self):
        probe = self.home / "bin/cliphist"
        probe.write_text('#!/bin/sh\ntouch "$HOME/observed"\n')
        probe.chmod(0o700)
        for state in ("sensitive", "clear", "nil", "unknown"):
            with self.subTest(state=state):
                (self.home / "observed").unlink(missing_ok=True)
                result = subprocess.run([sys.executable, str(BACKEND), "capture-store"],
                                        input=b"private fixture", env=dict(self.env, CLIPBOARD_STATE=state),
                                        capture_output=True, timeout=3)
                self.assertEqual(result.returncode, 0)
                self.assertFalse((self.home / "observed").exists())
        subprocess.run([sys.executable, str(BACKEND), "capture-store"], input=b"ordinary",
                       env=dict(self.env, CLIPBOARD_STATE="data"), check=True, timeout=3)
        self.assertTrue((self.home / "observed").exists())

    def test_capture_enforces_entry_and_byte_limits(self):
        for index in range(751):
            subprocess.run(["cliphist", "-max-items", "1000", "store"], input=f"fixture {index}".encode(),
                           env=self.env, check=True, capture_output=True)
        command = [sys.executable, str(BACKEND), "capture-store"]
        subprocess.run(command, input=b"retention boundary", env=self.env, check=True, capture_output=True)
        retained = self.backend("list")["entries"]
        self.assertEqual(len(retained), 750)
        self.assertEqual((retained[0]["preview"], retained[-1]["preview"]), ("retention boundary", "fixture 2"))
        subprocess.run(command, input=b"x" * 5_000_001, env=self.env, check=True, capture_output=True)
        self.assertEqual(self.backend("list")["entries"], retained)

    def test_dead_subscription_cannot_record_after_resume(self):
        owner, callback = socket.socketpair()
        with callback:
            owner.close()
            subprocess.run([sys.executable, str(BACKEND), "capture-store", "watch"],
                           input=b"stale", env=self.env, stdout=callback, check=True, timeout=3)
        self.assertEqual(self.backend("list"), {"entries": []})

    def test_owner_disconnect_during_read_discards_the_event(self):
        lock = self.home / "state/rice-clipboard/capture.lock"

        def reading():
            if not lock.exists():
                return False
            with lock.open() as probe:
                try:
                    fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    return True
            return False

        owner, callback = socket.socketpair()
        with owner, callback, subprocess.Popen([sys.executable, str(BACKEND), "capture-store", "watch"],
                                               env=self.env, stdin=subprocess.PIPE, stdout=callback) as store:
            wait_for(reading)
            owner.close()
            store.communicate(input=b"interrupted", timeout=3)
            self.assertEqual(store.returncode, 0)
        self.assertEqual(self.backend("list"), {"entries": []})


def wait_for(predicate):
    until = time.monotonic() + 5
    while not predicate():
        if time.monotonic() >= until:
            raise AssertionError("clipboard state did not settle")
        time.sleep(.05)


class ClipboardStartupTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.state = self.root / "rice-clipboard"
        self.state.mkdir()
        self.env = dict(os.environ, XDG_RUNTIME_DIR=temp.name, XDG_STATE_HOME=temp.name,
                        PATH=f"{temp.name}:{os.environ['PATH']}")

    def start(self, script):
        paste = self.root / "wl-paste"
        paste.write_text("#!/bin/sh\n" + script)
        paste.chmod(0o700)
        process = subprocess.Popen([sys.executable, str(BACKEND), "capture-watch"], env=self.env,
                                   start_new_session=True, stdout=subprocess.DEVNULL)

        def stop():
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=5)
        self.addCleanup(stop)
        return process

    def action(self, name):
        result = subprocess.check_output([sys.executable, str(BACKEND), "capture-" + name],
                                         env=self.env, timeout=7)
        return json.loads(result)["capture"]

    def test_status_probe_cannot_claim_the_watcher_slot(self):
        with (self.state / "capture.lock").open("a") as reader, (self.root / "rice-clipboard-watcher.lock").open("a") as probe:
            for handle in (reader, probe):
                fcntl.flock(handle, fcntl.LOCK_EX)
            process = self.start('shift; "$@" </dev/null; exec sleep 30')
            with self.assertRaises(subprocess.TimeoutExpired):
                process.wait(timeout=.3)
        wait_for(lambda: self.action("status") == "active")

    def test_failed_resume_never_clears_pause(self):
        marker = self.state / "paused"
        marker.touch()
        self.start("exit 0")
        wait_for(lambda: self.action("status") == "paused")
        self.assertEqual(self.action("resume"), "unavailable")
        self.assertTrue(marker.exists())
        self.assertEqual(self.action("status"), "paused")

    def test_unremovable_pause_marker_never_reports_active(self):
        # A directory is unremovable even if the test runs with elevated privileges.
        marker = self.state / "paused"
        marker.mkdir()
        self.start('shift; "$@" </dev/null; exec sleep 30')
        wait_for(lambda: self.action("status") == "paused")
        self.assertEqual(self.action("resume"), "unavailable")
        self.assertEqual(self.action("status"), "paused")

    def test_abandoned_resume_leaves_the_subscription_paused(self):
        marker = self.state / "paused"
        marker.touch()
        self.start('shift; "$@" </dev/null; exec sleep 30')
        wait_for(lambda: self.action("status") == "paused")
        with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as client:
            client.connect(str(self.root / "rice-clipboard.sock"))
            client.sendall(b"capture-resume")
        self.assertEqual(self.action("status"), "paused")
        self.assertTrue(marker.exists())
        self.assertEqual(self.action("resume"), "active")
        self.assertEqual(self.action("status"), "active")

    def test_transient_watcher_restarts_on_failure_for_both_backends(self):
        autostart = (BACKEND.parents[2] / "hypr/config/autostart.lua").read_text()
        command = next(line.split("'")[1] for line in autostart.splitlines() if "capture-watch" in line)
        bindir = self.root / "bin"
        bindir.mkdir()
        self.env.update(RICE_BACKEND_DIR=str(bindir), XDG_CONFIG_HOME=str(self.root))
        for name in ("systemd-run", "rice-clipboard"):
            stub = (bindir if name == "rice-clipboard" else self.root) / name
            stub.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
            stub.chmod(0o700)
        for mode, backend in [("1", "rust"), ("0", "python")]:
            with self.subTest(backend=backend):
                args = subprocess.check_output(["sh", "-c", command], text=True,
                                               env=dict(self.env, RICE_RUST_BACKENDS=mode), timeout=3).splitlines()
                self.assertIn(f"--unit=rice-clipboard-{backend}.service", args)
                self.assertIn("--property=Restart=on-failure", args)
                self.assertIn("--property=RestartSec=3s", args)
                self.assertEqual(args[-1], "capture-watch")

    def test_watcher_stops_reporting_active_when_subscription_dies(self):
        process = self.start('echo $$ > "$XDG_RUNTIME_DIR/child"; shift; "$@" </dev/null; exec sleep 30')
        wait_for(lambda: self.action("status") == "active")
        os.kill(int((self.root / "child").read_text()), signal.SIGKILL)
        self.assertNotEqual(process.wait(timeout=5), 0)
        self.assertEqual(self.action("status"), "unavailable")


@unittest.skipUnless(PRIVATE_COMPOSITOR, "requires the private clipboard compositor fixture")
class ClipboardCaptureWatcherTest(unittest.TestCase):
    def test_pause_drops_current_selection_and_survives_watcher_restart(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            env = dict(os.environ, CLIPHIST_DB_PATH=str(root / "db"), XDG_STATE_HOME=str(root / "state"))
            command = [sys.executable, str(BACKEND)]

            def backend(action):
                return json.loads(subprocess.check_output([*command, action], env=env, timeout=10))

            def copy(value):
                subprocess.run(["wl-copy", "--type", "text/plain", value], env=env, check=True,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)

            def start():
                return subprocess.Popen([*command, "capture-watch"], env=env, start_new_session=True,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            def stop(process):
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGTERM)
                    process.wait(timeout=5)

            def contents():
                return [entry["preview"] for entry in backend("list")["entries"]]

            def start_legacy():
                return subprocess.Popen(["wl-paste", "--watch", "cliphist", "store"], env=env,
                                        start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            marker = Path(env["XDG_STATE_HOME"]) / "rice-clipboard/paused"
            legacy = start_legacy()
            try:
                copy("synthetic legacy watcher")
                wait_for(lambda: "synthetic legacy watcher" in contents())
                duplicate = start()
                try:
                    self.assertEqual(duplicate.wait(timeout=5), 0)
                finally:
                    stop(duplicate)
                self.assertEqual(backend("capture-status"), {"capture": "unavailable"})
                self.assertEqual(backend("capture-pause"), {"capture": "unavailable"})
                self.assertFalse(marker.exists())
            finally:
                stop(legacy)

            watcher = start()
            try:
                wait_for(lambda: backend("capture-status") == {"capture": "active"})
                legacy = start_legacy()
                try:
                    wait_for(lambda: backend("capture-status") == {"capture": "unavailable"})
                    self.assertEqual(backend("capture-pause"), {"capture": "unavailable"})
                    self.assertFalse(marker.exists())
                finally:
                    stop(legacy)
                if b"--sensitive" in subprocess.run(["wl-copy", "--help"], capture_output=True).stdout:
                    subprocess.run(["wl-copy", "--sensitive", "synthetic marked selection"], env=env,
                                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
                copy("synthetic before pause")
                wait_for(lambda: "synthetic before pause" in contents())
                self.assertNotIn("synthetic marked selection", contents())
                self.assertEqual(backend("capture-pause"), {"capture": "paused"})
                self.assertEqual(backend("capture-pause"), {"capture": "paused"})
                copy("synthetic private clipboard selection")
                self.assertNotIn("synthetic private clipboard selection", contents())
                stop(watcher)
                watcher = start()
                wait_for(lambda: backend("capture-status") == {"capture": "paused"})
                self.assertEqual(backend("capture-resume"), {"capture": "active"})
                self.assertEqual(backend("capture-resume"), {"capture": "active"})
                self.assertNotIn("synthetic private clipboard selection", contents())
                stop(watcher)
                watcher = start()
                wait_for(lambda: backend("capture-status") == {"capture": "active"})
                for index in range(5):
                    self.assertEqual(backend("capture-pause"), {"capture": "paused"})
                    copy(f"synthetic rapid private {index}")
                    self.assertEqual(backend("capture-resume"), {"capture": "active"})
                copy("synthetic after resume")
                wait_for(lambda: "synthetic after resume" in contents())
                self.assertFalse(any("rapid private" in item for item in contents()))
                self.assertNotIn("synthetic private clipboard selection", contents())
            finally:
                stop(watcher)

@unittest.skipUnless(shutil.which("qml6"), "qml6 required")
class ClipboardPasteTimerTest(unittest.TestCase):
    def test_search_never_pastes_a_stale_result(self):
        from test_island_monitor_dispatch import extract_qml_block
        source = (BACKEND.parent.parent / "rice-shell/overlays/ClipboardHistory.qml").read_text()
        keys = extract_qml_block(source, "Keys.onPressed: event =>").split("=>", 1)[1]
        click = extract_qml_block(source[source.index("id: row\n"):], "onClicked:").split(":", 1)[1]
        accepted = next(line.strip() for line in source.splitlines() if "onAccepted:" in line)
        qml = '''import QtQuick
Item {
    id: root
    property bool presented: true
    property bool fresh: true
    property bool pastePending: false
    property bool pasteStarted: false
    property string pasteEntry: "1"
    property bool details: false
    property string filter: "all"
    property string confirm
    property string error
    property string target: "0x10"
    property var entries: [{id: "1", search: "old"}, {id: "2", search: "new"}]
    readonly property bool busy: work.running
    QtObject { id: history; property int currentIndex: 0; readonly property int count: root.results.length }
    QtObject { id: work; property bool running: false; property string copied; function start(action, id) { copied = id } }
    QtObject {
        id: search
        property string text
        property bool inputMethodComposing: false
        signal accepted()
        ''' + accepted + '''
        function press(event) ''' + keys + '''
    }
    QtObject {
        id: row
        property int index: 0
        property var modelData: root.entries[0]
        function click() ''' + click + '''
    }
''' + extract_qml_block(source, "function choose(") + "\n" + "\n".join(
            line for line in source.splitlines() if any(name in line for name in
            ("readonly property bool canPaste:", "readonly property var selected:", "readonly property string selectedId:"))
        ) + "\n" + extract_qml_block(source, "readonly property var results:") + '''
    Component.onCompleted: {
        const digit = {key: Qt.Key_1, modifiers: 0};
        search.press(digit);
        if (digit.accepted || work.copied) return Qt.exit(51); // number triggered paste
        search.text = "missing";
        search.accepted();
        row.click();
        if (work.copied) throw new Error("empty result pasted");
        search.text = "new";
        row.click();
        if (work.copied) return Qt.exit(52); // stale delegate pasted
        fresh = false;
        search.accepted();
        row.modelData = root.entries[1];
        row.click();
        if (work.copied) throw new Error("refresh pending");
        fresh = true;
        search.accepted();
        if (work.copied !== "2") throw new Error("Enter missed current result");
        work.copied = ""; pastePending = false;
        row.click();
        if (work.copied !== "2") throw new Error("click missed current result");
        Qt.exit(73);
    }
}
'''
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "main.qml"
            path.write_text(qml)
            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")
            result = subprocess.run(["qml6", "-f", str(path), "--quit-after", "500"],
                                    env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 73, result.stdout + result.stderr)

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
    property string pasteEntry: "1"
    QtObject { id: search; function clear() {} }
    QtObject {
        id: work
        property bool running: true
        property int pastes: 0
        property int lists: 0
        function start(action, arg) {
            if (action === "paste" && arg.startsWith(root.target + "|")) pastes++;
            else if (action === "list") lists++;
            running = true;
        }
    }
''' + restore + "\n" + reload + "\n" + settled + '''
    Component.onCompleted: {
        reload.pending = true;
        settled();
    }
    Timer {
        interval: 90; running: true
        onTriggered: {
            if (work.pastes || work.lists || reload.running || !restoreFocus.running)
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


@unittest.skipUnless(PRIVATE_COMPOSITOR and shutil.which("quickshell") and shutil.which("wtype"),
                     "requires Quickshell and wtype in the private compositor fixture")
class ClipboardOverlayRuntimeTest(unittest.TestCase):
    def test_slow_destructive_actions_escape_empty_target_and_copy(self):
        from qml_fixture import copy_component, isolated_qs_env, offline_material

        with tempfile.TemporaryDirectory(prefix="rice-clipboard-overlay-") as directory:
            base = Path(directory)
            shell_dir = base / "rice-shell"
            (shell_dir / "overlays").mkdir(parents=True)
            (base / "clipboard-history").mkdir()
            copy_component(shell_dir, "overlays/ClipboardHistory.qml")
            offline_material(shell_dir)
            for name in ("GlassSurface.qml", "glass-rim.vert.qsb", "glass-rim.frag.qsb"):
                shutil.copyfile(BACKEND.parent.parent / "rice-shell/theme" / name, shell_dir / "theme" / name)
            (shell_dir / "theme/qmldir").write_text("singleton Tokens 1.0 Tokens.qml\nGlassSurface 1.0 GlassSurface.qml\n")
            backend = base / "clipboard-history/clipboard.py"
            backend.write_text('''#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
action = sys.argv[1] if len(sys.argv) > 1 else ""
log = Path(os.environ["HOME"]) / "clipboard-actions.log"
if action == "version": print("db-path\\t" + str(Path(os.environ["HOME"]) / "db"))
elif action == "list":
    actions = log.read_text().splitlines() if log.exists() else []
    if "wipe-finished" not in actions:
        if "delete-finished" not in actions:
            print("1\\tfirst clipboard")
        print("2\\tsecond clipboard")
elif action == "capture-status":
    attempts = log.with_name("probe")
    if not attempts.exists():
        attempts.touch()
        print(json.dumps({"capture": "paused"}))
    else: print(json.dumps({"capture": "active"}))
elif action == "capture-resume": raise SystemExit(1)
elif action in {"delete", "wipe"}:
    log.open("a").write(action + "-started\\n")
    time.sleep(.65)
    log.open("a").write(action + "-finished\\n")
    print(json.dumps({"ok": True}))
elif action == "copy":
    log.open("a").write("copy\\n")
    print(json.dumps({"ok": True}))
else: raise SystemExit(1)
''')
            bindir = base / "bin"
            bindir.mkdir()
            backend.chmod(0o700)
            (bindir / "rice-clipboard").symlink_to(backend)
            cli = bindir / "cliphist"
            cli.write_text(f'#!{sys.executable}\nimport os, sys\n'
                           f'os.execv(sys.executable, [sys.executable, {str(backend)!r}, sys.argv[-1]])\n')
            focus = bindir / "hyprctl"
            focus.write_text("#!/bin/sh\nprintf '{}\\n'\n")
            for stub in (cli, focus):
                stub.chmod(0o700)
            script = shell_dir / "shell.qml"
            script.write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import "overlays"
ShellRoot {
    id: root
    ClipboardHistory { id: clip; reducedMotion: true }
    Component.onCompleted: clip.showOn(Quickshell.screens[0])
    Process {
        id: escapeKey
        command: ["wtype", "-s", "150", "-k", "Escape", "-s", "50"]
        onExited: code => { if (code) root.fail("Escape injection failed"); }
    }
    function control(name, item = clip.contentItem, accessible = false) {
        if ((accessible ? item.Accessible.name : item.objectName) === name) return item;
        for (const child of item.children) {
            const object = control(name, child, accessible);
            if (object) return object;
        }
        return null;
    }
    function submit() {
        const submit = control("clipboard-confirm-submit");
        if (!submit.visible || !submit.enabled) return fail("confirmation button unavailable");
        submit.clicked();
        escapeKey.running = true;
    }
    Timer {
        id: scenario
        interval: 35; repeat: true; running: true
        property int phase: -3
        onTriggered: {
            if (escapeKey.running) return;
            const capture = root.control("clipboard-capture");
            if (phase < 0) {
                if (!capture?.enabled || !capture.visible) return;
                if (phase === -3 && clip.captureState === "paused") {
                    capture.clicked();
                    phase++;
                } else if (phase === -2 && clip.captureState === "unavailable") {
                    if (capture.text !== "Retry") return root.fail("stale paused label");
                    capture.clicked();
                    phase++;
                } else if (phase === -1 && clip.captureState === "active") {
                    phase++;
                }
                return;
            }
            const paste = root.control("clipboard-action-paste");
            const copy = root.control("clipboard-action-copy");
            const status = root.control("clipboard-action-status");
            if (phase === 0) {
                if (!clip.fresh || clip.target === null || !paste) return;
                if (clip.entries.length !== 2) return root.fail("history not loaded");
                const list = root.control("Clipboard entries", clip.contentItem, true);
                if (!root.control("Search clipboard history", clip.contentItem, true)?.activeFocus || !root.control("Đóng lịch sử clipboard", clip.contentItem, true)
                        || !list?.currentItem?.Accessible.selected || clip.reveal !== 1)
                    return root.fail("missing focus, accessible controls or initial selection");
                const first = list.currentItem;
                clip.move(1);
                if (first.Accessible.selected || !list.currentItem?.Accessible.selected || clip.selectedId !== "2")
                    return root.fail("accessible selection did not follow navigation");
                clip.move(-1);
                if (clip.target !== "" || paste.enabled || !status.visible
                        || !status.text.includes("No target window"))
                    return root.fail("paste did not explain missing destination");
                clip.choose("paste");
                if (clip.busy) return root.fail("empty-target paste started");
                if (!copy.enabled) return root.fail("copy disabled without destination");
                copy.clicked();
                phase = 1;
            } else if (phase === 1 && !clip.presented) {
                clip.showOn(null, "0x123");
                phase = 2;
            } else if (phase === 2 && clip.fresh && paste?.enabled) {
                root.control("clipboard-action-delete").clicked();
                if (clip.confirm !== "delete") return root.fail("delete did not ask for confirmation");
                escapeKey.running = true;
                phase = 3;
            } else if (phase === 3 && !clip.confirm) {
                if (!clip.presented || clip.busy) return root.fail("Escape did not cancel confirmation");
                root.control("clipboard-action-delete").clicked();
                root.submit();
                phase = 4;
            } else if (phase === 4 || phase === 6) {
                if (!clip.destructivePending || !clip.presented || !status.visible
                        || status.text !== "Deleting…" || root.control("clipboard-confirm-cancel").visible
                        || root.control("clipboard-confirm-submit").visible)
                    return root.fail("Escape changed the submitted operation, pending=" + clip.destructivePending
                                     + ", status=" + status.text + ", confirm=" + clip.confirm);
                clip.choose(phase === 4 ? "delete" : "wipe");
                if (clip.confirm) return root.fail("operation accepted duplicate submission");
                phase++;
            } else if (phase === 5 && !clip.destructivePending && clip.fresh) {
                if (!clip.presented || clip.error || clip.entries.length !== 1 || clip.selectedId !== "2")
                    return root.fail("delete completion failed");
                clip.confirm = "wipe";
                root.submit();
                phase = 6;
            } else if (phase === 7 && !clip.destructivePending && clip.fresh) {
                if (!clip.presented || clip.error || clip.entries.length)
                    return root.fail("wipe completion failed");
                console.log("CLIPBOARD_OVERLAY_OK");
                Qt.quit();
            }
        }
    }
    function fail(message) { console.error("CLIPBOARD_OVERLAY_FAIL " + message); Qt.exit(1); }
    Timer {
        interval: 6000; running: true
        onTriggered: root.fail("timed out at phase " + scenario.phase + ", fresh=" + clip.fresh
                               + ", target=" + clip.target + ", confirm=" + clip.confirm + ", error=" + clip.error)
    }
}
''')
            env = dict(isolated_qs_env(base), QT_QPA_PLATFORM="wayland", RICE_BACKEND_DIR=str(bindir),
                       XDG_RUNTIME_DIR=str(RUNTIME), WAYLAND_DISPLAY="wayland-1", PATH=f"{bindir}:{os.environ['PATH']}")
            result = subprocess.run(["quickshell", "--path", str(script), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=8)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output[-3000:])
            self.assertIn("CLIPBOARD_OVERLAY_OK", output)
            actions = (Path(env["HOME"]) / "clipboard-actions.log").read_text().splitlines()
            self.assertEqual(actions, ["copy", "delete-started", "delete-finished", "wipe-started", "wipe-finished"])


if __name__ == "__main__":
    unittest.main()
