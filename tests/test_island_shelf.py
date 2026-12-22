"""The Island keeps the familiar controls at a fixed width and bounds the shelf to its output."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest

STATE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/island/IslandState.js"

@unittest.skipUnless(shutil.which("node"), "Node is required for JS")
class IslandShelfTest(unittest.TestCase):
    def probe(self, expression):
        program = 'const fs=require("node:fs"), vm=require("node:vm"), i=vm.createContext({});\n' \
            'vm.runInContext(fs.readFileSync(process.argv[1],"utf8"),i);\n' \
            'console.log(JSON.stringify(' + expression + '));'
        result = subprocess.run(["node", "-e", program, str(STATE)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr[:540])
        return json.loads(result.stdout)

    def test_shelf_output_budget_and_reader_width(self):
        for width, height, main, side, tray, look in self.probe(
            '[[1920,1080],[960,540],[720,520],[600,900],[360,640],[320,240],[248,400]].map(([w,h])=>{'
            'const d=i.shelfGeometry(w,h); return [w,h,d.main,d.side,d.tray,d.look]})'
        ):
            with self.subTest(width=width):
                self.assertEqual(main, min(420, width-16))
                self.assertIsNone(side)
                self.assertLessEqual(main, width-16)
                self.assertLessEqual(tray, width-16)
                self.assertLessEqual(look, height-70)
                self.assertGreaterEqual(look, 140)

    def test_media_uses_a_stable_round_cover_and_compact_browser_identity(self):
        result = self.probe('["firefox","org.mozilla.firefox","chrome","chromium-browser","brave-browser",'
                            '"com.spotify.Client","vlc","mpv","some-chrome-rip",""].map(i.isBrowserPlayer)')
        self.assertEqual(result, [True]*5+[False]*5)

    def test_wheel_steps_distinguish_a_notch_from_continuous_scrolling(self):
        # Qt on Wayland can send *both* fields for one wheel detent.
        self.assertEqual(self.probe('[[120,15,true],[-120,-15,true],[30,4,true],'
                                   '[120,8,false],[0,16,false],[120,0,false]].map('
                                   '([a,p,d])=>i.wheelSteps(a,p,d,160))'),
                         [1,-1,0.25,0.05,0.1,1])

    def test_week_crosses_month_and_year_without_skipping_a_day(self):
        result = self.probe('i.weekOf(new Date(2027,0,1)).map(d=>[d.getDate(),d.getDay()])')
        self.assertEqual(result, [[28,1],[29,2],[30,3],[31,4],[1,5],[2,6],[3,0]])

    def test_classic_and_new_geometry_keep_bar_clear(self):
        self.assertEqual(self.probe('[false,true].map(v=>[i.targetDimensions(i.State.IDLE,null,v).width,'
                                   'i.targetDimensions(i.State.MEDIA,null,v).width])'), [[138,232],[108,148]])
