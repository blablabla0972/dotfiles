import fcntl
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
BINDINGS = ROOT / "config/hypr/config/binds.lua"
SCRIPT = ROOT / "config/hypr/scripts/screenshot-region.sh"


class ScreenshotWorkflowTests(unittest.TestCase):
    def test_print_uses_freezing_region_workflow(self):
        source = BINDINGS.read_text()
        print_line = next(line for line in source.splitlines() if 'hl.bind("Print"' in line)
        self.assertIn("~/.config/hypr/scripts/screenshot-region.sh", print_line)
        self.assertNotIn("grim", print_line)

    def test_fullscreen_binding_stays_separate(self):
        source = BINDINGS.read_text()
        fullscreen_line = next(line for line in source.splitlines() if 'mainMod .. " + Print"' in line)
        self.assertIn("screenshot-region.sh full", fullscreen_line)
        shell = (ROOT / "config/quickshell/rice-shell/shell.qml").read_text()
        self.assertIn('action === "screenshot-full" ? [home + "/.config/hypr/scripts/screenshot-region.sh", "full"]', shell)

    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.pictures = self.root / "saved images"
        self.runtime = self.root / "runtime"
        self.runtime.mkdir()
        stubs = self.root / "bin"
        stubs.mkdir()
        stub = stubs / "stub"
        stub.write_text("""#!/usr/bin/env bash
set -eu
tool=${0##*/}
printf '%s\\n' "$tool" >> "$HOME/calls"
case $tool in
  hyprpicker)
    echo $$ > "$HOME/picker"
    exec sleep 8 ;;
  hyprctl)
    if [[ $SCENARIO == hang ]]; then exec sleep 2; fi
    picker=$(cat "$HOME/picker" 2>/dev/null) || { echo '{}'; exit; }
    printf '{"DP":{"levels":{"2":[{"pid":%s,"namespace":"hyprpicker","alpha":1}]}}}' "$picker" ;;
  slurp)
    echo $$ > "$HOME/selector"
    case $SCENARIO in
      cancel) exit 1 ;;
      fail-selector) exit 3 ;;
      interrupt) trap '' TERM; exec sleep 3 ;;
    esac
    echo '-10,4 55x22' ;;
  grim)
    if [[ $SCENARIO == fail-grim ]]; then exit 1; fi
    printf PNG > "${!#}" ;;
  xdg-user-dir) echo "$HOME/saved images" ;;
  wl-copy) cat > "$HOME/clipboard"; [[ $SCENARIO != fail-copy ]] ;;
  satty) printf '%s\\n' "$@" > "$HOME/satty-args"; [[ $SCENARIO != fail-editor ]] ;;
  date) echo Screenshot-fixed ;;
  notify-send) echo "$*" >> "$HOME/notifications" ;;
  systemctl) echo 1234 ;;
  qs)
    [[ $# == 7 && $* == 'ipc --pid 1234 call rice captureResult '* ]]
    printf '%s' "${!#}" > "$HOME/receipt"; [[ $SCENARIO != offline ]] ;;
esac
""")
        stub.chmod(0o755)
        for tool in ("hyprpicker", "hyprctl", "slurp", "grim", "xdg-user-dir", "wl-copy",
                     "satty", "date", "notify-send", "systemctl", "qs"):
            (stubs / tool).symlink_to(stub)
        self.env = dict(HOME=str(self.root), XDG_RUNTIME_DIR=str(self.runtime),
                        PATH=f"{stubs}:/usr/bin", SCENARIO="")

    def run_script(self, scenario="", mode="region"):
        return subprocess.run([str(SCRIPT), mode], env=dict(self.env, SCENARIO=scenario),
                              capture_output=True, timeout=6)

    def assert_clean(self):
        self.assertEqual(list(self.runtime.glob("hypr-screenshot.*")), [])
        for name in ("picker", "selector"):
            marker = self.root / name
            if marker.exists():
                with self.assertRaises(ProcessLookupError):
                    os.kill(int(marker.read_text()), 0)

    def test_region_saves_and_copies_same_image(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.pictures / "Screenshot-fixed.png").read_bytes(), b"PNG")
        self.assertEqual((self.root / "clipboard").read_bytes(), b"PNG")
        receipt = json.loads((self.root / "receipt").read_text())
        self.assertEqual(receipt["kind"], "screenshot")
        self.assertEqual(receipt["status"], "success")
        self.assertEqual(receipt["path"], str(self.pictures / "Screenshot-fixed.png"))
        self.assert_clean()

    def test_full_capture_opens_editor(self):
        result = self.run_script(mode="full")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = (self.root / "satty-args").read_text().splitlines()
        self.assertIn("save-to-clipboard", args)
        self.assertNotIn("--auto-copy", args)
        self.assertNotIn("slurp", (self.root / "calls").read_text())
        self.assertFalse((self.root / "receipt").exists())
        self.assert_clean()

    def test_cancel_is_quiet(self):
        self.assertEqual(self.run_script("cancel").returncode, 0)
        self.assertFalse(self.pictures.exists())
        self.assertFalse((self.root / "notifications").exists())
        self.assertFalse((self.root / "receipt").exists())
        self.assert_clean()

    def test_selector_and_capture_errors_are_reported(self):
        for scenario in ("fail-selector", "fail-grim"):
            with self.subTest(scenario=scenario):
                self.assertNotEqual(self.run_script(scenario).returncode, 0)
                self.assertTrue((self.root / "notifications").exists())
                self.assertFalse(self.pictures.exists())
                self.assert_clean()
                (self.root / "notifications").unlink()

    def test_copy_error_retains_saved_file_and_notifies(self):
        self.assertNotEqual(self.run_script("fail-copy").returncode, 0)
        self.assertEqual((self.pictures / "Screenshot-fixed.png").read_bytes(), b"PNG")
        self.assertIn(str(self.pictures / "Screenshot-fixed.png"), (self.root / "notifications").read_text())
        self.assertEqual(json.loads((self.root / "receipt").read_text())["status"], "success")
        self.assert_clean()

    def test_offline_shell_keeps_the_save_and_clipboard(self):
        self.assertEqual(self.run_script("offline").returncode, 0)
        self.assertEqual((self.root / "clipboard").read_bytes(), b"PNG")
        self.assert_clean()

    def test_editor_failure_retains_original_and_reports_location(self):
        self.assertNotEqual(self.run_script("fail-editor", mode="full").returncode, 0)
        saved = self.pictures / "Screenshot-fixed.png"
        self.assertEqual(saved.read_bytes(), b"PNG")
        self.assertIn(str(saved), (self.root / "notifications").read_text())
        self.assert_clean()

    def test_failed_capture_never_copies_or_opens_editor(self):
        self.assertNotEqual(self.run_script("fail-grim", mode="full").returncode, 0)
        self.assertFalse((self.root / "clipboard").exists())
        self.assertFalse((self.root / "satty-args").exists())
        self.assert_clean()

    def test_collision_keeps_existing_file(self):
        self.pictures.mkdir()
        existing = self.pictures / "Screenshot-fixed.png"
        existing.write_bytes(b"original")
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertEqual(existing.read_bytes(), b"original")
        self.assertEqual(list(self.pictures.iterdir()), [existing])
        self.assertFalse((self.root / "receipt").exists())
        self.assertTrue((self.root / "notifications").exists())
        self.assert_clean()

    def test_concurrent_request_does_not_launch_tools(self):
        with (self.runtime / "hypr-screenshot-region.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.run_script().returncode, 0)
        self.assertFalse((self.root / "calls").exists())

    def test_unresponsive_compositor_releases_freeze(self):
        result = self.run_script("hang")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.root / "notifications").exists())
        self.assert_clean()

    def test_term_releases_unresponsive_selector_and_picker(self):
        proc = subprocess.Popen([str(SCRIPT)], env=dict(self.env, SCENARIO="interrupt"),
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline and not (self.root / "selector").exists():
                time.sleep(0.01)
            self.assertTrue((self.root / "selector").is_file())
            proc.terminate()
            self.assertEqual(proc.wait(timeout=2), 143)
            self.assert_clean()
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait()


if __name__ == "__main__":
    unittest.main()
