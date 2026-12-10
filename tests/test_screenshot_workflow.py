from pathlib import Path
import subprocess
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
        self.assertIn('if [[ $mode == full ]]; then\n    grim -l 0 "$tmp/capture.png"\n    preview\n    exit', SCRIPT.read_text())

    def test_region_script_has_cancel_and_cleanup_guards(self):
        source = SCRIPT.read_text()
        subprocess.run(["bash", "-n", str(SCRIPT)], check=True, capture_output=True, text=True)
        for fragment in (
            'flock -n 9 || exit 0',
            'region) tools=(grim wl-copy hyprpicker hyprctl jq slurp)',
            'notify-send "Ảnh chụp màn hình" "Thiếu lệnh $tool."',
            'hyprpicker -r -z -d',
            'sleep 0.08',
            '> "$tmp/geometry" &',
            'wait "$selector" && read -r geometry < "$tmp/geometry" && [[ -n $geometry ]] || exit 0',
            'rm -rf -- "$tmp"',
            'wl-copy --type image/png < "$output"',
            '--actions-on-enter save-to-clipboard',
        ):
            self.assertIn(fragment, source)
        self.assertNotIn('--auto-copy', source)


if __name__ == "__main__":
    unittest.main()
