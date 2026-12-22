"""Ensure a queued theme command outlives its Dashboard presentation loader."""
import json
from pathlib import Path
import shutil
import tempfile
import unittest

from qml_fixture import run_until_markers

ROOT = Path(__file__).resolve().parents[1]
SHELL_DIR = ROOT / "config/quickshell/rice-shell"


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
class ThemeCommandLifecycleTest(unittest.TestCase):
    def prepare_shell_tree(self, base):
        for name in ("dashboard", "theme", "services"):
            (base / name).mkdir()
        shutil.copyfile(SHELL_DIR / "dashboard/Config.qml", base / "dashboard/Config.qml")
        shutil.copyfile(SHELL_DIR / "theme/Tokens.qml", base / "theme/Tokens.qml")
        shutil.copyfile(SHELL_DIR / "theme/qmldir", base / "theme/qmldir")
        (base / "services/qmldir").write_text(
            "singleton ThemeCommandQueue 1.0 ThemeCommandQueue.qml\n"
        )
        shutil.copyfile(SHELL_DIR / "services/ThemeCommandQueue.qml",
                        base / "services/ThemeCommandQueue.qml")

    def test_running_command_finishes_after_config_loader_closes(self):
        with tempfile.TemporaryDirectory(prefix="rice-theme-lifecycle-") as directory:
            base = Path(directory)
            for name in ("dashboard", "theme", "services"):
                (base / name).mkdir()
            shutil.copyfile(SHELL_DIR / "dashboard/Config.qml", base / "dashboard/Config.qml")
            shutil.copyfile(SHELL_DIR / "theme/Tokens.qml", base / "theme/Tokens.qml")
            shutil.copyfile(SHELL_DIR / "theme/qmldir", base / "theme/qmldir")
            (base / "services/qmldir").write_text(
                "singleton ThemeCommandQueue 1.0 ThemeCommandQueue.qml\n"
            )
            shutil.copyfile(SHELL_DIR / "services/ThemeCommandQueue.qml",
                            base / "services/ThemeCommandQueue.qml")
            marker = base / "completion.marker"
            slow_command = base / "slow_command.py"
            slow_command.write_text(
                "from pathlib import Path\n"
                "import sys, time\n"
                "time.sleep(0.45)\n"
                "Path(sys.argv[1]).write_text('completed')\n"
            )
            main = base / "main.qml"
            main.write_text('''import QtQuick
import Quickshell
import "./dashboard"
import "./services"
ShellRoot {
    Loader {
        id: configLoader
        active: true
        sourceComponent: Config { }
    }
    Timer {
        interval: 100; running: true; repeat: false
        onTriggered: {
            if (!configLoader.item) { console.error("THEME_LIFECYCLE_FAIL:no Config item"); return; }
            configLoader.item.queueCommand([__PYTHON__, __SLOW__, __MARKER__]);
            console.log("THEME_LIFECYCLE_STARTED:" + ThemeCommandQueue.running
                + ":" + ThemeCommandQueue.pendingCount + ":" + ThemeCommandQueue.result);
        }
    }
    Timer {
        interval: 200; running: true; repeat: false
        onTriggered: {
            configLoader.active = false;
            console.log("THEME_LIFECYCLE_CLOSED:" + ThemeCommandQueue.running
                + ":" + ThemeCommandQueue.pendingCount + ":" + ThemeCommandQueue.result);
        }
    }
    Timer {
        interval: 700; running: true; repeat: false
        onTriggered: console.log("THEME_LIFECYCLE_LATE:" + ThemeCommandQueue.running
            + ":" + ThemeCommandQueue.pendingCount + ":" + ThemeCommandQueue.result)
    }
    Timer {
        interval: 1000; running: true; repeat: false
        onTriggered: console.log("THEME_LIFECYCLE_CHECK")
    }
}
'''.replace("__PYTHON__", json.dumps(shutil.which("python3")))
            .replace("__SLOW__", json.dumps(str(slow_command)))
            .replace("__MARKER__", json.dumps(str(marker))))
            output = run_until_markers(base, main, "THEME_LIFECYCLE_CHECK", "THEME_LIFECYCLE_FAIL", timeout=4)
            self.assertIn("THEME_LIFECYCLE_CHECK", output, output)
            self.assertTrue(marker.exists(), output)
            self.assertEqual(marker.read_text(), "completed")

    def test_pending_theme_commands_keep_only_the_latest_request(self):
        with tempfile.TemporaryDirectory(prefix="rice-theme-coalesce-") as directory:
            base = Path(directory)
            self.prepare_shell_tree(base)
            marker_dir = base / "markers"
            marker_dir.mkdir()
            theme_script = base / "generate-theme.py"
            theme_script.write_text(
                "from pathlib import Path\n"
                "import sys, time\n"
                "time.sleep(0.3)\n"
                "Path(sys.argv[2], sys.argv[1] + '.done').write_text('done')\n"
            )
            main = base / "main.qml"
            qml = '''import QtQuick
import Quickshell
import "./dashboard"
ShellRoot {
    Loader { id: configLoader; active: true; sourceComponent: Config { } }
    Timer {
        interval: 100; running: true; repeat: false
        onTriggered: configLoader.item.queueCommand([__PYTHON__, __SCRIPT__, "running", __MARKERS__])
    }
    Timer {
        interval: 200; running: true; repeat: false
        onTriggered: configLoader.item.queueCommand([__PYTHON__, __SCRIPT__, "middle", __MARKERS__])
    }
    Timer {
        interval: 250; running: true; repeat: false
        onTriggered: configLoader.item.queueCommand([__PYTHON__, __SCRIPT__, "latest", __MARKERS__])
    }
    Timer { interval: 300; running: true; repeat: false; onTriggered: configLoader.active = false }
    Timer { interval: 1500; running: true; repeat: false; onTriggered: console.log("THEME_COALESCE_CHECK") }
}
'''
            main.write_text(qml.replace("__PYTHON__", json.dumps(shutil.which("python3")))
                             .replace("__SCRIPT__", json.dumps(str(theme_script)))
                             .replace("__MARKERS__", json.dumps(str(marker_dir))))
            output = run_until_markers(base, main, "THEME_COALESCE_CHECK", timeout=5)
            self.assertIn("THEME_COALESCE_CHECK", output, output)
            self.assertTrue((marker_dir / "running.done").exists(), output)
            self.assertTrue((marker_dir / "latest.done").exists(), output)
            self.assertFalse((marker_dir / "middle.done").exists(), output)

    def test_command_failure_remains_visible_in_queue_status(self):
        with tempfile.TemporaryDirectory(prefix="rice-theme-command-error-") as directory:
            base = Path(directory)
            self.prepare_shell_tree(base)
            failing_command = base / "fail.py"
            failing_command.write_text("raise SystemExit(7)\n")
            main = base / "main.qml"
            qml = '''import QtQuick
import Quickshell
import "./dashboard"
import "./services"
ShellRoot {
    Loader { id: configLoader; active: true; sourceComponent: Config { } }
    Timer {
        interval: 100; running: true; repeat: false
        onTriggered: configLoader.item.queueCommand([__PYTHON__, __FAIL__])
    }
    Timer {
        interval: 500; running: true; repeat: false
        onTriggered: console.log("THEME_ERROR_STATUS:" + ThemeCommandQueue.result)
    }
}
'''
            main.write_text(qml.replace("__PYTHON__", json.dumps(shutil.which("python3")))
                             .replace("__FAIL__", json.dumps(str(failing_command))))
            output = run_until_markers(base, main, "THEME_ERROR_STATUS:", timeout=4)
            self.assertIn("THEME_ERROR_STATUS:Command failed (exit 7)", output, output)

    def test_shell_reload_waits_for_running_command_after_config_closes(self):
        with tempfile.TemporaryDirectory(prefix="rice-theme-reload-queue-") as directory:
            base = Path(directory)
            self.prepare_shell_tree(base)
            marker = base / "completion.marker"
            slow_command = base / "slow_command.py"
            slow_command.write_text(
                "from pathlib import Path\n"
                "import sys, time\n"
                "time.sleep(0.45)\n"
                "Path(sys.argv[1]).write_text('completed')\n"
            )
            main = base / "main.qml"
            qml = '''import QtQuick
import Quickshell
import "./dashboard"
import "./services"
ShellRoot {
    id: root
    property int reloadCount: 0
    Loader { id: configLoader; active: true; sourceComponent: Config { } }
    Connections {
        target: ThemeCommandQueue
        function onReloadRequested() { root.reloadCount += 1; }
    }
    Timer {
        interval: 100; running: true; repeat: false
        onTriggered: configLoader.item.queueCommand([__PYTHON__, __SLOW__, __MARKER__])
    }
    Timer {
        interval: 150; running: true; repeat: false
        onTriggered: configLoader.item.reloadShell()
    }
    Timer { interval: 250; running: true; repeat: false; onTriggered: configLoader.active = false }
    Timer {
        interval: 900; running: true; repeat: false
        onTriggered: console.log("THEME_RELOAD_COUNT:" + root.reloadCount)
    }
}
'''
            main.write_text(qml.replace("__PYTHON__", json.dumps(shutil.which("python3")))
                             .replace("__SLOW__", json.dumps(str(slow_command)))
                             .replace("__MARKER__", json.dumps(str(marker))))
            output = run_until_markers(base, main, "THEME_RELOAD_COUNT:", timeout=4)
            self.assertIn("THEME_RELOAD_COUNT:1", output, output)
            self.assertTrue(marker.exists(), output)

    def test_hung_theme_worker_blocks_writes_and_releases_queued_reload(self):
        with tempfile.TemporaryDirectory(prefix="rice-hung-theme-") as directory:
            base = Path(directory)
            self.prepare_shell_tree(base)
            (base / "theme/Tokens.qml").write_text('''pragma Singleton
import QtQml
QtObject {
    property bool isValid: true
    property string mode: "dark"
    property var parsedData: ({})
    function reloadTheme() {}
}
''')
            # Shorten the watchdog only in the disposable queue copy.
            queue = base / "services/ThemeCommandQueue.qml"
            source = queue.read_text()
            self.assertIn('"150s"', source)
            queue.write_text(source.replace('"150s"', '"0.4s"').replace('"--kill-after=30s"', '"--kill-after=0.2s"'))
            worker = base / "config/hypr/scripts/generate-theme.py"
            worker.parent.mkdir(parents=True)
            worker.write_text('''from pathlib import Path
import time
with Path(__file__).with_suffix(".log").open("a") as log:
    log.write("started\\n")
time.sleep(2)
Path(__file__).with_suffix(".done").touch()
''')
            main = base / "main.qml"
            main.write_text('''import QtQuick
import Quickshell
import "./services"
ShellRoot {
    id: root
    property int reloads: 0
    property var results: []
    Connections {
        target: ThemeCommandQueue
        function onThemeModeFinished(requestId, outcome, actualMode) {
            root.results.push(requestId + "=" + outcome);
        }
        function onReloadRequested() {
            ++root.reloads;
            if (!ThemeCommandQueue.recoveryRequired || ThemeCommandQueue.running)
                console.error("EARLY_RELOAD");
            check.restart();
        }
    }
    Component.onCompleted: {
        for (let i = 0; i < 3; ++i)
            ThemeCommandQueue.requestThemeMode("light", "dark");
        ThemeCommandQueue.requestShellReload();
        console.log("PENDING:" + ThemeCommandQueue.pendingCount + ":" + ThemeCommandQueue.reloadPending);
    }
    Timer {
        id: check
        interval: 100
        onTriggered: {
            const retry = ThemeCommandQueue.requestThemeMode("light", "dark");
            console.log("HUNG_RESULT:" + root.results.join(",") + ":" + root.reloads
                + ":" + retry + ":" + ThemeCommandQueue.result);
        }
    }
}
''')
            output = run_until_markers(base, main, "HUNG_RESULT:", timeout=3)
            self.assertIn("PENDING:1:true", output, output)
            self.assertNotIn("EARLY_RELOAD", output, output)
            self.assertIn("HUNG_RESULT:2=superseded,1=unconfirmed:1:0:Command timed out", output, output)
            self.assertEqual(worker.with_suffix(".log").read_text().splitlines(), ["started"])
            self.assertFalse(worker.with_suffix(".done").exists(), output)

    def test_unconfirmed_timeout_does_not_start_queued_mutation_and_allows_reload(self):
        with tempfile.TemporaryDirectory(prefix="rice-theme-timeout-") as directory:
            base = Path(directory)
            self.prepare_shell_tree(base)
            main = base / "main.qml"
            marker = base / "mutation.marker"
            main.write_text('''import QtQuick
import Quickshell
import "./services"
ShellRoot {
    id: root
    property int reloads: 0
    Connections {
        target: ThemeCommandQueue
        function onReloadRequested() { ++root.reloads; }
    }
    Component.onCompleted: {
        ThemeCommandQueue.queueCommand(["sh", "-c", "sleep 0.15; exit 124"]);
        ThemeCommandQueue.queueCommand(["touch", @MARKER@]);
        ThemeCommandQueue.requestShellReload();
    }
    Timer {
        interval: 700; running: true
        onTriggered: console.log("THEME_TIMEOUT:" + root.reloads + ":" + ThemeCommandQueue.recoveryRequired)
    }
}
'''.replace('@MARKER@', json.dumps(str(marker))))
            output = run_until_markers(base, main, "THEME_TIMEOUT:", timeout=4)
            self.assertIn("THEME_TIMEOUT:1:true", output, output)
            self.assertFalse(marker.exists(), output)


if __name__ == "__main__":
    unittest.main()
