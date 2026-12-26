"""Check live launcher clipboard search against an isolated history."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SHELL = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell"
QUICKSHELL = shutil.which("quickshell") or shutil.which("qs")


@unittest.skipUnless(QUICKSHELL and shutil.which("cliphist") and os.environ.get("WAYLAND_DISPLAY"),
                     "requires Quickshell, cliphist and a Wayland session")
class LauncherClipboardTests(unittest.TestCase):
    def test_paste_is_cancelled_after_copy_failure_focus_change_or_reopen(self):
        with tempfile.TemporaryDirectory(prefix="launcher-paste-") as scratch:
            root = Path(scratch)
            shell = root / "shell"
            (shell / "launcher").mkdir(parents=True)
            (root / "clipboard-history").symlink_to(SHELL.parent / "clipboard-history", target_is_directory=True)
            for name in ("UniversalSearch.js", "LauncherSearch.js", "UniversalJob.qml"):
                (shell / "launcher" / name).symlink_to(SHELL / "launcher" / name)
            actions = (SHELL / "launcher/UniversalActions.qml").read_text()
            (shell / "launcher/UniversalActions.qml").write_text(
                actions.replace("Hyprland.activeToplevel?.address", "root.launcher.activeAddress"))
            bindir = root / "bin"
            bindir.mkdir()
            for name, body in {
                "wl-copy": 'if [ "$1" = "--" ]; then printf %s "$2"; else cat; fi > "$PASTE_FIXTURE/copied"',
                "wl-paste": 'cat "$PASTE_FIXTURE/copied"',
                "hyprctl": """printf '%s\\n' '{"address":"0x10","initialClass":"editor"}'""",
                "wtype": 'cat "$PASTE_FIXTURE/copied" >> "$PASTE_FIXTURE/pasted"',
            }.items():
                script = bindir / name
                script.write_text("#!/bin/sh\n" + body + "\n")
                script.chmod(0o755)
            env = dict(os.environ, XDG_CACHE_HOME=scratch, PASTE_FIXTURE=scratch,
                       PATH=f"{bindir}:{os.environ['PATH']}")
            env.pop("CLIPHIST_DB_PATH", None)
            subprocess.run(["cliphist", "store"], input="Clipboard fixture".encode(), env=env,
                           check=True, capture_output=True, timeout=3)
            env["PASTE_ENTRY"] = subprocess.check_output(["cliphist", "list"], env=env, timeout=3).split(b"\t", 1)[0].decode()
            qml = shell / "check.qml"
            qml.write_text('''
import QtQuick
import Quickshell
import "./launcher"
ShellRoot {
    QtObject {
        id: target
        property bool closing: false
        property bool visible: true
        property int session: 0
        property string feedback
        property string activeAddress: "0x10"
        property bool changeFocus: false
        property bool reopenAfterCopy: false
        function reopen() {
            session++; closing = false; visible = true; activeAddress = "0x10";
            actions.captureOrigin();
        }
        function dismiss() {
            closing = true; visible = false;
            if (changeFocus) activeAddress = "0x20";
            if (reopenAfterCopy) Qt.callLater(() => {
                target.reopenAfterCopy = false;
                target.reopen();
                actions.clipboardAction("copy", Quickshell.env("PASTE_ENTRY"));
            });
        }
    }
    UniversalActions { id: actions; launcher: target; sources: null }
    Timer {
        interval: 300; repeat: true; running: true
        property int step: 0
        readonly property string entry: Quickshell.env("PASTE_ENTRY")
        onTriggered: {
            switch (step++) {
            case 0: target.reopen(); actions.activate({kind: "clipboard", key: entry}); break;
            case 1:
                if (!target.closing) return Qt.exit(2);
                target.reopen(); actions.activate({kind: "emoji", value: "🙂"}); break;
            case 2:
                if (!target.closing) return Qt.exit(3);
                target.reopen(); actions.clipboardAction("paste", "999999999"); break;
            case 3:
                if (target.closing || target.feedback !== "Clipboard action failed") return Qt.exit(4);
                target.changeFocus = true; actions.clipboardAction("paste", entry); break;
            case 4:
                if (!target.closing) return Qt.exit(5);
                target.reopen(); target.changeFocus = false; target.reopenAfterCopy = true;
                actions.clipboardAction("paste", entry); break;
            default: Qt.exit(target.closing || target.feedback !== "Copied to clipboard" ? 6 : 0);
            }
        }
    }
}
''')
            result = subprocess.run([QUICKSHELL, "-p", str(qml)], env=env, text=True, capture_output=True, timeout=8)
            self.assertEqual(result.returncode, 0, (result.stdout + result.stderr)[-2400:])
            self.assertEqual((root / "pasted").read_text(), "Clipboard fixture🙂")

    def test_searches_full_history_and_refreshes_after_copy(self):
        with tempfile.TemporaryDirectory() as scratch:
            temp = Path(scratch)
            env = dict(os.environ, XDG_CACHE_HOME=scratch, XDG_CONFIG_HOME=scratch)
            for text in ("Heading " * 40 + "\nTôi nghĩ đây là dòng thứ hai",
                         "Tôi nghĩ password: private-example", "Unrelated entry"):
                subprocess.run(["cliphist", "store"], input=text, text=True, timeout=3,
                               env=env, check=True, capture_output=True)
            for name in ("launcher", "overlays", "theme", "settings"):
                (temp / name).symlink_to(SHELL / name, target_is_directory=True)
            (temp / "check.qml").write_text(r'''
import QtQuick
import Quickshell
import Quickshell.Io
import "./overlays"
import "./launcher"
import "./launcher/UniversalSearch.js" as Search

ShellRoot {
    ClipboardHistory { id: history }
    UniversalSources {
        id: sources
        active: true
        clipboardAvailable: true
        clipboardIndex: history.fresh ? Search.clipboardIndex(history.entries) : []
        store: ({disabledSources: {files: true, folders: true, recent: true, emoji: true}})
    }
    Process {
        id: writer
        command: ["sh", "-c", "printf '%s' 'Mục mới vừa được sao chép' | cliphist store"]
        onExited: code => { if (code) Qt.exit(1); }
    }

    Timer {
        running: true
        repeat: true
        interval: 30
        property bool written: false
        onTriggered: {
            if (!history.fresh) return;
            if (!written) {
                for (const [scope, query] of [["", "Tôi nghĩ"], ["clipboard", "toi nghi"]]) {
                    sources.search = {scope, query};
                    const rows = sources.matches([]).filter(row => row.item.kind === "clipboard");
                    if (rows.length !== 1 || !rows[0].item.name.includes("Tôi nghĩ đây là dòng thứ hai")) {
                        console.error("Clipboard search did not find exactly the safe text beyond the preview");
                        Qt.exit(1);
                        return;
                    }
                }
                written = true;
                writer.running = true;
            } else {
                sources.search = {scope: "", query: "muc moi"};
                if (sources.matches([]).some(row => row.item.kind === "clipboard")) Qt.quit();
            }
        }
    }
    Timer {
        interval: 4000
        running: true
        onTriggered: { console.error("Clipboard search did not load or refresh", history.fresh, history.entries.length); Qt.exit(1); }
    }
}
''')
            result = subprocess.run([QUICKSHELL, "-p", str(temp / "check.qml")], env=env,
                                    text=True, capture_output=True, timeout=8)
            errors = "\n".join(line for line in (result.stdout + result.stderr).splitlines()
                               if "ERROR" in line or "TypeError" in line)
            self.assertEqual(result.returncode, 0, errors)
