import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BACKEND_WRAPPER = ROOT / "rust/bin/rice-backend-wrapper"
FILES = (
    "config/quickshell/rice-shell/services/SystemTelemetry.qml",
    "config/quickshell/rice-shell/services/Hotspot.qml",
    "config/quickshell/rice-shell/services/SessionPrivacy.qml",
    "config/quickshell/clipboard-history/clipboard.py",
    "config/quickshell/rice-shell/overlays/ClipboardHistory.qml",
    "config/quickshell/rice-shell/launcher/UniversalActions.qml",
    "config/quickshell/rice-shell/launcher/UniversalJob.qml",
    "config/quickshell/rice-shell/launcher/QuickLookJob.qml",
)


class RustBackendIntegrationTest(unittest.TestCase):
    def test_backend_wrapper_falls_back_when_native_binary_is_missing(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            wrapper = folder / "rice-telemetry"
            wrapper.symlink_to(BACKEND_WRAPPER)
            result = subprocess.run(
                [str(wrapper), "--help"],
                env={**os.environ, "RICE_RUST_BACKENDS": "1", "RICE_DOTFILES_ROOT": str(ROOT)},
                capture_output=True,
                text=True,
                timeout=3,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('"cpu_pct"', result.stdout)
            self.assertIn("native backend missing", result.stderr)

    def test_backend_paths_are_user_portable_and_fixture_safe(self):
        for relative in FILES:
            text = (ROOT / relative).read_text()
            if relative.endswith(".qml"):
                self.assertNotIn("/home/admin/", text, relative)
                self.assertIn('shellDir.endsWith("/rice-shell")', text, relative)
                self.assertIn('Quickshell.env("HOME")', text, relative)

    def test_autostart_uses_user_portable_backend_path(self):
        text = (ROOT / "config/hypr/config/autostart.lua").read_text()
        self.assertNotIn("/home/admin/", text)
        self.assertIn('XDG_CONFIG_HOME:-$HOME/.config', text)
        self.assertIn('rice-clipboard', text)

    def test_front_door_maps_processes_to_telemetry(self):
        source = (ROOT / "rust/app/src/cli.rs").read_text()
        self.assertIn('Arg::new("processes")', source)
        self.assertIn('rice-telemetry', (ROOT / "rust/app/src/units/telemetry.rs").read_text())

    def test_front_door_switch_uses_manifest_name(self):
        source = (ROOT / "rust/app/src/units/mod.rs").read_text()
        self.assertIn('RUST_ANYTHING_UNIT_RICE_', source)
        self.assertIn('root.join("target/release")', source)

    def test_front_door_root_processes_shape(self):
        source = (ROOT / "rust/app/src/cli.rs").read_text()
        self.assertIn('.arg(rest())', source)
        self.assertIn('"processes"', source)
        self.assertIn('run_args', (ROOT / "rust/app/src/units/telemetry.rs").read_text())

    def test_native_requires_explicit_switch(self):
        for relative in FILES:
            if relative.endswith(".qml"):
                text = (ROOT / relative).read_text()
                self.assertIn('Quickshell.env("RICE_RUST_BACKENDS") !== "0"', text, relative)

    def test_wrapper_honors_root_on_missing_binary(self):
        text = (ROOT / "rust/bin/rice-backend-wrapper").read_text()
        self.assertIn('RICE_DOTFILES_ROOT', text)
        self.assertIn('config=$RICE_DOTFILES_ROOT/config', text)

    def test_front_door_uses_app_target_dir(self):
        text = (ROOT / "rust/app/src/units/mod.rs").read_text()
        self.assertIn('target/release', text)
        self.assertIn('CARGO_MANIFEST_DIR', text)
        self.assertNotIn('root.join("../target/release")', text)


if __name__ == "__main__":
    unittest.main()
