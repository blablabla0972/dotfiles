// Run with node tests/desktop_control_timing_check.cjs.
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { runInNewContext } = require("node:vm");

const timing = {};
runInNewContext(readFileSync(require.resolve("../services/DesktopControlTiming.js"), "utf8"), timing);
const date = (hour, minute = 0) => new Date(2026, 11, 6, hour, minute);
assert.equal(timing.scheduled(date(22), 1320, 420), true);
assert.equal(timing.scheduled(date(6, 59), 1320, 420), true);
assert.equal(timing.scheduled(date(7), 1320, 420), false);
assert.equal(timing.scheduled(date(11), 540, 1080), true);
assert.equal(timing.scheduled(date(11), 540, 540), false);
assert.equal(timing.nextBoundary(date(23), 1320, 420), new Date(2026, 11, 7, 7).getTime());
assert.equal(timing.nextBoundary(date(7), 1320, 420), date(22).getTime());
assert.equal(timing.parseTime("07:01"), 421);
assert.equal(timing.parseTime("24:00"), -1);

assert.equal(timing.awakeDeadline(1000, 15), 901000);
assert.equal(timing.awakeDeadline(1000, 0), 0);
assert.equal(timing.awakeDeadline(1000, 45), -1);
assert.equal(timing.restoreAwakeDeadline("boot-a", "boot-a", 901000, 900999), 901000);
assert.equal(timing.restoreAwakeDeadline("boot-a", "boot-a", 901000, 901000), -1);
assert.equal(timing.restoreAwakeDeadline("boot-a", "boot-b", 901000, 1000), -1);
assert.equal(timing.restoreAwakeDeadline("", "", 0, 1000), -1);
assert.equal(timing.awakeRemaining(901000, 900999), 1);
assert.equal(timing.awakeRemaining(901000, 910000), 0);
assert.equal(timing.awakeRemaining(0, 910000), -1);
