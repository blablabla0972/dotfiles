"""Stopwatch transitions and the shared scheduler, with no desktop connection."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from qml_fixture import copy_component, isolated_qs_env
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
