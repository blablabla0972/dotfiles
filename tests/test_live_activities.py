"""Behavior tests for the same JavaScript state machine loaded by Rice Shell."""
from pathlib import Path
import subprocess
import unittest


STATE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services/ActivityState.js"


class LiveActivityTests(unittest.TestCase):
    def run_state(self, assertions):
        self.assertTrue(STATE.is_file(), "ActivityState.js is required by the registry")
        harness = r"""
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const state = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8").replace(/^\.pragma library\n/, ""), state);
let registry = state.registry();
let now = 1700000000000;
const monitors = ["DP-2", "DP-1"];
function request(action, data) {
    const result = state.request(registry, action, typeof data === "string" ? data : JSON.stringify(data),
                                 now, monitors, "DP-2");
    registry = result.registry;
    return result.response;
}
function start(id, extra = {}) {
    return request("start", {id, generation: now, kind: "task", title: id, ...extra});
}
function update(id, generation, revision, extra = {}) {
    return request("update", {id, generation, revision, ...extra});
}
""" + assertions
        result = subprocess.run(["node", "-e", harness, str(STATE)], text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_external_lifecycle_and_replay(self):
        self.run_state("""
const generation = now;
assert(start("build", {progress: null}).ok);
assert.equal(start("build").error, "duplicate");
assert(update("build", generation, 2, {status: "paused"}).ok);
assert.equal(update("build", generation, 1, {progress: .2}).error, "stale-revision");
assert.equal(update("build", generation - 1, 3, {progress: .4}).error, "stale-generation");
assert(update("build", generation, 3, {status: "running", progress: .7}).ok);
assert(request("end", {id: "build", generation, revision: 4, status: "completed"}).ok);
assert.equal(update("build", generation, 5, {status: "running"}).error, "terminal");
now += 5000;
registry = state.sweep(registry, now);
assert.equal(registry.rows.length, 0);
assert.equal(start("build", {generation}).error, "stale-generation");
assert(start("build").ok);
""")

    def test_civil_time_changes_do_not_change_lease_or_replay_window(self):
        self.run_state("""
const job = {id:"job", generation:now, kind:"task", title:"build", ttlMs:5000};
function admit(job, boot, wall) {
    const result = state.request(registry, "start", JSON.stringify(job), boot, monitors, "DP-2", wall);
    registry = result.registry;
    return result.response;
}
assert.equal(admit(job, 1000, now).expiresAt, now + 5000);
const back = now - 300000;
registry = state.restoreExternal(JSON.stringify(registry), 5999, back);
assert.equal(registry.rows[0].status, "running");
registry = state.sweep(registry, 6000);
assert.equal(registry.rows[0].status, "expired");
assert.equal(state.sweep(registry, 9999).rows.length, 1);
registry = state.sweep(registry, 10000);
assert.equal(registry.rows.length, 0);
assert.equal(admit(job, 10001, now).error, "stale-generation");
assert(admit({...job, generation:back}, 10002, back).ok);
assert.equal(state.restoreExternal(JSON.stringify(registry), 10003, now + 300000).rows[0].status, "running");
assert.equal(state.sweep(registry, 15002).rows[0].status, "expired");
registry = state.restoreExternal(JSON.stringify(registry), 71001, now);
assert.equal(admit(job, 71002, now).error, "stale-generation");
assert(admit({...job, generation:back + 1}, 71003, back + 1).ok);
""")

    def test_validation_capacity_bursts_and_expiry(self):
        self.run_state("""
assert.equal(request("start", "[").error, "invalid-json");
assert.equal(request("start", " ".repeat(4097)).error, "invalid-size");
assert.equal(start("constructor").ok, true);
assert.equal(start("recording", {kind: "recording"}).ok, false);
assert.equal(start("bad", {priority: 999}).ok, false);
assert.equal(start("bad", {command: "rm"}).ok, false);
assert.equal(start("bad", {monitor: "fake"}).ok, false);
assert.equal(start("bad", {progress: 1.01}).ok, false);
assert.equal(start("bad", {title: "a".repeat(121)}).ok, false);
assert.equal(start("bad", {ttlMs: 123}).ok, false);
assert.equal(start("bad", {generation: 7}).ok, false);
assert(start("burst", {ttlMs: 5000}).ok);
const generation = now;
for (let i = 1; i <= 200; i++)
    assert(update("burst", generation, i, {progress: i / 200}).ok);
assert.equal(registry.rows.find(row => row.id === "burst").progress, 1);
for (let i = 0; i < 14; i++) assert(start("job" + i).ok);
assert.equal(start("overflow").error, "capacity");
now += 5001;
assert.equal(update("burst", generation, 201, {}).error, "terminal");
assert.equal(registry.rows.find(row => row.id === "burst").status, "expired");
""")

    def test_ownership_and_stable_priority(self):
        self.run_state("""
assert(start("older").ok);
now += 1;
assert(start("newer", {monitor: "DP-2"}).ok);
assert.equal(state.forOutput(registry.rows, "DP-2").map(row => row.id).join(), "older,newer");
assert(update("older", now - 1, 1, {progress: .6}).ok);
assert.equal(state.forOutput(registry.rows, "DP-2")[0].id, "older");
registry.rows = state.rehome(registry.rows, ["DP-3", "DP-1"], "DP-3");
assert.equal(state.forOutput(registry.rows, "DP-1").length, 2);
assert.equal(state.forOutput(registry.rows, "DP-3").length, 0);
registry.rows = state.rehome(registry.rows, [], "");
assert.equal(state.forOutput(registry.rows, "").length, 0);
registry.rows = state.rehome(registry.rows, monitors, "DP-2");
assert.equal(state.forOutput(registry.rows, "DP-1").length, 2);
""")

    def test_focus_deadline_pause_suspend_and_restore(self):
        self.run_state("""
assert.equal(state.focusStart(0, 1000, "DP-2"), null);
assert.equal(state.focusStart(181, 1000, "DP-2"), null);
const focus = state.focusStart(25, 1000, "DP-2");
assert.equal(state.focusRemaining(focus, 2000), 1499000);
const paused = state.focusCommand(focus, "pause", 2000);
assert.equal(state.focusRemaining(paused, 200000), 1499000);
const restored = state.restoreFocus(JSON.stringify(paused), 200000);
assert.equal(restored.remaining, paused.remaining);
const resumed = state.focusCommand(restored, "resume", 200000);
assert.equal(state.focusRemaining(resumed, resumed.deadline + 1), 0);
const done = state.focusCommand(resumed, "tick", resumed.deadline + 1);
assert.equal(done.status, "completed");
assert.equal(state.focusCommand(done, "tick", resumed.deadline + 2000), done);
assert.equal(state.restoreFocus('{"status":"paused","remaining":99}', 1000), null);
""")

    def test_at_least_100_complete_cleanup_cycles(self):
        self.run_state("""
for (let i = 0; i < 300; i++) {
    const generation = now;
    assert(start("job" + i).ok);
    assert(request("end", {id: "job" + i, generation, revision: 1, status: "completed"}).ok);
    now += 65000;
    registry = state.sweep(registry, now);
    assert.equal(registry.rows.length, 0);
    assert.equal(Object.keys(registry.closed).length, 0);
    assert.equal(registry.recent.length, Math.min(i + 1, 256));
}
""")

    def test_recorder_metadata_excludes_wrapper_and_preserves_output(self):
        self.run_state(r"""
const status = state.recorderStatus("ActiveState=active\nMainPID=42\nInvocationID=" + "a".repeat(32)
    + "\nExecMainStartTimestamp=@1700000000\nResult=success");
assert.equal(status.pid, 42);
assert.equal(status.startedAt, 1700000000000);
assert.equal(state.recorderArguments("/bin/bash\0screen-record.sh\0"), null);
const args = state.recorderArguments("/home/test/wf-recorder\0-o\0DP-3\0-D\0-f\0/home/test/Video 1.mkv\0");
assert.equal(args.output, "DP-3");
assert.equal(args.file, "/home/test/Video 1.mkv");
assert.equal(state.recorderStatus("ActiveState=failed\nResult=exit-code").state, "failed");
""")

    def test_monotonic_recorder_timing_and_primary_order(self):
        self.run_state("""
const stat = "101 (wf-recorder) " + ["S", ...Array(18).fill("0"), "123000"].join(" ");
assert.equal(state.processStartedBoot(stat, 100, 101), 1230000);
assert.equal(state.processStartedBoot(stat, 100, 42), -1);
assert.equal(state.processStartedBoot(stat, 0, 101), -1);
assert(start("tracked").ok);
assert.equal(start("FOCUS").error, "reserved-id");
const rows = registry.rows.concat([
    {...state.focusStart(25, 1000, "DP-2")},
    {id:"recording", kind:"recording", createdAt:now + 1, monitor:"DP-2"}
]);
assert.equal(state.forOutput(rows, "DP-2").map(row => row.id).join(), "recording,focus,tracked");
""")
