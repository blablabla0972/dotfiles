import json
from pathlib import Path
import shutil
import subprocess
import unittest

STATE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/island/IslandState.js"

@unittest.skipUnless(shutil.which("node"), "Node.js required")
class IslandStateTests(unittest.TestCase):
    def test_dashboard_ipc_values_normalize_to_supported_options(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
console.log(JSON.stringify({
  tabs: ["Home", "System", "Notifications", "Config", "bogus", null]
    .map(value => c.normalizeDashboardTab(value)),
  drawers: ["wifi", "Bluetooth", "hotspot", " Audio ", "bogus", null]
    .map(value => c.normalizeSideDrawer(value))
}));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)
        self.assertEqual(data["tabs"], ["Home", "System", "Notifications", "Config", "Home", "Home"])
        self.assertEqual(data["drawers"], ["wifi", "bluetooth", "hotspot", "audio", "", ""])

    def test_osd_values_keep_volume_amplification_separate_from_fill(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
console.log(JSON.stringify({
  volume: [0, 0.45, 1, 1.25, 1.5, -0.1, 2].map(v => c.normalizeOsdProgress(v, "volume")),
  brightness: [0, 0.45, 1, 1.25, -0.1].map(v => c.normalizeOsdProgress(v, "brightness")),
  microphone: [0, 0.8, 1.5].map(v => c.normalizeOsdProgress(v, "microphone")),
  nonFinite: c.normalizeOsdProgress(NaN, "volume") === 0
    && c.normalizeOsdProgress(Infinity, "brightness") === 0,
  fill: [0, 0.45, 1, 1.25, 1.5].map(v => c.osdFill(v))
}));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)
        self.assertEqual(data["volume"], [0, 0.45, 1, 1.25, 1.5, 0, 1.5])
        self.assertEqual(data["brightness"], [0, 0.45, 1, 1, 0])
        self.assertEqual(data["microphone"], [0, 0.8, 1])
        self.assertTrue(data["nonFinite"])
        self.assertEqual(data["fill"], [0, 0.45, 1, 1, 1])

    def test_idle_handle_is_suppressed_by_activity_modal_and_holds(self):
        script = """
const fs = require("node:fs"), vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
const rest = [true, c.State.IDLE, false, false, false, false];
const result = [c.showIdleHandle(...rest)];
for (let i=0; i<rest.length; ++i) {
    const variant=rest.slice();
    variant[i]=i===1 ? c.State.NOTIFICATION : !variant[i];
    result.push(c.showIdleHandle(...variant));
}
for (const mode of [c.State.OSD, c.State.MEDIA, c.State.DASHBOARD, c.State.ACTIVITY])
    result.push(c.showIdleHandle(true,mode,false,false,false,false));
console.log(JSON.stringify(result));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout), [True] + [False] * 10)

    def test_state_priority_and_rest_geometry(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
const s = c.State;
console.log(JSON.stringify({
  dashboard: c.resolveState(null, true, true, true, true),
  dashboardDims: c.targetDimensions(s.DASHBOARD),
  idle: c.resolveState(null, false, false, false),
  media: c.resolveState(null, true, false, false),
  preview: c.resolveState(null, true, true, false),
  alert: c.resolveState({type:s.NOTIFICATION}, true, true, false),
  pin: c.resolveState({type:s.OSD}, true, true, true),
  rest: c.targetDimensions(s.IDLE),
  compact: c.targetDimensions(s.MEDIA),
  expanded: c.targetDimensions(s.EXPANDED)
}));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)
        self.assertEqual(data["dashboard"], "dashboard")
        self.assertEqual(data["dashboardDims"], {"width": 1040, "height": 552, "radius": 24})
        self.assertEqual(data["idle"], "idle")
        self.assertEqual(data["media"], "media")
        self.assertEqual(data["preview"], "expanded")
        self.assertEqual(data["alert"], "notification")
        self.assertEqual(data["pin"], "expanded")
        self.assertGreater(data["rest"]["width"], 0)
        self.assertEqual(data["rest"]["height"], data["compact"]["height"])
        self.assertGreater(data["expanded"]["height"], data["compact"]["height"])

    def test_dashboard_geometry_fits_logical_viewports_and_scales(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
const sizes = [[1920,1080],[1280,720],[1080,720],[960,540],[768,480],[640,360]];
const viewports = sizes.map(([w,h]) => c.dashboardGeometry(w,h,7));
const scales = [1,1.25,1.5,2].map(scale => c.dashboardGeometry(1920/scale,1080/scale,7));
console.log(JSON.stringify({viewports, scales}));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)
        expected = [(1920,1080,1040,552,True),(1280,720,1040,552,False),
                    (1080,720,1040,552,False),(960,540,922,524,False),
                    (768,480,730,464,False),(640,360,602,344,False)]
        for (screen_width, screen_height, width, height, side_by_side), geometry in zip(expected, data["viewports"]):
            self.assertEqual((geometry["width"], geometry["height"], geometry["sideBySide"]),
                             (width, height, side_by_side))
            self.assertLessEqual(geometry["width"] + 14, screen_width - 24)
            self.assertLessEqual(geometry["height"], screen_height - 16)
            self.assertEqual(geometry["drawerWidth"], min(360, width))
        self.assertEqual([item["sideBySide"] for item in data["scales"]], [True, True, False, False])

    def test_expanded_media_capsule_uses_horizontal_target_geometry(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
console.log(JSON.stringify(c.targetDimensions(c.State.EXPANDED)));
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"width": 420, "height": 160, "radius": 26})

    def test_top_gap_refactor_matches_original_clamp(self):
        script = """
const values = [32, 48, 88, 120, 160, 520, 700, -10];
const idle = 32, tracking = 160, top = 6, screen = 1080, dashboard = 520;
const extra = Math.max(0, Math.min(12, screen - Math.max(tracking, dashboard) - top - 8));
const oldGap = height => top + Math.max(0, Math.min(12,
  screen - Math.max(tracking, dashboard) - top - 8))
  * Math.max(0, Math.min(1, (height - idle) / Math.max(1, tracking - idle)));
const newGap = height => top + extra
  * Math.max(0, Math.min(1, (height - idle) / Math.max(1, tracking - idle)));
console.log(JSON.stringify(values.map(value => [oldGap(value), newGap(value)])));
"""
        result = subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True)
        self.assertTrue(all(old == new for old, new in json.loads(result.stdout)))


    def test_activity_priority_and_expanded_geometry(self):
        script = """
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const c = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), c);
assert.equal(c.resolveState({type:"volume"}, true, true, false, true, true, true), "dashboard");
assert.equal(c.resolveState({type:"volume"}, true, true, false, false, true, true), "activity-expanded");
assert.equal(c.resolveState({type:"volume"}, true, true, true, false, true, false), "expanded");
assert.equal(c.resolveState({type:"volume"}, true, true, false, false, true, false), "volume");
assert.equal(c.resolveState(null, true, false, false, false, true, false), "activity");
assert.equal(c.resolveState(null, true, true, false, false, true, false), "activity-expanded");
assert.equal(c.resolveState(null, true, true, false, false, false, false), "expanded");
assert.equal(c.targetDimensions("activity").height, 32);
assert(c.targetDimensions("activity-expanded").height > 160);
"""
        result = subprocess.run(["node", "-e", script, str(STATE)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
