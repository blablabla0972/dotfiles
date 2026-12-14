import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "config/hypr/scripts/toggle-fullscreen-unless-overview.sh"


@unittest.skipUnless(shutil.which("jq"), "jq is unavailable")
class HyMissionFullscreenGuardTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.state = self.root / "state.json"
        self.calls = self.root / "calls.log"
        fake_hyprctl = self.bin / "hyprctl"
        fake_hyprctl.write_text("""#!/usr/bin/env bash
if [[ "$1" == "-j" && "$2" == "hymission-overview-state" ]]; then
    if [[ -n "${HYMISSION_STATE_FILE:-}" && -f "$HYMISSION_STATE_FILE" ]]; then
        cat "$HYMISSION_STATE_FILE"
    fi
    exit "${HYMISSION_STATE_EXIT:-0}"
fi
printf '%s\\n' "$*" >> "$HYMISSION_CALL_LOG"
""")
        fake_hyprctl.chmod(0o755)
        self.env = os.environ.copy()
        self.env["PATH"] = f"{self.bin}:{self.env['PATH']}"
        self.env["HYMISSION_STATE_FILE"] = str(self.state)
        self.env["HYMISSION_CALL_LOG"] = str(self.calls)

    def run_guard(self):
        return subprocess.run(
            [str(SCRIPT)], env=self.env, text=True, capture_output=True, timeout=5
        )

    def dispatches(self):
        return self.calls.read_text().splitlines() if self.calls.exists() else []

    def test_super_d_binding_uses_the_guard_script(self):
        binds = (ROOT / "config/hypr/config/binds.lua").read_text()
        self.assertIn(
            'hl.bind(mainMod .. " + D",          hl.dsp.exec_cmd("~/.config/hypr/scripts/toggle-fullscreen-unless-overview.sh"))',
            binds,
        )

    def test_overview_activates_selected_window_and_sets_maximized(self):
        expected = (
            "dispatch function() hl.plugin.hymission.fullscreen("
            '{ mode = "maximized", action = "set" }) end'
        )
        for phase in ("opening", "active", "closing_settle", "closing"):
            with self.subTest(phase=phase):
                self.calls.unlink(missing_ok=True)
                self.state.write_text(json.dumps({"active": phase == "active", "phase": phase}))
                result = self.run_guard()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.dispatches(), [expected])

    def test_preserves_fullscreen_toggle_when_overview_is_inactive(self):
        self.state.write_text(json.dumps({"active": False, "phase": "inactive"}))
        result = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.dispatches(),
            ["dispatch hl.dsp.window.fullscreen({mode=1})"],
        )

    def test_falls_back_to_original_action_if_hymission_is_unavailable(self):
        self.env["HYMISSION_STATE_EXIT"] = "1"
        result = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.dispatches(),
            ["dispatch hl.dsp.window.fullscreen({mode=1})"],
        )


if __name__ == "__main__":
    unittest.main()
