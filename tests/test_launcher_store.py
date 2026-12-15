"""Exercise launcher persistence through Quickshell's real QML runtime."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
LAUNCHER = ROOT / "config/quickshell/rice-shell/launcher"


@unittest.skipUnless(shutil.which("qs"), "requires compatible Quickshell")
class LauncherPreferencesTests(unittest.TestCase):
    def test_favorites_search_and_quicklink_update(self):
        with tempfile.TemporaryDirectory(prefix="launcher-preferences-") as temp:
            base = Path(temp)
            for component in ("launcher", "settings", "theme"):
                (base / component).symlink_to(LAUNCHER.parent / component, target_is_directory=True)
            apps = base / "data/applications"
            apps.mkdir(parents=True)
            (apps / "rice-fixture.desktop").write_text(
                "[Desktop Entry]\nType=Application\nName=Trình soạn thảo Rice\nExec=true\n", encoding="utf-8")
            qml = base / "check.qml"
            qml.write_text('''
import QtQuick
import Quickshell
import "./launcher"
import "./settings"
ShellRoot {
    id: root
    LauncherStore { id: state }
    Window {
        width: 640; height: 900; visible: true
        LauncherSettings { id: panel; width: parent.width; store: state }
    }
    function find(items, matches) {
        for (const item of items) {
            if (matches(item)) return item;
            const child = find(item.children || [], matches);
            if (child) return child;
        }
        return null;
    }
    Timer {
        interval: 60; repeat: true; running: true
        property int phase: 0
        onTriggered: {
            if (!state.ready || !panel.applications.length) {
                if (++phase > 24) Qt.exit(2);
                return;
            }
            if (phase < 30) {
                root.find(panel.children, item => item.objectName === "launcher-favorites").text = "trinh soan";
                phase = 30;
                return;
            }
            if (phase === 30) {
                const result = root.find(panel.children, item => item.text === "Trình soạn thảo Rice");
                if (!result) { console.error("Favorites search did not display the fixture"); Qt.exit(3); return; }
                state.saveQuicklink("Original", "https://example.org");
                phase = 31;
                return;
            }
            const edit = root.find(panel.children, item => item.text === "Edit");
            edit.click();
            const address = root.find(panel.children, item => item.placeholderText === "https:// or absolute path");
            address.text = "https://example.net";
            const update = root.find(panel.children, item => item.text === "Update" || item.text === "Save");
            update.click();
            if (state.quicklinks.length !== 1 || state.quicklinks[0].target !== "https://example.net") {
                console.error("Editing a Quicklink duplicated the original");
                Qt.exit(4);
                return;
            }
            if (state.saveQuicklink("Script", "javascript:alert(1)") || state.quicklinks.length !== 1) {
                console.error("Quicklink accepted an unsupported target");
                Qt.exit(5);
                return;
            }
            Qt.quit();
        }
    }
}
''', encoding="utf-8")
            result = subprocess.run(
                ["qs", "--no-color", "-p", str(qml)], capture_output=True, text=True, timeout=10,
                env=dict(os.environ, XDG_DATA_HOME=str(base / "data"), XDG_CONFIG_HOME=str(base / "config"),
                         XDG_STATE_HOME=str(base / "state"), QT_QPA_PLATFORM="offscreen",
                         QT_QUICK_BACKEND="software"))
            self.assertEqual(result.returncode, 0, (result.stdout + result.stderr)[-4500:])
            self.assertNotIn("TypeError", result.stderr)


@unittest.skipUnless(shutil.which("qs") and os.environ.get("WAYLAND_DISPLAY"),
                     "requires Quickshell and a live Wayland session")
class LauncherStoreTests(unittest.TestCase):
    def test_audio_action_failures_only_reach_the_requesting_session(self):
        from test_island_monitor_dispatch import extract_qml_block
        shell = (LAUNCHER.parent / "shell.qml").read_text()
        audio = (LAUNCHER.parent / "services/Audio.qml").read_text()
        with tempfile.TemporaryDirectory(prefix="launcher-audio-") as directory:
            base = Path(directory)
            # Mute commands fail. Volume commands exit successfully without changing the device.
            stub = base / "wpctl"
            stub.write_text('#!/bin/sh\n[ "$1" = set-volume ]\n')
            stub.chmod(0o755)
            commands = "\n".join(extract_qml_block(audio, marker) for marker in (
                "function setMicVolume(", "function toggleMicMute(", "function requestOutputMute(",
                "function runAudioCommand(", "function confirmAudioChange(",
                "property Process _audioCommand:", "property Timer _commandTimeout:"))
            self.assertIn('"wpctl"', commands)
            commands = commands.replace("PwNode", "var").replace('"wpctl"', json.dumps(str(stub)))
            commands = commands.replace("interval: 2500", "interval: 350")
            (base / "AudioBackend.qml").write_text("""
import QtQuick
import Quickshell.Io
QtObject {
    id: root
    property var sink: ({id: 1, audio: {muted: false}})
    property var source: ({id: 2, audio: {muted: false, volume: 0.5}})
    property bool available: true
    property bool micAvailable: true
    property bool muted: false
    property bool micMuted: false
    property bool changeBusy: commandTimeout.running || audioCommand.running
    property bool micBusy: changeBusy
    property string error: ""
    @@COMMANDS@@
}
""".replace("@@COMMANDS@@", commands))
            methods = "\n".join(extract_qml_block(shell, "function " + name + "(") for name in (
                "trackAudio", "finishLauncherAudio", "launcherFeedback", "runLauncherAction"))
            connection = extract_qml_block(shell, "Connections {\n        target: Audio")
            handler = extract_qml_block(connection, "function onChangeBusyChanged(")
            qml = base / "check.qml"
            qml.write_text("""
import QtQuick
import Quickshell
ShellRoot {
    id: root
    AudioBackend { id: backend }
    Connections { target: backend; @@HANDLER@@ }
    property var audioRequester: null
    property int audioSession: -1
    @@METHODS@@
    QtObject {
        id: launcher
        property bool visible: true
        property bool closing: false
        property int session: 1
        property string feedback: ""
    }
    Timer {
        interval: 20; repeat: true; running: true
        property int phase: 0
        readonly property var cases: [
            ["volume-mute-on", 0, "Could not change output settings"],
            ["mic-mute-on", 0, "Could not change microphone settings"],
            ["mic-set", 65, "Audio change could not be confirmed"],
            ["mic-set", 50, "Audio updated"],
            ["mic-mute", 0, "Reopened"],
            ["mic-set", 70, "Closed"]
        ]
        onTriggered: {
            if (backend.changeBusy || root.audioRequester) return;
            if (phase && launcher.feedback !== cases[phase - 1][2]) {
                console.error("Wrong feedback at phase", phase, launcher.feedback);
                Qt.exit(1); return;
            }
            if (phase === cases.length) { console.log("AUDIO_OK"); Qt.quit(); return; }
            const entry = cases[phase++];
            root.runLauncherAction(launcher, entry[0], entry[1]);
            if (launcher.feedback !== "Adjusting audio…") { Qt.exit(2); return; }
            if (entry[2] === "Reopened") { launcher.session++; launcher.feedback = "Reopened"; }
            if (entry[2] === "Closed") { launcher.visible = false; launcher.feedback = "Closed"; }
        }
    }
}
""".replace("@@METHODS@@", methods.replace("launcher: Launcher", "launcher: var"))
               .replace("@@HANDLER@@", handler).replace("Audio.", "backend."))
            result = subprocess.run(["qs", "--no-color", "-p", str(qml)], capture_output=True, text=True,
                                    env=dict(os.environ, LC_ALL="C"), timeout=8)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output[-2500:])
            self.assertIn("AUDIO_OK", output)

    def test_clear_during_copy_rejects_its_completion_after_reload(self):
        from test_island_monitor_dispatch import extract_qml_block
        with tempfile.TemporaryDirectory(prefix="rice-history-") as directory:
            root = Path(directory)
            for component in ("launcher", "settings"):
                (root / component).symlink_to(LAUNCHER.parent / component, target_is_directory=True)
            store = root / "history.json"
            copy = extract_qml_block((LAUNCHER.parent / "shell.qml").read_text(),
                                     "Process {\n        id: copyResult")
            copy = copy.replace("property Launcher requester", "property var requester").replace(
                "launcher: Launcher", "launcher: var")
            stub = root / "wl-copy"
            stub.write_text("#!/bin/sh\nsleep .1\n")
            stub.chmod(0o755)
            qml = root / "history.qml"
            source = """
import QtQuick
import Quickshell
import Quickshell.Io
import "./launcher"
ShellRoot {
    id: root
    property int session: 1
    property string feedback: ""
    function launcherFeedback(_owner, _session, message) { feedback = message; }
    LauncherStore { id: launcherStore; path: @@STORE@@ }
    @@PROCESS@@
    Timer {
        interval: 20; repeat: true; running: true
        property int phase: 0
        onTriggered: {
            if (!launcherStore.ready || launcherStore.saving || copyResult.running) return;
            if (phase === 0) {
                if (launcherStore.calculations.length !== (@@RELOAD@@ ? 1 : 0)) { Qt.exit(1); return; }
                if (@@RELOAD@@) {
                    if (launcherStore.calculations[0].value !== "4") { Qt.exit(4); return; }
                    console.log("CLEAR_OK"); Qt.quit(); return;
                }
                launcherStore.recordCalculation("seed", "0");
                copyResult.request(root, "2", "1+1");
                launcherStore.clearHistory(true);
                phase++;
            } else if (phase === 1) {
                if (root.feedback !== "Copied to clipboard" || launcherStore.calculations.length) { Qt.exit(2); return; }
                copyResult.request(root, "4", "2+2");
                phase++;
            } else {
                if (launcherStore.calculations[0]?.value !== "4") { Qt.exit(3); return; }
                console.log("COPY_OK");
                Qt.quit();
            }
        }
    }
}
""".replace("@@STORE@@", json.dumps(str(store))).replace("@@PROCESS@@", copy)
            for reload in (False, True):
                qml.write_text(source.replace("@@RELOAD@@", json.dumps(reload)))
                result = subprocess.run(["qs", "--no-color", "-p", str(qml)], capture_output=True, text=True,
                                        env=dict(os.environ, PATH=directory + ":" + os.environ["PATH"]), timeout=6)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output[-2500:])
                self.assertIn("CLEAR_OK" if reload else "COPY_OK", output)
                if not reload:
                    self.assertEqual([r["value"] for r in json.loads(store.read_text())["calculations"]], ["4"])

    def test_deduplicates_orders_reloads_and_recovers_from_malformed_json(self):
        with tempfile.TemporaryDirectory(prefix="launcher-store-") as temp:
            base = Path(temp)
            state = base / "state"
            state.mkdir()
            store_path = state / "launcher.json"
            malformed_path = state / "malformed.json"
            store_path.write_text('{"favorites":[],"recents":[],"calculations":[]}', encoding="utf-8")
            malformed_path.write_text("{broken", encoding="utf-8")
            for component in ("launcher", "settings"):
                (base / component).symlink_to(LAUNCHER.parent / component, target_is_directory=True)

            source = '''
import QtQuick
import Quickshell
import "./launcher" as StoreModule

ShellRoot {
    id: root
    StoreModule.LauncherStore { id: store; path: STORE_PATH }
    StoreModule.LauncherStore { id: malformed; path: MALFORMED_PATH }

    function assert(ok, message) {
        if (!ok) throw new Error(message);
    }

    function fail(error) {
        console.error("LAUNCHER_STORE_FAIL: " + error);
        Qt.exit(1);
    }

    Timer {
        id: mutate
        interval: 100
        running: true
        onTriggered: {
            try {
                if (TEST_MODE === "write") {
                    store.toggleFavorite("app-a");
                    store.toggleFavorite("app-b");
                    store.toggleFavorite("app-a");
                    store.toggleFavorite("app-a");
                    store.recordLaunch("app-a");
                    store.recordLaunch("app-b");
                    store.recordLaunch("app-a");
                    store.recordCalculation("1+1", "2");
                    store.recordCalculation("2+2", "4");
                    store.recordCalculation("1+1", "2");
                    store.saveQuicklink("Site", "https://example.org");
                    store.saveQuicklink("Renamed", "https://example.org");
                    for (const id of ["dnd", "audio", "wifi", "brightness-up", "system"])
                        store.togglePinnedAction(id);
                    store.togglePinnedAction("not-an-action");
                    store.togglePinnedAction("wifi");
                    store.togglePinnedAction("wifi");
                    store.setSource("clipboard", false);
                    store.setSource("emoji", false);
                    store.setSource("emoji", true);
                    store.setExclusions(["~/Documents/Private", "relative", "~/Documents/Private"]);
                    store.setHistoryRecording("calculations", false);
                    store.recordCalculation("3+3", "6");

                    root.assert(JSON.stringify(store.favorites) === JSON.stringify(["app-b", "app-a"]),
                                "favorite toggle order or uniqueness");
                    root.assert(JSON.stringify(store.recents) === JSON.stringify(["app-a", "app-b"]),
                                "recent launches must be newest first and unique");
                    root.assert(store.calculations.length === 2
                                && store.calculations[0].expression === "1+1"
                                && store.calculations[1].expression === "2+2",
                                "calculations must be newest first and deduplicated");
                    persist.start();
                } else {
                    root.assert(JSON.stringify(store.favorites) === JSON.stringify(["app-b", "app-a"]),
                                "favorites did not persist");
                    root.assert(JSON.stringify(store.recents) === JSON.stringify(["app-a", "app-b"]),
                                "recents did not persist");
                    root.assert(store.calculations.length === 2
                                && store.calculations[0].expression === "1+1"
                                && store.calculations[0].value === "2"
                                && store.calculations[1].expression === "2+2"
                                && store.calculations[1].value === "4",
                                "calculations did not persist");
                    root.assert(store.quicklinks.length === 1 && store.quicklinks[0].name === "Renamed",
                                "quicklinks must be updated and unique");
                    root.assert(store.pinnedActions.join() === "wifi,system,brightness-up,audio",
                                "pins must persist as bounded Quick Action IDs");
                    root.assert(store.disabledSources.clipboard === true && !store.disabledSources.emoji,
                                "source toggles did not persist");
                    root.assert(store.excludedPaths.join() === "~/Documents/Private", "invalid or duplicate exclusion");
                    root.assert(!store.rememberCalculations && store.savedCalculations.length === 2,
                                "recording privacy did not persist across reload");
                    root.assert(store.frequency["app-a"] === 2 && store.frequency["app-b"] === 1,
                                "launch frequency did not survive coalesced saves");
                    root.assert(!malformed.writable, "malformed state must not be overwritten");
                    malformed.toggleFavorite("app-new");
                    root.assert(malformed.favorites.includes("app-new"), "in-memory state did not remain usable");
                    malformed.toggleFavorite("app-new");
                    root.assert(malformed.favorites.length === 0
                                && malformed.recents.length === 0
                                && malformed.calculations.length === 0,
                                "malformed JSON must load safe empty lists");
                    console.log("LAUNCHER_STORE_READ_PASS");
                    Qt.quit();
                }
            } catch (error) {
                root.fail(error);
            }
        }
    }

    Timer {
        id: persist
        interval: 200
        onTriggered: {
            try {
                console.log("LAUNCHER_STORE_WRITE_PASS");
                Qt.quit();
            } catch (error) {
                root.fail(error);
            }
        }
    }
}
'''
            source = source.replace("STORE_PATH", json.dumps(str(store_path)))
            source = source.replace("MALFORMED_PATH", json.dumps(str(malformed_path)))

            env = os.environ.copy()
            env["XDG_STATE_HOME"] = str(state)
            env["XDG_CONFIG_HOME"] = str(base / "config")
            env["XDG_CACHE_HOME"] = str(base / "cache")
            for mode in ("write", "read"):
                qml = base / f"{mode}-test.qml"
                qml.write_text(source.replace("TEST_MODE", json.dumps(mode)), encoding="utf-8")
                result = subprocess.run(["qs", "--no-color", "-p", str(qml)],
                                        capture_output=True, text=True, timeout=12, env=env)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output[-3000:])
                self.assertIn(f"LAUNCHER_STORE_{mode.upper()}_PASS", output, output[-3000:])
                self.assertNotIn("LAUNCHER_STORE_FAIL", output)
            self.assertTrue(store_path.is_file(), "store path must persist inside temporary state")
            self.assertEqual(malformed_path.read_text(encoding="utf-8"), "{broken")


if __name__ == "__main__":
    unittest.main()
