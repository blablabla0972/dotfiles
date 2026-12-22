"""Run the Dock's QML-compatible state logic without a compositor."""
from pathlib import Path
import subprocess
import unittest


STATE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dock/DockState.js"
SETUP = """
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const state = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8").replace(".pragma library", ""), state);
const {tiles, activationTarget, restingRect, overlaps, fullscreenOn, blocksDock} = state;
const app = (id, startupClass = "") => ({id, startupClass});
const win = (appId, screens = [], fullscreen = false) => ({appId, screens, fullscreen});
const plain = value => JSON.parse(JSON.stringify(value));
"""


class DockStateTest(unittest.TestCase):
    def check_state(self, script):
        result = subprocess.run(["node", "-e", SETUP + script, str(STATE)],
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_exact_ids_and_unique_explicit_aliases(self):
        self.check_state("""
const browser = app("org.example.Browser", "Browser");
const exact = win("org.example.Browser.desktop");
const alias = win("browser");
const unrelated = win("example.Browser");
const result = tiles(["org.example.Browser"], [browser], [exact, alias, unrelated]);
assert.equal(result.length, 2);
assert.equal(result[0].entry, browser);
assert.equal(result[0].pinId, browser.id);
assert.equal(result[0].windows.length, 2);
assert.equal(result[0].windows[1], alias);
assert.equal(result[1].entry, null);
assert.equal(result[1].windows[0], unrelated);
""")

    def test_ambiguous_alias_cannot_attach_to_a_pin(self):
        self.check_state("""
const one = app("example.One", "Shared");
const two = app("example.Two", "SHARED");
const result = tiles([one.id], [one, two], [win("Shared")]);
assert.equal(result[0].windows.length, 0);
assert.equal(result[1].entry, null);
assert.equal(result[1].pinId, "");
const exact = app("Shared");
assert.equal(tiles([], [one, two, exact], [win("Shared")])[0].entry, exact);
assert.equal(tiles([], [app("APP"), app("App")], [win("app")])[0].entry, null);
""")

    def test_exit_keeps_only_pins_and_missing_pins_stay_safe(self):
        self.check_state("""
const one = app("One");
const other = app("Other");
const result = tiles(["Missing", "One.desktop", "One"], [one, other], [win("Other")]);
assert.equal(result.length, 3);
assert.equal(result[0].entry, null);
assert.equal(result[0].pinId, "Missing");
assert.equal(result[1].pinId, "One.desktop");
assert.equal(result[2].entry, other);
assert.deepEqual(plain(tiles(["One"], [one, other], []).map(tile => tile.entry.id)), ["One"]);
""")

    def test_activation_prefers_local_windows_and_cycles_the_active_one(self):
        self.check_state("""
const left = {name: "left"}, right = {name: "right"};
const remote = win("One", [right]);
const first = win("One", [left]), last = win("One", [left]);
const windows = [remote, first, last];
assert.equal(activationTarget(windows, left, remote), first);
assert.equal(activationTarget(windows, left, first), last);
assert.equal(activationTarget(windows, left, last), first);
assert.equal(activationTarget([remote], left, null), remote);
assert.equal(activationTarget([], left, null), null);
""")

    def test_fullscreen_and_occlusion_follow_the_output_and_resting_bounds(self):
        self.check_state("""
const left = {name: "left", x: -920, y: 80, width: 920, height: 600};
const right = {name: "right", x: 0, y: 0, width: 1280, height: 720};
const rect = restingRect(left, 3);
const thin = restingRect({...left, width: 112}, 300);
assert.equal(rect.x + rect.width / 2, left.x + left.width / 2);
assert.equal(thin.width, 96);
assert.equal(thin.x, left.x + 8);
assert.equal(rect.y + rect.height, left.y + left.height - 8);
assert.equal(fullscreenOn([win("One", [right], true)], left, 2), false);
assert.equal(fullscreenOn([win("One", [{name: "left"}], true)], left, 2), true);
assert.equal(fullscreenOn([{...win("One", [left], true), minimized: true}], left, 2), false);
assert.equal(fullscreenOn([win("One", [], true)], left, 2), false);
assert.equal(fullscreenOn([win("One", [], true)], left, 1), true);
assert.equal(overlaps(rect, {...rect, y: rect.y - rect.height}), false);
const client = {at: [rect.x, rect.y - rect.height + 1], size: [rect.width, rect.height], mapped: true};
assert.equal(blocksDock(rect, client), true);
assert.equal(blocksDock(rect, {...client, hidden: true}), false);
assert.equal(blocksDock(rect, {...client, mapped: false}), false);
assert.equal(blocksDock(rect, {...client, at: [rect.x + rect.width, rect.y]}), false);
""")


if __name__ == "__main__":
    unittest.main()
