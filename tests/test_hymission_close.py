import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


HYPR = Path(__file__).resolve().parents[1] / "config/hypr"
SCRIPT = HYPR / "scripts/close-window-at-preview.sh"


@unittest.skipUnless(shutil.which("jq"), "jq is unavailable")
class HyMissionCloseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.bin = Path(temp.name)
        self.calls = self.bin / "calls"
        ctl = self.bin / "hyprctl"
        ctl.write_text("""#!/bin/sh
if [ "$*" = "-j hymission-overview-state" ]; then
    printf '%s' "$STATE"
    exit "$STATUS"
fi
printf '%s\\n' "$*" >> "$CALLS"
""")
        ctl.chmod(0o755)
        self.state = {
            "active": True, "phase": "active", "initError": "",
            "relayout_active": False, "gesture": {"active": False},
            "strip": [{"geometry": {"x": -100, "y": 0, "width": 200, "height": 20}}],
            "windows": [
                {"address": address, "class": "same", "title": "same",
                 "contentGeometry": {"x": x, "y": 30, "width": 90, "height": 100}}
                for address, x in [("0xa", 10), ("0xb", -100)]
            ],
        }

    def check_close(self, expected=None, x=-50.25, y=50, focused="0xa", status=0):
        self.calls.unlink(missing_ok=True)
        raw = self.state if isinstance(self.state, str) else json.dumps(self.state)
        env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}",
                   STATE=raw, STATUS=str(status), CALLS=str(self.calls))
        result = subprocess.run([str(SCRIPT), str(x), str(y), focused],
                                env=env, text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls.read_text().splitlines() if self.calls.exists() else []
        self.assertEqual(calls, [] if expected is None else [
            f'dispatch hl.dsp.window.close({{window="address:{expected}"}})'
        ])

    def test_shortcut_captures_pointer_at_keypress(self):
        binds = (HYPR / "config/binds.lua").read_text()
        block = binds.split('hl.bind(mainMod .. " + Q",', 1)[1].split("hl.bind(", 1)[0]
        self.assertIn("hl.get_cursor_pos()", block)
        self.assertIn("close-window-at-preview.sh", block)

    def test_both_scopes_target_the_pointed_preview_even_without_focus(self):
        for scope in ("workspace", "all"):
            with self.subTest(scope=scope):
                self.state["window_layout_scope"] = scope
                self.state["windows"][1]["workspaceAlpha"] = 0 if scope == "all" else 1
                self.check_close("0xb")
                self.check_close("0xb", focused="none")
                self.check_close("0xa", x=10)

    def test_gaps_strip_and_ambiguous_hits_do_nothing(self):
        self.check_close(x=-10)
        self.check_close(y=10)
        self.state["windows"][1]["contentGeometry"]["y"] = 0
        self.check_close(y=10)
        self.state["windows"][0]["contentGeometry"]["x"] = -100
        self.check_close()

    def test_changing_layout_cannot_close_underlying_window(self):
        for change in ({"phase": "opening"}, {"phase": "closing_settle"}, {"phase": "closing"},
                       {"relayout_active": True}, {"gesture": {"active": True}},
                       {"initError": "error"}, {"active": False}):
            with self.subTest(change=change):
                previous = self.state
                self.state = dict(previous, **change)
                self.check_close()
                self.state = previous

    def test_invalid_targets_and_ipc_errors_do_nothing(self):
        self.check_close(status=1)
        for address in (None, "0x0", "0x00", "0xb oops", "0xb\n", "none"):
            self.state["windows"][1]["address"] = address
            self.check_close()
        for invalid in ("", "invalid", "{}", "null", "[]"):
            self.state = invalid
            self.check_close()

    def test_outside_overview_preserves_focus_at_keypress(self):
        self.state = {"active": False, "phase": "inactive", "initError": ""}
        self.check_close("0xa")
        self.check_close(focused="none")
