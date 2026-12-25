"""Exercise the file tray's JSON protocol and persistence in an isolated HOME."""
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from urllib.parse import quote

BACKEND = (Path(__file__).resolve().parents[1]
           / "config/quickshell/rice-shell/services/file_tray.py")


class FileTrayTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="rice-tray-")
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.env = dict(os.environ, HOME=str(self.home), XDG_STATE_HOME=str(self.home / "state"))
        self.state = self.home / "state/rice-file-tray/pinned.json"
        self.unpinned = []
        self.revision = 0

    def request(self, operation, **fields):
        self.revision += 1
        request = dict(operation=operation, revision=self.revision, unpinned=self.unpinned, **fields)
        native = os.environ.get("RICE_TEST_DESKTOP_BINARY")
        command = [native, "file-tray", "--once"] if native else [sys.executable, str(BACKEND)]
        process = subprocess.run(
            command,
            input=json.dumps(request) + "\n", env=self.env, text=True, capture_output=True, timeout=12,
        )
        self.assertEqual(process.returncode, 0, process.stderr)
        response = json.loads(process.stdout)
        self.assertEqual(response["revision"], self.revision)
        self.unpinned = response.get("unpinned", self.unpinned)
        return response

    def file(self, name, contents=b"original"):
        path = self.home / name
        path.write_bytes(contents)
        return path

    def test_local_uris_deduplicate_and_remote_uris_are_rejected(self):
        path = self.file("Báo cáo 50% #1.txt")
        folder = self.home / "Tài liệu"
        folder.mkdir()
        remote = next(iter(self.request("add", urls=["file://other" + quote(str(path))])["items"]), None)
        self.assertIsNone(remote)
        pretty = "file://" + str(path).replace("%", "%25").replace("#", "%23")
        reply = self.request("add", urls=[pretty, path.as_uri(),
                                         "file://localhost" + quote(str(path)), folder.as_uri()])
        self.assertEqual([(row["name"], row["directory"]) for row in reply["items"]],
                         [(path.name, False), (folder.name, True)])
        self.assertFalse(reply["error"])
        self.assertEqual(reply["items"][0]["uri"], path.as_uri())
        self.assertEqual([row["size"] for row in reply["items"]], [path.stat().st_size, None])
        self.assertTrue(all("size" not in row for row in self.unpinned))
        self.assertEqual(len(self.request("refresh")["items"]), 2)
        self.unpinned = []
        self.assertEqual(self.request("refresh")["items"], [])

    def test_caps_pin_mode_and_restart(self):
        paths = [self.file(f"{index}.txt") for index in range(130)]
        reply = self.request("add", urls=[path.as_uri() for path in paths])
        self.assertEqual(len(reply["items"]), 128)
        self.assertTrue(reply["error"])
        ids = [row["id"] for row in reply["items"]]
        for item_id in ids[:32]:
            self.assertFalse(self.request("pin", id=item_id, pinned=True)["error"])
        self.assertTrue(self.request("pin", id=ids[32], pinned=True)["error"])
        self.assertEqual(stat.S_IMODE(self.state.stat().st_mode), 0o600)
        self.unpinned = []
        restored = self.request("refresh")["items"]
        self.assertEqual(len(restored), 32)
        self.assertTrue(all(row["pinned"] and row["available"] for row in restored))

    def test_revalidates_both_paths_and_identity_at_each_use(self):
        path = self.file("source.txt")
        other = self.file("other.txt", b"replacement")
        alias = self.home / "alias.txt"
        alias.symlink_to(path)
        row = self.request("add", urls=[path.as_uri()])["items"][0]
        item_id = row["id"]
        launcher = dict(row, originPath=str(alias))
        reply = self.request("add", urls=[launcher])
        self.assertEqual(len(reply["items"]), 1)
        self.assertEqual(reply["items"][0]["originPath"], str(alias))
        for blocked in (alias, path):
            reply = self.request("drag", id=item_id, exclusions=[str(blocked)])
            self.assertNotIn("uri", reply)
            self.assertFalse(reply["items"][0]["available"])
        self.assertEqual(self.request("drag", id=item_id)["uri"], path.as_uri())
        version = self.request("refresh")["items"][0]["fileVersion"]
        path.write_bytes(b"modified original")
        self.assertNotEqual(self.request("refresh")["items"][0]["fileVersion"], version)
        self.assertFalse(self.request("pin", id=item_id, pinned=True)["error"])
        alias.unlink()
        alias.symlink_to(other)
        self.assertFalse(self.request("refresh")["items"][0]["available"])
        self.assertTrue(self.request("open", id=item_id)["error"])
        alias.unlink()
        alias.symlink_to(path)
        path.unlink()
        self.assertFalse(self.request("refresh")["items"][0]["available"])
        other.rename(path)
        self.unpinned = []
        self.assertFalse(self.request("refresh")["items"][0]["available"])
        self.assertTrue(self.request("add", urls=[launcher])["error"])

    def test_quicklook_open_revalidates_a_receipt_without_adding_to_tray(self):
        report = self.file("Ảnh chụp.png")
        row = self.request("add", urls=[report.as_uri()])["items"][0]
        self.request("clear")
        response = self.request("open-reference", row=row)
        self.assertEqual(response["command"][-1], str(report))
        self.assertEqual(response["items"], [])
        shown = self.request("reveal-reference", row=row)
        self.assertEqual(shown["command"][-1], str(report.parent))
        self.assertEqual(shown["items"], [])
        self.assertNotIn("command", self.request("reveal-reference", row=row, exclusions=[str(report)]))
        self.assertNotIn("command", self.request("open-reference", row=row, exclusions=[str(report)]))
        report.write_bytes(b"changed after preview")
        self.assertNotIn("command", self.request("open-reference", row=row))
        self.assertNotIn("command", self.request("reveal-reference", row=row))

    def test_actions_preserve_literal_paths_and_recheck_launcher_versions(self):
        report = self.file("Báo cáo $report.txt")
        tools = self.home / "bin"
        tools.mkdir()
        opener = tools / "xdg-open"
        opener.write_text("#!/bin/sh\n")
        copier = tools / "wl-copy"
        copier.write_text('#!/bin/sh\nprintf "%s" "$2" > "$HOME/mime"\ncat > "$HOME/copied"\n')
        for executable in (opener, copier):
            executable.chmod(0o700)
        self.env["PATH"] = str(tools) + os.pathsep + self.env["PATH"]
        row = self.request("add", urls=[report.as_uri()])["items"][0]
        report.write_bytes(b"updated")
        self.assertTrue(self.request("add", urls=[row])["error"])
        item_id = row["id"]
        self.assertEqual(self.request("open", id=item_id)["command"], [str(opener), str(report)])
        self.assertEqual(self.request("reveal", id=item_id)["command"], [str(opener), str(report.parent)])
        self.assertFalse(self.request("copy-uri", id=item_id)["error"])
        self.assertEqual((self.home / "mime").read_text(), "text/uri-list")
        self.assertEqual((self.home / "copied").read_bytes(), (report.as_uri() + "\r\n").encode())

    def test_corrupt_state_is_reported_and_originals_are_never_removed(self):
        self.state.parent.mkdir(parents=True)
        self.state.write_text('{"version":1,"pinned":[{"id":"bogus"}]}')
        reply = self.request("refresh")
        self.assertEqual(reply["items"], [])
        self.assertTrue(reply["error"])
        one, two = self.file("first"), self.file("second")
        reply = self.request("add", urls=[one.as_uri(), two.as_uri()])
        self.assertEqual(len(reply["items"]), 2)
        pinned_id = reply["items"][0]["id"]
        broken = self.state.read_bytes()
        self.assertTrue(self.request("pin", id=pinned_id, pinned=True)["error"])
        self.assertEqual(self.state.read_bytes(), broken)
        self.state.rename(self.state.with_suffix(".preserved"))
        self.assertFalse(self.request("pin", id=pinned_id, pinned=True)["error"])
        self.assertEqual([row["id"] for row in self.request("clear")["items"]], [pinned_id])
        self.assertEqual(self.request("remove", ids=[pinned_id])["items"], [])
        self.assertEqual(one.read_bytes(), b"original")
        self.assertEqual(two.read_bytes(), b"original")


@unittest.skipUnless(os.environ.get("RICE_TEST_QUICKSHELL"), "requires compatible Quickshell")
class FileTrayQmlTest(unittest.TestCase):
    def test_island_closes_the_preview_worker_before_unloading(self):
        import shutil
        import wave

        # Exercise the real descriptor lease with a private, unlocked output fixture.
        with tempfile.TemporaryDirectory(prefix="rice-media-") as directory:
            base = Path(directory)
            for name in ("services", "launcher", "theme", "island", "overlays", "dashboard", "settings"):
                shutil.copytree(BACKEND.parent.parent / name, base / name, symlinks=True)
            helper = base / "hyprctl"
            helper.write_text('#!/bin/sh\n[ "$*" = "-j locked" ] && echo false\n')
            helper.chmod(0o700)
            source = base / "music.wav"
            with wave.open(str(source), "wb") as stream:
                stream.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                stream.writeframes(bytes(48000))
            shell = base / "shell.qml"
            shell.write_text("""
import QtQuick
import Quickshell
import Quickshell.Io
import "./island"
import "./launcher"
import "./overlays"
import "./services"

ShellRoot {
    Window {
        visible: true
        width: 720; height: 448
        IslandTray { id: tray; anchors.fill: parent }
    }
    Component.onCompleted: FileTray.addUrls(["@URI@"])
    Timer {
        interval: 40
        running: true
        repeat: true
        onTriggered: if (tray.safe && !FileTray.busy && FileTray.items.length) {
            stop();
            tray.preview(0);
        }
    }
    IpcHandler {
        target: "fixture"
        function dismiss(): void { tray.closePreview(); }
    }
}
""".replace("@URI@", source.as_uri()))
            qs = os.environ["RICE_TEST_QUICKSHELL"]
            env = dict(os.environ, HOME=str(base), XDG_RUNTIME_DIR=str(base), XDG_STATE_HOME=str(base / "state"),
                       XDG_CACHE_HOME=str(base / "cache"), XDG_CONFIG_HOME=str(base / "config"),
                       PATH=str(base) + os.pathsep + os.environ["PATH"], QT_QPA_PLATFORM="offscreen",
                       QT_QUICK_BACKEND="software", PULSE_SERVER="unix:" + str(base / "no-audio"))
            with (base / "run.log").open("w+") as log:
                shell_process = subprocess.Popen([qs, "-p", shell, "--no-color"], env=env,
                                                 stdout=log, stderr=subprocess.STDOUT)
                try:
                    def wait_for_snapshot(present):
                        for _ in range(100):
                            if shell_process.poll() is not None:
                                break
                            if any(base.glob("rice-quick-look-*/source-*/media.wav")) == present:
                                return
                            time.sleep(0.04)
                        self.fail(f"Expected snapshot present={present}. " + (base / "run.log").read_text()[-800:])

                    wait_for_snapshot(True)
                    time.sleep(0.25)
                    subprocess.run([qs, "ipc", "--pid", str(shell_process.pid), "call", "fixture", "dismiss"],
                                   env=env, capture_output=True, check=True, timeout=4)
                    wait_for_snapshot(False)
                    self.assertIsNone(shell_process.poll())
                finally:
                    if shell_process.poll() is None:
                        shell_process.terminate()
                    shell_process.wait(timeout=5)

    def test_worker_and_drawer_keep_unpinned_refs_over_reload(self):
        root = BACKEND.parent.parent
        with tempfile.TemporaryDirectory(prefix="rice-tray-qml-") as directory:
            base = Path(directory)
            for subdir in ("services", "dashboard", "launcher", "theme", "island"):
                (base / subdir).symlink_to(root / subdir)
            source = Path.home() / "QML Báo cáo.txt"
            source.write_bytes(b"original")
            self.addCleanup(source.unlink, missing_ok=True)
            (base / "shell.qml").write_text("""
import QtQuick
import Quickshell
import "./dashboard"
import "./services"

ShellRoot {
    id: shell
    property int stage: 0
    property string uri: "@URI@"
    PersistentProperties {
        id: retained
        reloadableId: "riceFileTray"
        property string unpinnedJson: "[]"
        property bool requestedReload: false
        onLoaded: {
            FileTray.retention = retained;
            FileTray.refresh();
        }
    }
    Window {
        visible: true
        width: 360
        height: 460
        FileTrayDrawer {
            id: drawer
            anchors.fill: parent
            onCloseRequested: shell.stage = 6
        }
    }
    Timer {
        running: true
        repeat: true
        interval: 25
        onTriggered: {
            if (FileTray.busy || !FileTray.retention) return;
            if (retained.requestedReload && shell.stage === 0) {
                if (FileTray.items.length !== 1) {
                    shell.stage = -1;
                    throw Error("Unpinned reference missing after reload: " + retained.unpinnedJson
                        + " | " + FileTray.error);
                }
                shell.stage = 3;
                FileTray.addUrls(["file://remote.invalid/tmp/other"]);
            } else if (shell.stage === 0) {
                shell.stage = 1;
                FileTray.addUrls([shell.uri]);
            } else if (shell.stage === 1) {
                if (FileTray.error || FileTray.items.length !== 1 || !drawer.selected)
                    throw Error("Worker did not add URI: " + FileTray.error);
                retained.requestedReload = true;
                shell.stage = 2;
                Quickshell.reload(false);
            } else if (shell.stage === 3) {
                if (!FileTray.error || FileTray.items.length !== 1) throw Error("Invalid URI was accepted");
                shell.stage = 4;
                drawer.removeSelected();
            } else if (shell.stage === 4) {
                if (FileTray.items.length) throw Error("Reference was not removed");
                drawer.closeRequested();
            } else if (shell.stage === 6) {
                console.log("FILE_TRAY_OK");
                Qt.quit();
            }
        }
    }
}
""".replace("@URI@", source.as_uri()))
            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")
            process = subprocess.Popen(
                [os.environ["RICE_TEST_QUICKSHELL"], "--path", str(base / "shell.qml"), "--no-color"],
                env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            )
            try:
                output, _ = process.communicate(timeout=8)
            except subprocess.TimeoutExpired:
                process.kill()
                output, _ = process.communicate()
                self.fail(output[:2000] + output[-2500:])
            self.assertIn("FILE_TRAY_OK", output[-3500:])
            self.assertNotIn("TypeError:", output[-3500:])
            self.assertEqual(source.read_bytes(), b"original")


@unittest.skipUnless(os.environ.get("RICE_PRIVATE_OUTPUT_TEST") == "1" and os.environ.get("SWAYSOCK"),
                     "requires private Wayland keyboard input")
class FileTrayKeyboardTest(unittest.TestCase):
    def test_add_remove_and_close_with_keyboard(self):
        with tempfile.TemporaryDirectory(prefix="rice-tray-keys-") as directory:
            root = BACKEND.parent.parent
            base = Path(directory)
            for subdir in ("services", "dashboard", "launcher", "theme", "island"):
                (base / subdir).symlink_to(root / subdir)
            path = Path.home() / "keyboard file.txt"
            path.write_bytes(b"original")
            self.addCleanup(path.unlink, missing_ok=True)
            (base / "shell.qml").write_text("""
import QtQuick
import Quickshell
import Quickshell.Io
import "./dashboard"
import "./services"

ShellRoot {
    id: shell
    property bool closed: false
    ShellPresentation { id: presentation }
    Window {
        id: window
        title: "Rice tray keyboard fixture"
        visible: true
        width: 430
        height: 510
        FileTrayDrawer {
            id: drawer
            anchors.fill: parent
            presentationState: presentation
            onCloseRequested: shell.closed = true
        }
    }
    IpcHandler {
        target: "trayKeys"
        function focus(): void { drawer.initialFocus(); }
        function state(): string {
            return JSON.stringify({picker: presentation.hasHold("trayEdit"), active: window.active,
                items: FileTray.items.length, closed: shell.closed, busy: FileTray.busy,
                error: FileTray.error, focus: window.activeFocusItem?.text ?? ""});
        }
    }
}
""")
            qs = os.environ["RICE_TEST_QUICKSHELL"]
            output = base / "qs.log"
            with output.open("w") as log:
                process = subprocess.Popen([qs, "--path", str(base / "shell.qml"), "--no-color"],
                                           stdout=log, stderr=subprocess.STDOUT)
            keyboard = subprocess.Popen(["wtype", "-s", "20000"], stdout=subprocess.DEVNULL,
                                        stderr=subprocess.DEVNULL)
            try:
                def ipc(method="state"):
                    result = subprocess.run([qs, "ipc", "--pid", str(process.pid), "call", "trayKeys", method],
                                            text=True, capture_output=True, timeout=2)
                    return json.loads(result.stdout) if result.stdout.startswith("{") else {}

                def wait_for(predicate):
                    deadline = time.monotonic() + 6
                    while time.monotonic() < deadline:
                        state = ipc()
                        if state and predicate(state):
                            return
                        time.sleep(.06)
                    self.fail(f"Unexpected tray state: {state}\n" + output.read_text()[-2200:])

                def keys(*args):
                    subprocess.run(["wtype", *args], check=True, capture_output=True, timeout=4)

                wait_for(lambda state: not state["busy"])
                subprocess.run(["swaymsg", '[title="^Rice tray keyboard fixture$"] focus'],
                               capture_output=True, check=True, timeout=3)
                wait_for(lambda state: state["active"])
                ipc("focus")
                keys("-k", "Return")
                wait_for(lambda state: state["picker"])
                keys("-M", "ctrl", "-k", "l", "-m", "ctrl", str(path), "-k", "Return")
                wait_for(lambda state: state["items"] == 1 and not state["picker"])
                ipc("focus")
                keys("-k", "Tab", "-k", "Tab", "-k", "Delete")
                wait_for(lambda state: state["items"] == 0)
                keys("-k", "Escape")
                wait_for(lambda state: state["closed"])
                self.assertEqual(path.read_bytes(), b"original")
            finally:
                keyboard.terminate()
                keyboard.wait(timeout=3)
                process.terminate()
                process.wait(timeout=3)
