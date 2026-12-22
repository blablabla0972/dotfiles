"""Stopwatch transitions and the shared scheduler, with no desktop connection."""
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from qml_fixture import copy_component, isolated_qs_env, requires_quickshell
from run_tests import compatible_quickshell
import test_live_activities


class StopwatchTests(unittest.TestCase):
    run_state = test_live_activities.LiveActivityTests.run_state

    def test_elapsed_excludes_pauses_and_survives_reload(self):
        self.run_state("""
const watch = state.stopwatchStart(1000, "DP-2");
assert.equal(state.stopwatchElapsed(watch, 2501), 1501);
assert.equal(state.stopwatchCommand(watch, "resume", 3000), watch);
assert.equal(state.stopwatchCommand(watch, "pause", 999), watch);
const paused = state.stopwatchCommand(watch, "pause", 2501);
const restored = state.restoreStopwatch(JSON.stringify(paused), 90000000);
assert.equal(state.stopwatchElapsed(restored, 90000000), 1501);
const resumed = state.stopwatchCommand(restored, "resume", 90000000);
const running = state.restoreStopwatch(JSON.stringify(resumed), 90000499);
assert.equal(state.stopwatchElapsed(running, 90000499), 2000);
assert.equal(state.identity(watch), state.identity(running));
assert.equal(state.stopwatchCommand(paused, "end", 3000), null);
assert.equal(state.stopwatchCommand(running, "end", 90000499), null);
""")

    def test_labelled_splits_exclude_pause_and_validate_on_restore(self):
        self.run_state("""
let row = state.stopwatchStart(0, "A");
row = state.markSplit(row, 60000, "Bài A");
row = state.stopwatchCommand(row, "pause", 60000);
assert.equal(state.markSplit(row, 65000, "ignored"), row);
row = state.stopwatchCommand(row, "resume", 90000);
row = state.markSplit(row, 130000, "Bài B");
assert.equal(row.splits.map(s => s.interval).join(), "60000,40000");
assert.equal(state.stopwatchElapsed(row, 130000), 100000);
assert.equal(state.restoreStopwatch(JSON.stringify(row), 130000).splits[1].label, "Bài B");
row.splits[1].total++;
assert.equal(state.restoreStopwatch(JSON.stringify(row), 130000), null);
""")

    def test_restore_bounds_and_priority(self):
        self.run_state("""
assert.equal(state.stopwatchStart(-1, "DP-1"), null);
const watch = state.stopwatchStart(2000, "DP-2");
for (const text of ["", "{", " ".repeat(1025), "null", "[]"])
    assert.equal(state.restoreStopwatch(text, 3000), null);
for (const patch of [{status:"fake"}, {monitor:"x".repeat(65)}, {elapsed:-1}, {elapsed:1},
        {updatedAt:3001}, {generation:0}, {revision:0.5}, {capabilities:["stop"]}])
    assert.equal(state.restoreStopwatch(JSON.stringify({...watch, ...patch}), 3000), null);
assert.equal(start("STOPWATCH").error, "reserved-id");
assert.equal(start("spoof", {kind:"stopwatch"}).error, "invalid-kind");
assert(start("photos", {kind:"upload", progress:0.25}).ok);
const rows = registry.rows.concat(watch, state.focusStart(5, 3000, "DP-2"),
    {kind:"recording", monitor:"DP-2", createdAt:4000});
assert.equal(state.forOutput(rows, "DP-2").map(row => row.kind).join(), "recording,focus,stopwatch,upload");
""")

    @requires_quickshell
    def test_service_reload_controls_and_scheduler(self):
        binary = compatible_quickshell()
        with TemporaryDirectory(prefix="rice-stopwatch-") as directory:
            base = Path(directory)
            for name in ("ActivityState.js", "LiveActivities.qml"):
                copy_component(base, "services/" + name)
            for name, sample in (("start", "10.00"), ("pause", "12.99"), ("resume", "501.00")):
                (base / name).write_text(sample + " 0.00\n")
            script = base / "shell.qml"
            script.write_text("""
import QtQuick
import Quickshell
import "services"
import "services/ActivityState.js" as State

ShellRoot {
    reloadableId: "stopwatchTest"
    PersistentProperties {
        id: saved
        reloadableId: "saved"
        property string focusJson: ""
        property string externalJson: ""
        property string stopwatchJson: ""
        property int phase: 0
    }
    LiveActivities {
        id: service
        storage: saved
        outputs: ["DP-2", "DP-1"]
        focusedOutput: "DP-2"
        Component.onCompleted: bootClock.path = Quickshell.shellDir + "/resume"
    }
    function check(ok, label) {
        if (!ok) throw new Error(label);
    }
    function run() {
        try {
            if (saved.phase === 0) {
                service.bootClock.path = Quickshell.shellDir + "/start";
                check(!service.scheduler.running && !service.startStopwatch(""), "idle start");
                check(service.scheduler.running && service.startStopwatch("DP-1"), "duplicate");
                const key = State.identity(service.stopwatch);
                const initial = saved.stopwatchJson;
                service.bootClock.path = Quickshell.shellDir + "/pause";
                service.scheduler.triggered();
                check(service.stopwatchActivity.elapsedMs === 2990 && saved.stopwatchJson === initial, "tick");
                service.control(key, "pause");
                check(!service.scheduler.running && service.stopwatchActivity.time === "00:00:02", "pause");
                saved.phase = 1;
                Quickshell.reload(false);
                return;
            }
            const row = JSON.parse(service.list()).activities[0];
            check(row.monitor === "DP-2" && row.elapsedMs === 2990 && !service.scheduler.running, "reload");
            const key = State.identity(row);
            service.outputs = ["DP-1"];
            service.syncOutputs();
            check(service.stopwatch.monitor === "DP-1", "output fallback");
            service.control(key, "resume");
            check(service.scheduler.running && service.stopwatchActivity.elapsedMs === 2990, "resume");
            service.bootClock.path = Quickshell.shellDir + "/missing";
            service.control(key, "end");
            check(!service.scheduler.running && !saved.stopwatchJson && !service.stopwatch, "end");
            check(service.startStopwatch("") && !service.scheduler.running, "unavailable clock");
            service.bootClock.path = Quickshell.shellDir + "/resume";
            service.startStopwatch("");
            const first = State.identity(service.stopwatch);
            service.control(first, "end");
            service.startStopwatch("");
            service.control(first, "pause");
            check(service.stopwatchTicking && first !== State.identity(service.stopwatch), "stale control");
            console.log("STOPWATCH_OK");
        } catch (error) {
            console.error(error);
        }
        Qt.quit();
    }
    Component.onCompleted: Qt.callLater(run)
}
""")
            result = subprocess.run([binary, "-p", str(script), "--no-color"],
                                    env=dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1"),
                                    timeout=10, capture_output=True, text=True)
            log = (result.stdout + result.stderr)[-3000:]
            self.assertEqual(result.returncode, 0, log)
            self.assertIn("STOPWATCH_OK", log)

    @requires_quickshell
    def test_native_stopwatch_persistence_opt_in_and_focus_history(self):
        from test_island_monitor_dispatch import extract_qml_block
        from qml_fixture import SHELL

        binary = compatible_quickshell()
        with TemporaryDirectory(prefix="rice-stopwatch-native-") as directory:
            base = Path(directory)
            for name in ("ActivityState.js", "LiveActivities.qml"):
                copy_component(base, "services/" + name)
            source = (SHELL / "shell.qml").read_text()
            retained = extract_qml_block(source, "PersistentProperties {\n        id: retainedActivities")
            (base / "focus-start").write_text("1000.00 0.00\n")
            (base / "focus-end").write_text("1420.00 0.00\n")
            (base / "focus-cleanup").write_text("1430.00 0.00\n")
            (base / "focus-cancel-cleanup").write_text("1440.00 0.00\n")
            script = base / "shell.qml"
            script.write_text('''pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "services"
import "services/ActivityState.js" as State

ShellRoot {
    id: root
    reloadableId: "stopwatchNativeTest"
    readonly property string mode: Quickshell.env("RICE_STOPWATCH_TEST_MODE")
    @RETAINED@
    PersistentProperties {
        id: phase
        reloadableId: "stopwatchFixturePhase"
        property bool reloaded: false
    }
    LiveActivities {
        id: service
        storage: retainedActivities
        outputs: ["DP-1"]
        focusedOutput: "DP-1"
    }

    function pass() { console.log("STOPWATCH_NATIVE_OK " + mode); Qt.quit(); }
    function check(condition, name) { if (!condition) throw new Error(name); }
    function run() {
        if (!service.restored) return;
        switch (mode) {
        case "default-start":
            check(!service.persistWatch && !service.stopwatch, "default options");
            check(!service.startStopwatch("DP-1"), "start without saving");
            break;
        case "save":
            check(service.persistWatch, "persistence option");
            if (!service.stopwatch) {
                check(!service.startStopwatch("DP-1"), "start with saving");
                return;
            }
            if (service.readBootTime() - service.stopwatch.createdAt < 20) return;
            check(service.split("Vòng Một"), "labelled split");
            service.control(State.identity(service.stopwatch), "pause");
            check(service.stopwatch?.status === "paused" && !service.storageError, "saved pause");
            break;
        case "read-clear":
            check(service.persistWatch, "restart option");
            check(service.stopwatch?.status === "paused" && service.stopwatch.monitor === "DP-1", "paused state restored");
            check(service.stopwatch.splits?.[0]?.label === "Vòng Một", "split restored");
            check(service.stopwatchActivity.elapsedMs > 0 && !service.scheduler.running, "paused stopwatch quiet");
            service.control(State.identity(service.stopwatch), "end");
            check(!service.stopwatch && service.lastWatch.includes("Vòng Một") && !service.storageError, "end erases saved watch");
            break;
        case "focus":
            if (phase.reloaded) {
                check(!service.focus && !retainedActivities.focusJson && service.completedMinutes === 7,
                    "successful completion retained after cleanup and reload");
                break;
            }
            service.bootClock.path = Quickshell.shellDir + "/focus-start";
            check(!service.startFocus(7, "DP-1"), "start seven-minute focus");
            service.bootClock.path = Quickshell.shellDir + "/focus-end";
            service.scheduler.triggered();
            check(service.focus?.status === "completed" && service.completedMinutes === 7, "completion records actual duration");
            service.bootClock.path = Quickshell.shellDir + "/focus-cleanup";
            service.scheduler.triggered();
            check(!service.focus && !retainedActivities.focusJson && service.completedMinutes === 7,
                "cleanup preserves completed duration");
            check(!service.startFocus(1, "DP-1"), "start a second focus");
            service.control(State.identity(service.focus), "end");
            check(service.focus?.status === "cancelled" && service.completedMinutes === 7,
                "cancelling a shorter timer preserves the completed duration");
            service.bootClock.path = Quickshell.shellDir + "/focus-cancel-cleanup";
            service.scheduler.triggered();
            check(!service.focus && service.completedMinutes === 7, "cancelled timer disappears");
            phase.reloaded = true;
            Quickshell.reload(false);
            return;
        case "default-restart":
        case "disabled-with-saved-file":
        case "stale-boot":
        case "restart-after-clear":
            check(!service.stopwatch && !retainedActivities.stopwatchJson, "restart must not restore a stopwatch");
            break;
        default:
            throw new Error("unexpected test mode " + mode);
        }
        pass();
    }
    Timer {
        interval: 30; running: true; repeat: true
        onTriggered: {
            try { root.run(); }
            catch (error) { console.error("STOPWATCH_NATIVE_FAIL " + error); Qt.exit(1); }
        }
    }
    Timer { interval: 4500; running: true; onTriggered: Qt.exit(2) }
}
'''.replace('@RETAINED@', retained))
            env = dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1")
            env.pop("RICE_PERSIST_STOPWATCH", None)

            def run(mode, *, persist=False):
                process_env = dict(env, RICE_STOPWATCH_TEST_MODE=mode)
                if persist:
                    process_env["RICE_PERSIST_STOPWATCH"] = "1"
                result = subprocess.run([binary, "-p", str(script), "--no-color"], env=process_env,
                                        timeout=7, capture_output=True, text=True)
                output = (result.stdout + result.stderr)[-3000:]
                self.assertEqual(result.returncode, 0, output)
                self.assertIn(f"STOPWATCH_NATIVE_OK {mode}", output)

            watch_file = Path(env["XDG_RUNTIME_DIR"]) / "rice-stopwatch.json"
            run("default-start")
            self.assertFalse(watch_file.exists())
            run("default-restart")
            run("save", persist=True)
            saved = watch_file.read_text()
            row = json.loads(json.loads(saved)["row"])
            self.assertEqual(row["status"], "paused")
            self.assertEqual(row["splits"][0]["label"], "Vòng Một")
            run("disabled-with-saved-file")
            self.assertEqual(watch_file.read_text(), saved)
            watch_file.write_text(json.dumps(dict(json.loads(saved), boot="previous boot")))
            run("stale-boot", persist=True)
            watch_file.write_text(saved)
            run("read-clear", persist=True)
            self.assertEqual(watch_file.read_text(), "")
            run("restart-after-clear", persist=True)
            run("focus")
