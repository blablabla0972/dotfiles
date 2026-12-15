import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import SHELL, copy_component, isolated_qs_env, requires_quickshell

PREFERENCES = SHELL / "settings/preferences.py"


class AdaptivePresentationTest(unittest.TestCase):
    def call(self, config, action, request=None):
        env = dict(os.environ, XDG_CONFIG_HOME=str(config))
        result = subprocess.run(
            ["python3", str(PREFERENCES), action],
            input="" if request is None else json.dumps(request) + "\n",
            capture_output=True, text=True, env=env, timeout=5,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_old_preferences_keep_revision_backup_import_and_export(self):
        with tempfile.TemporaryDirectory(prefix="rice-adaptive-prefs-") as directory:
            config = Path(directory)
            store = config / "rice-settings"
            store.mkdir(mode=0o700)
            old = {"version": 1, "ui": {"reduceMotion": True, "liveActivities": False}}
            source = store / "preferences.json"
            source.write_text(json.dumps(old))
            source.chmod(0o600)

            before = self.call(config, "read")
            self.assertIs(before["values"]["adaptivePresentation"], False)
            self.assertIs(before["values"]["reduceMotion"], True)
            self.assertIs(before["values"]["liveActivities"], False)
            applied = self.call(config, "update", {
                "revision": before["revision"], "patch": {"adaptivePresentation": True},
            })
            self.assertEqual(applied["status"], "applied")
            self.assertIs(applied["values"]["adaptivePresentation"], True)
            self.assertIs(applied["values"]["liveActivities"], False)
            self.assertNotEqual(applied["revision"], before["revision"])
            self.assertEqual(json.loads((store / "last-good.json").read_text()), old)
            self.assertEqual(self.call(config, "update", {
                "revision": before["revision"], "patch": {"adaptivePresentation": False},
            })["status"], "conflict")

            exported = config / "export.json"
            self.assertEqual(self.call(config, "export", {
                "revision": applied["revision"], "url": exported.as_uri(),
            })["status"], "exported")
            legacy = config / "legacy.json"
            legacy.write_text(json.dumps(old))
            preview = self.call(config, "inspect", {
                "revision": applied["revision"], "url": legacy.as_uri(),
            })
            self.assertEqual(preview["status"], "preview")
            self.assertIs(preview["values"]["adaptivePresentation"], False)
            restored = self.call(config, "restore", {"revision": applied["revision"]})
            self.assertEqual(restored["status"], "applied")
            self.assertIs(restored["values"]["adaptivePresentation"], False)
            self.assertIs(restored["values"]["reduceMotion"], True)
            self.assertIs(restored["values"]["liveActivities"], False)

    @requires_quickshell
    def test_policy_and_toggle_survive_reload_without_changing_reduce_motion(self):
        with tempfile.TemporaryDirectory(prefix="rice-adaptive-qml-") as directory:
            base = Path(directory)
            for component in (
                "services/ShellPresentation.qml",
                "settings/SettingsPreferences.qml",
                "settings/preferences.py",
                "theme/MotionPreference.qml",
            ):
                copy_component(base, component)
            config = base / "config/rice-settings"
            config.mkdir(parents=True, mode=0o700)
            initial = config / "preferences.json"
            initial.write_text(json.dumps({"version": 1, "ui": {
                "reduceMotion": True, "liveActivities": False, "showExternalActivities": False,
            }}))
            initial.chmod(0o600)
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "./services"
import "./settings"
import "./theme"

ShellRoot {
    id: root
    readonly property string mode: Quickshell.env("ADAPTIVE_TEST_MODE")
    property bool requested: false
    SettingsPreferences { id: preferences; watching: true }
    ShellPresentation { id: presentation; preferences: preferences }
    MotionPreference { id: motion }
    Component.onCompleted: {
        if (typeof presentation.shouldUseEfficiency !== "function") {
            console.error("ADAPTIVE_POLICY_MISSING"); Qt.exit(40); return;
        }
        presentation.acceptPowerProfile(1, "");
        if (presentation.powerProfileKnown
                || presentation.shouldUseEfficiency(true, presentation.verifiedPowerProfile, false, true)) {
            console.error("ADAPTIVE_MISSING_SERVICE_FAILED"); Qt.exit(47); return;
        }
        const policy = presentation.shouldUseEfficiency;
        const checks = [
            [policy(true, PowerProfile.PowerSaver, false, false), true],
            [policy(true, PowerProfile.PowerSaver, true, false), true],
            [policy(true, PowerProfile.PowerSaver, true, true), true],
            [policy(true, PowerProfile.Balanced, true, true), true],
            [policy(true, PowerProfile.Balanced, true, false), false],
            [policy(true, PowerProfile.Balanced, false, true), false],
            [policy(true, PowerProfile.Performance, true, false), false],
            [policy(true, PowerProfile.Performance, true, true), false],
            [policy(true, -1, false, true), false],
            [policy(false, PowerProfile.PowerSaver, true, true), false]
        ];
        if (checks.some(check => check[0] !== check[1])) {
            console.error("ADAPTIVE_POLICY_FAILED"); Qt.exit(41);
        }
    }
    Timer {
        interval: 15; repeat: true; running: true
        onTriggered: {
            if (preferences.status === "invalid") { Qt.exit(42); return; }
            if (preferences.status !== "ok" || preferences.busy) return;
            if (root.mode === "toggle" && !root.requested) {
                if (preferences.values.adaptivePresentation !== false || !preferences.reduceMotion
                        || presentation.liveActivities || presentation.showExternalActivities) {
                    Qt.exit(43); return;
                }
                root.requested = true;
                preferences.propose("adaptivePresentation", true);
            } else if (root.mode === "toggle" && preferences.values.adaptivePresentation) {
                if (!presentation.adaptivePresentationEnabled || !preferences.reduceMotion || !motion.reduceMotion
                        || presentation.liveActivities || presentation.showExternalActivities) {
                    Qt.exit(44); return;
                }
                console.log("ADAPTIVE_TOGGLE_PASS"); Qt.quit();
            } else if (root.mode === "reload" && !root.requested) {
                if (!preferences.values.adaptivePresentation || !presentation.adaptivePresentationEnabled
                        || !preferences.reduceMotion || !motion.reduceMotion
                        || presentation.liveActivities || presentation.showExternalActivities) {
                    Qt.exit(45); return;
                }
                root.requested = true;
                preferences.propose("adaptivePresentation", false);
            } else if (root.mode === "reload" && !preferences.values.adaptivePresentation) {
                if (!preferences.reduceMotion || !motion.reduceMotion
                        || presentation.liveActivities || presentation.showExternalActivities) {
                    Qt.exit(48); return;
                }
                console.log("ADAPTIVE_RELOAD_TOGGLE_OFF_PASS"); Qt.quit();
            }
        }
    }
    Timer { interval: 4000; running: true; onTriggered: Qt.exit(46) }
}
''')
            env = isolated_qs_env(base)
            env["ADAPTIVE_TEST_MODE"] = "toggle"
            for mode, marker in (("toggle", "ADAPTIVE_TOGGLE_PASS"),
                                 ("reload", "ADAPTIVE_RELOAD_TOGGLE_OFF_PASS")):
                env["ADAPTIVE_TEST_MODE"] = mode
                result = subprocess.run(
                    ["quickshell", "--path", str(base / "shell.qml"), "--no-color"],
                    env=env, capture_output=True, text=True, timeout=7,
                )
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output)
                self.assertIn(marker, output)
                self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")


    @requires_quickshell
    def test_hot_reload_keeps_presentation_choices_and_binds_new_preferences(self):
        with tempfile.TemporaryDirectory(prefix="rice-presentation-hot-reload-") as directory:
            base = Path(directory)
            copy_component(base, "services/ShellPresentation.qml")
            copy_component(base, "settings/SettingsPreferences.qml")
            copy_component(base, "settings/preferences.py")
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
import "settings"
ShellRoot {
    SettingsPreferences {
        id: preferences
        watching: true
    }
    PersistentProperties {
        id: fixture
        reloadableId: "fixtureStage"
        property bool reloading: false
    }
    ShellPresentation { id: presentation; preferences: preferences }
    Timer {
        interval: 25; repeat: true; running: true
        onTriggered: {
            if (preferences.busy || preferences.status !== "ok") return;
            if (!fixture.reloading) {
                if (presentation.dashboardTab !== "System") return preferences.propose("dashboardTab", "System");
                if (presentation.showTray) return preferences.propose("showTray", false);
                fixture.reloading = true;
                Quickshell.reload(false);
            } else {
                if (presentation.preferences !== preferences || presentation.dashboardTab !== "System"
                        || presentation.showTray || presentation.liveActivities
                        || presentation.showFocusActivity || presentation.showExternalActivities)
                    return Qt.exit(51);
                Qt.quit();
            }
        }
    }
}
''')
            env = dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1",
                       DBUS_SYSTEM_BUS_ADDRESS="unix:path=/no-bus")
            preferences = Path(env["XDG_CONFIG_HOME"]) / "rice-settings"
            preferences.mkdir(mode=0o700, parents=True)
            preferences_file = preferences / "preferences.json"
            preferences_file.write_text(json.dumps({"version": 1, "ui": {"liveActivities": False,
                "showFocusActivity": False, "showExternalActivities": False}}))
            preferences_file.chmod(0o600)
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=5)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotIn("JSValue can't be reassigned", output)


    @requires_quickshell
    def test_power_probe_timeout_falls_back_and_retries_on_service_return(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-recovery-") as directory:
            base = Path(directory)
            copy_component(base, "services/ShellPresentation.qml")
            source = base / "services/ShellPresentation.qml"
            source.write_text(source.read_text().replace('"3s"', '"0.2s"'))
            binary = base / "powerprofilesctl"
            binary.write_text('''#!/bin/sh
if [ ! -e "$HOME/attempt" ]; then
    touch "$HOME/attempt"
    exec sleep 30
fi
printf '%s\\n' balanced
''')
            binary.chmod(0o700)
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
ShellRoot {
    QtObject { id: preferences; property bool adaptivePresentation: true }
    ShellPresentation { id: presentation; preferences: preferences }
    Timer {
        interval: 100; running: true
        onTriggered: {
            if (presentation.powerProfileKnown || presentation.efficiencyPresentation)
                Qt.exit(52);
        }
    }
    Timer {
        interval: 1700; running: true
        onTriggered: {
            if (!presentation.powerProfileKnown || presentation.profileProbe.running)
                return Qt.exit(53);
            Qt.quit();
        }
    }
}
''')
            env = dict(isolated_qs_env(base), PATH=str(base) + os.pathsep + os.environ["PATH"],
                       DBUS_SYSTEM_BUS_ADDRESS="unix:path=/no-bus")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_settings_exposes_effective_status_and_search(self):
        settings = (SHELL / "settings/SettingsPage.qml").read_text()
        registry = (SHELL / "settings/Registry.js").read_text()
        self.assertIn('objectName: "adaptive-presentation"', settings)
        self.assertIn('propose("adaptivePresentation"', settings)
        self.assertIn("adaptive presentation", registry.lower())


class AutomaticDndTest(unittest.TestCase):
    call = AdaptivePresentationTest.call
    def test_context_preferences(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            first = self.call(base, "read")
            keys = ("autoDndWhileFocusing", "autoDndWhileFullscreen")
            self.assertEqual([first["values"][key] for key in keys], [False, False])
            applied = self.call(base, "update", {"revision": first["revision"],
                                                "patch": dict.fromkeys(keys, True)})
            self.assertEqual(applied["status"], "applied")
            self.assertEqual(self.call(base, "update", {"revision": applied["revision"],
                             "patch": {keys[0]: 1}})["status"], "invalid")
            dest = base / "export.json"
            self.assertEqual(self.call(base, "export", {"revision": applied["revision"],
                             "url": dest.as_uri()})["status"], "exported")
            self.assertTrue(all(json.loads(dest.read_text())["ui"][key] for key in keys))
            old = base / "old.json"
            old.write_text('{"version":1,"ui":{}}')
            preview = self.call(base, "inspect", {"revision": applied["revision"], "url": old.as_uri()})
            self.assertEqual([preview["values"][key] for key in keys], [False, False])

    @requires_quickshell
    def test_automatic_dnd_owner_and_reload(self):
        with tempfile.TemporaryDirectory(prefix="rice-auto-dnd-") as directory:
            base = Path(directory)
            for name in ("DesktopControls.qml", "DesktopControlTiming.js", "ActivityState.js", "ShellPresentation.qml"):
                copy_component(base, "services/" + name)
            (base / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\nShellPresentation 1.0 ShellPresentation.qml\n")
            shell = (SHELL / "shell.qml").read_text()
            wiring = shell[shell.index("    property bool dndRestored"):shell.index("    PersistentProperties {\n        id: retainedActivities")]
            wiring = wiring.replace('liveActivityRegistry.restored\n        && settingsHost.preferences.status !== "loading"', "contextReady")
            wiring = wiring.replace("presentationState.", "presentation.")
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
ShellRoot {
    id: root
    property bool contextReady: false
    PersistentProperties {
        id: stage
        reloadableId: "dndFixtureStage"
        property int step: 0
        property double manualDeadline: 0
    }
    QtObject {
        id: prefs
        property bool adaptivePresentation: false
        property var values: ({ autoDndWhileFocusing: true, autoDndWhileFullscreen: true })
    }
    ShellPresentation {
        id: presentation
        preferences: prefs
        focusRunning: false
    }
    function check(ok, message) {
        if (!ok) { console.error("DND_TEST", message); Qt.exit(71); throw Error(message); }
    }
''' + wiring + '''
    function sync() {
        contextReady = true;
        syncAutomaticDnd();
    }
    Timer {
        interval: 100; running: true
        onTriggered: {
            if (stage.step > 0) {
                presentation.focusedFullscreenMode = 2;
                presentation.focusRunning = true;
                sync();
                if (stage.step === 1) {
                    check(!DesktopControls.doNotDisturb, "reload lost overrides");
                    presentation.focusRunning = false; sync();
                    check(!DesktopControls.doNotDisturb, "fullscreen override lost");
                    presentation.focusRunning = true; sync();
                    check(DesktopControls.doNotDisturb, "new focus must rearm");
                    DesktopControls.enableTimedDnd(1);
                    stage.manualDeadline = DesktopControls.dndUntil;
                    stage.step = 2;
                    Quickshell.reload(false); return;
                }
                check(DesktopControls.dndEnabled && DesktopControls.dndUntil === stage.manualDeadline
                    && DesktopControls.dndExpiry.running, "timed manual state/deadline lost on reload");
                check(!DesktopControls.allowsNotification(true), "manual critical after reload");
                DesktopControls.dndUntil = DesktopControls.dndNow() - 1;
                DesktopControls.expireTimedDnd();
                check(!DesktopControls.dndEnabled && DesktopControls.automaticDnd === 1,
                    "timed expiry must preserve focus and fullscreen override after reload");
                presentation.focusRunning = false; sync();
                check(!DesktopControls.doNotDisturb, "fullscreen override must persist");
                presentation.focusedFullscreenMode = 0; sync();
                presentation.focusedFullscreenMode = 2; sync();
                check(DesktopControls.automaticDnd === 2, "new fullscreen must rearm");
                Qt.quit(); return;
            }
            for (const mode of [0, 1, 2, 3, 0]) {
                presentation.focusedFullscreenMode = mode;
                sync();
                check(DesktopControls.doNotDisturb === (mode === 2 || mode === 3), "fullscreen " + mode);
            }
            presentation.focusRunning = true; sync();
            check(DesktopControls.doNotDisturb && DesktopControls.allowsNotification(true), "focus/critical");
            DesktopControls.setDndEnabled(true);
            check(!DesktopControls.allowsNotification(true), "manual critical");
            DesktopControls.setDndEnabled(false);
            check(!DesktopControls.doNotDisturb, "manual override");
            presentation.focusedFullscreenMode = 3; sync();
            check(DesktopControls.doNotDisturb, "new fullscreen reason");
            DesktopControls.enableTimedDnd(1);
            DesktopControls.dndUntil = DesktopControls.dndNow() - 1;
            DesktopControls.expireTimedDnd();
            check(DesktopControls.doNotDisturb && !DesktopControls.dndEnabled, "timed expiry clears manual only");
            DesktopControls.setDndEnabled(false);
            presentation.focusRunning = false; sync();
            presentation.focusRunning = true; sync();
            check(DesktopControls.doNotDisturb, "resume rearmed focus");
            presentation.focusedFullscreenMode = 0; sync();
            check(DesktopControls.doNotDisturb, "missing backend must not disable focus");
            presentation.focusedFullscreenMode = 3; sync();
            DesktopControls.setDndEnabled(false);
            stage.step = 1;
            Quickshell.reload(false);
        }
    }
    Timer { interval: 5000; running: true; onTriggered: Qt.exit(72) }
}
''')
            env = dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1",
                       DBUS_SYSTEM_BUS_ADDRESS="unix:path=/no-bus")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=7)
            log = result.stdout + result.stderr
            self.assertNotRegex(log, r"(?m)\bDesktopControls\.qml\[\d+:\d+\]: "
                                     r"Unable to assign \[undefined\] to (?:bool|double|int)$")
            self.assertEqual(result.returncode, 0, log)
            self.assertNotRegex(log, r"ReferenceError|TypeError|Binding loop|Unable to assign")

    @requires_quickshell
    def test_native_hyprland_fullscreen_events(self):
        # Use the installed Hyprland QML plugin and isolated Unix IPC sockets.
        # No real compositor dispatch, focus change or fullscreen command.
        import socket
        import threading
        import time
        from contextlib import ExitStack

        with tempfile.TemporaryDirectory(prefix="rice-dnd-hypr-") as directory, ExitStack() as stack:
            base = Path(directory)
            env = isolated_qs_env(base)
            env["HYPRLAND_INSTANCE_SIGNATURE"] = "rice-dnd-test"
            env["DBUS_SYSTEM_BUS_ADDRESS"] = "unix:path=/no-bus"
            sockets = base / "runtime/hypr/rice-dnd-test"
            sockets.mkdir(parents=True)
            request = stack.enter_context(socket.socket(socket.AF_UNIX, socket.SOCK_STREAM))
            request.bind(str(sockets / ".socket.sock"))
            request.listen()
            request.settimeout(.1)
            events = stack.enter_context(socket.socket(socket.AF_UNIX, socket.SOCK_STREAM))
            events.bind(str(sockets / ".socket2.sock"))
            events.listen()
            events.settimeout(5)
            stop = threading.Event()
            state = {"mode": 2, "active": "0x1234"}
            queries = []

            def monitor(index, focused):
                return {"id": index, "name": f"DP-{index+1}", "focused": focused,
                        "activeWorkspace": {"id": index+1, "name": str(index+1)},
                        "specialWorkspace": {"id": 0, "name": ""}}
            def workspace(index):
                return {"id": index+1, "name": str(index+1), "monitorID": index,
                        "monitor": f"DP-{index+1}", "hasfullscreen": True}
            def client(address, index, mode):
                return {"address": address, "title": "Fixture", "class": "fixture",
                        "monitor": index, "workspace": {"id": index+1, "name": str(index+1)},
                        "fullscreen": mode, "fullscreenClient": mode, "mapped": True,
                        "hidden": False, "focusHistoryID": 0 if state["active"] == address else 1}
            def serve():
                while not stop.is_set():
                    try:
                        connection, _ = request.accept()
                    except socket.timeout:
                        continue
                    except OSError:
                        return
                    with connection:
                        cmd = connection.recv(4096).decode()
                        queries.append(cmd)
                        first = client("0x1234", 0, state["mode"])
                        second = client("0x2345", 1, 0)
                        active = state["active"]
                        replies = {"j/monitors": [monitor(0, active == "0x1234"), monitor(1, active == "0x2345")],
                                   "j/workspaces": [workspace(0), workspace(1)],
                                   "j/clients": [first, second] if active else [second],
                                   "j/activewindow": first if active == "0x1234" else second if active else {},
                                   "j/version": {"tag": "v0.55.0", "version": "0.55.0"},
                                   "j/activeworkspace": workspace(int(active == "0x2345"))}
                        connection.sendall(json.dumps(replies.get(cmd, {})).encode())
            thread = threading.Thread(target=serve, daemon=True)
            thread.start()
            stack.callback(lambda: (stop.set(), thread.join(1)))
            for name in ("DesktopControls.qml", "DesktopControlTiming.js", "ShellPresentation.qml",
                         "ActivityState.js", "LiveActivities.qml", "SystemTelemetry.qml"):
                copy_component(base, "services/" + name)
            (base / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\n"
                                                   "ShellPresentation 1.0 ShellPresentation.qml\n"
                                                   "LiveActivities 1.0 LiveActivities.qml\n"
                                                   "singleton SystemTelemetry 1.0 SystemTelemetry.qml\n")
            shell = (SHELL / "shell.qml").read_text()
            wiring = shell[shell.index("    ShellPresentation {"):shell.index("    readonly property var launcherIndex:")]
            wiring = wiring.replace("Quickshell.screens.map(screen => screen.name)", '["DP-1", "DP-2"]')
            wiring = wiring.replace("recorder: ScreenRecorder", "recorder: null")
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "services"
ShellRoot {
    id: root
    QtObject {
        id: settingsHost
        property QtObject preferences: QtObject {
            property string status: "ok"
            property bool adaptivePresentation: false
            property var values: ({ autoDndWhileFullscreen: true, autoDndWhileFocusing: true })
        }
    }
''' + wiring + '''
    IpcHandler {
        target: "context"
        function startFocus(): string { return liveActivityRegistry.startFocus(1, "DP-1"); }
        function expireFocus(): void {
            liveActivityRegistry.setFocus(Object.assign({}, liveActivityRegistry.focus,
                { deadline: liveActivityRegistry.bootMs + 1 }));
        }
        function snapshot(): string {
            return JSON.stringify({ reason: presentationState.automaticDndReasons,
                effective: DesktopControls.automaticDnd,
                dnd: DesktopControls.doNotDisturb,
                label: DesktopControls.dndReason,
                focus: liveActivityRegistry.focus?.status ?? "",
                address: Hyprland.activeToplevel?.address ?? "",
                mode: presentationState.focusedFullscreenMode });
        }
    }
}
''')
            log = stack.enter_context((base / "log").open("w+"))
            process = subprocess.Popen(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                       env=env, stdout=log, stderr=log)
            def cleanup():
                process.terminate()
                process.wait(timeout=5)
            stack.callback(cleanup)
            event, _ = events.accept()
            stack.enter_context(event)
            def call(method):
                return subprocess.run(["quickshell", "ipc", "--pid", str(process.pid),
                                       "call", "context", method], env=env, capture_output=True,
                                      text=True, timeout=2, check=True).stdout
            def active_window():
                result = subprocess.run(["hyprctl", "-j", "activewindow"], env=env,
                                        capture_output=True, text=True, timeout=2, check=True)
                window = json.loads(result.stdout)
                return window.get("address"), window.get("fullscreen")
            def expect(reason, address, mode, focus=None):
                deadline = time.monotonic() + 4
                result = None
                while time.monotonic() < deadline:
                    probe = subprocess.run(["quickshell", "ipc", "--pid", str(process.pid),
                                            "call", "context", "snapshot"], env=env,
                                           capture_output=True, text=True, timeout=2)
                    if probe.returncode == 0:
                        try:
                            result = json.loads(probe.stdout)
                        except ValueError:
                            pass
                        if result and all(result.get(key) == value for key, value in
                                          {"reason": reason, "effective": reason, "dnd": bool(reason),
                                           "address": address, "mode": mode}.items()) \
                                and (focus is None or result.get("focus") == focus):
                            return result
                    time.sleep(.04)
                log.seek(0)
                self.fail(f"snapshot {result!r}, expected {reason, address, mode}; queries={queries}; {log.read()[-3000:]}")
            # A focused fullscreen client may already exist when Quickshell starts.
            # No activewindowv2 event has populated the plugin's active toplevel.
            call("startFocus")
            self.assertEqual(expect(3, "", 2, "running")["label"], "Focus · Fullscreen")
            before = active_window()
            call("expireFocus")
            self.assertEqual(expect(2, "", 2, "completed")["label"], "Fullscreen")
            self.assertEqual(before, active_window())
            self.assertEqual(before, ("0x1234", 2))
            state["mode"] = 1
            event.sendall(b"fullscreen>>0\n")
            event.sendall(b"activewindowv2>>1234\n")
            expect(0, "1234", 1)
            for mode in (2, 3, 1, 0, 2):
                before = queries.count("j/activewindow")
                state["mode"] = mode
                event.sendall(f"fullscreen>>{int(mode != 0)}\n".encode())
                expect(2 if mode in (2, 3) else 0, "1234", mode)
                self.assertGreater(queries.count("j/activewindow"), before)
            state["active"] = "0x2345"
            event.sendall(b"focusedmon>>DP-2,2\nactivewindowv2>>2345\n")
            expect(0, "2345", 0)
            state["active"] = "0x1234"
            event.sendall(b"focusedmon>>DP-1,1\nactivewindowv2>>1234\n")
            expect(2, "1234", 2)
            # A delayed event can leave the plugin pointing at a different client.
            # Focus expires on the real scheduler while actual focus stays fullscreen.
            call("startFocus")
            before = expect(3, "1234", 2, "running")
            actual_before = active_window()
            event.sendall(b"activewindowv2>>2345\n")
            expect(3, "2345", 2, "running")
            call("expireFocus")
            after = expect(2, "2345", 2, "completed")
            self.assertEqual((before["label"], after["label"]), ("Focus · Fullscreen", "Fullscreen"))
            self.assertEqual(actual_before, ("0x1234", 2))
            self.assertEqual(active_window(), actual_before)
            state["active"] = ""
            event.sendall(b"activewindowv2>>\n")
            expect(0, "2345", 0)
            self.assertEqual(active_window(), (None, None))

    @requires_quickshell
    def test_focus_lifecycle_with_production_shell_wiring(self):
        with tempfile.TemporaryDirectory(prefix="rice-context-focus-") as directory:
            base = Path(directory)
            for name in ("DesktopControls.qml", "DesktopControlTiming.js", "ShellPresentation.qml",
                         "ActivityState.js", "LiveActivities.qml", "SystemTelemetry.qml"):
                copy_component(base, "services/" + name)
            for name in ("SettingsPreferences.qml", "preferences.py"):
                copy_component(base, "settings/" + name)
            (base / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\n"
                                                   "ShellPresentation 1.0 ShellPresentation.qml\n"
                                                   "LiveActivities 1.0 LiveActivities.qml\n"
                                                   "singleton SystemTelemetry 1.0 SystemTelemetry.qml\n")
            config = base / "config/rice-settings"
            config.mkdir(parents=True, mode=0o700)
            initial = config / "preferences.json"
            initial.write_text(json.dumps({"version": 1, "ui": {"autoDndWhileFocusing": True}}))
            initial.chmod(0o600)
            shell = (SHELL / "shell.qml").read_text()
            wiring = shell[shell.index("    ShellPresentation {"):shell.index("    readonly property var launcherIndex:")]
            wiring = wiring.replace("Quickshell.screens.map(screen => screen.name)", '["DP-1", "DP-2"]')
            wiring = wiring.replace('Hyprland.focusedMonitor?.name ?? ""', '"DP-1"')
            wiring = wiring.replace("recorder: ScreenRecorder", "recorder: null")
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
import "settings"
ShellRoot {
    id: root
    QtObject {
        id: settingsHost
        property SettingsPreferences preferences: SettingsPreferences { watching: true }
    }
    PersistentProperties {
        id: stage
        reloadableId: "focusContextTest"
        property int step: 0
    }
''' + wiring + '''
    function check(ok, message) {
        if (!ok) { console.error("FOCUS_CONTEXT_FAIL", message); Qt.exit(71); throw Error(message); }
    }
    function control(action) {
        liveActivityRegistry.control("focus:focus:" + liveActivityRegistry.focus.generation, action);
    }
    Timer {
        interval: 50; repeat: true; running: true
        onTriggered: {
            if (settingsHost.preferences.status !== "ok" || !liveActivityRegistry.restored) return;
            if (stage.step === 0) {
                check(!DesktopControls.doNotDisturb, "no active focus");
                check(liveActivityRegistry.startFocus(1, "DP-1") === "", "start");
                check(DesktopControls.doNotDisturb, "running");
                control("pause");
                check(!DesktopControls.doNotDisturb, "paused");
                control("resume");
                check(DesktopControls.doNotDisturb, "resumed");
                DesktopControls.setDndEnabled(false);
                check(!DesktopControls.doNotDisturb, "override");
                stage.step = 1;
                Quickshell.reload(false);
            } else if (stage.step === 1) {
                check(liveActivityRegistry.focus?.status === "running", "restored running timer");
                check(!DesktopControls.doNotDisturb, "restored override");
                liveActivityRegistry.outputs = ["DP-2"];
                stage.step = 2;
            } else if (stage.step === 2) {
                check(liveActivityRegistry.focus.monitor === "DP-2", "monitor move");
                check(!DesktopControls.doNotDisturb, "override must survive monitor move");
                control("end");
                check(!DesktopControls.doNotDisturb, "ended");
                check(liveActivityRegistry.startFocus(1, "DP-2") === "", "new timer");
                check(DesktopControls.doNotDisturb, "new focus rearmed");
                liveActivityRegistry.setFocus(Object.assign({}, liveActivityRegistry.focus,
                    { deadline: liveActivityRegistry.bootMs + 1 }));
                stage.step = 3;
            } else if (liveActivityRegistry.focus?.status === "completed") {
                check(!DesktopControls.doNotDisturb, "expiry released reason");
                Qt.quit();
            }
        }
    }
    Timer { interval: 6000; running: true; onTriggered: Qt.exit(72) }
}
''')
            env = dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1",
                       DBUS_SYSTEM_BUS_ADDRESS="unix:path=/no-bus")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=8)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotRegex(result.stdout + result.stderr, r"ReferenceError|TypeError|Binding loop|Unable to assign")


if __name__ == "__main__":
    unittest.main()
