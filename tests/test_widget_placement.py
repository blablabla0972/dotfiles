"""Check the settings transaction and logical output-local widget geometry."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import SHELL, isolated_qs_env


class PlacementTest(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.base = Path(fixture.name)
        self.env = isolated_qs_env(self.base)

    def helper(self, op, revision="missing", **fields):
        res = subprocess.run(["python3", str(SHELL / "settings/preferences.py"), op],
                             input=json.dumps(dict(revision=revision, **fields)), env=self.env, text=True,
                             capture_output=True, timeout=5, check=True)
        return json.loads(res.stdout)

    def test_roundtrip_and_invalid_import_preserve_other_settings(self):
        old = self.helper("read")
        self.assertFalse(old["values"]["showDock"] or old["values"]["showDesktopWidgets"])
        item = dict(kind="clock", id="clock", output="DP-1", width=252, height=96, x=32, y=0)
        patch = dict(widgetPlacements=[item], showDock=True, showDesktopWidgets=True)
        new = self.helper("update", patch=patch)
        self.assertEqual(new["status"], "applied")
        saved = new["revision"]
        url = (self.base / "export.json").as_uri()
        self.assertEqual("exported", self.helper("export", saved, url=url)["status"])
        self.assertEqual(self.helper("inspect", saved, url=url)["values"], old["values"] | patch)
        for rows in [[item, item], [None], {}, [dict(item, kind="command")], [dict(item, height=-2)],
                     [dict(item, id="focus")], [dict(item, width=True)], [dict(item, output="bad\n")],
                     [dict(item, x=1.2)], [dict(item, x=2**40)], [dict(item, action="bad")]]:
            with self.subTest(rows=rows):
                self.assertEqual("invalid", self.helper("update", saved, patch={"widgetPlacements": rows})["status"])
        self.assertEqual(saved, self.helper("read")["revision"])
        self.assertEqual(self.helper("restore", saved)["values"], old["values"])

    def test_geometry_survives_scale_and_unplug_without_mutating_saved_data(self):
        script = self.base / "probe.js"
        source = (SHELL / "widgets/WidgetPlacement.js").read_text().replace(".pragma library", "")
        script.write_text(source + """
const assert = require("node:assert/strict");
const saved = {...defaults[0], output:"DP-1", x:-1920, y:2200, width:864, height:1600};
assert.equal(valid([saved]), true);
assert.equal(valid([saved, saved]), false);
assert.equal(valid([{...saved, output:"bad\\n"}]), false);
assert.equal(valid([{...saved, x:Infinity}]), false);
assert.equal(owner(saved, ["eDP-1", "DP-1"]), "DP-1");
assert.equal(owner(saved, ["eDP-1"]), "eDP-1");
assert.equal(owner(saved, []), "");
for (const scale of [1, 1.25, 1.5, 2]) {
    const width = Math.floor(720/scale), height = Math.floor(1280/scale);
    const out = fit(saved, width, height);
    assert(out.x >= 0 && out.x + out.width <= width && out.y >= 0 && out.y + out.height <= height);
    assert.deepEqual(fit(out, width, height), out);
    const small = fit({...defaults[1], width:1,height:2}, width, height);
    assert(small.width >= 200 && small.height >= 220);
}
assert.equal(saved.x, -1920);
assert.equal(saved.output, "DP-1");
""")
        result = subprocess.run(["node", str(script)], env=self.env, capture_output=True, text=True, timeout=5)
        self.assertEqual(0, result.returncode, result.stderr[-800:])
