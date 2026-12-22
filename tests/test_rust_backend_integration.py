import os
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BACKEND_WRAPPER = ROOT / "rust/bin/rice-backend-wrapper"
RELEASE_BACKENDS = ROOT / "rust/target/release"
FILES = (
    "config/quickshell/rice-shell/services/SystemTelemetry.qml",
    "config/quickshell/rice-shell/services/Hotspot.qml",
    "config/quickshell/rice-shell/services/SessionPrivacy.qml",
    "config/quickshell/clipboard-history/clipboard.py",
    "config/quickshell/rice-shell/overlays/ClipboardHistory.qml",
    "config/quickshell/rice-shell/launcher/UniversalActions.qml",
    "config/quickshell/rice-shell/launcher/UniversalJob.qml",
    "config/quickshell/rice-shell/launcher/QuickLookJob.qml",
    "config/quickshell/rice-shell/services/ThemeCommandQueue.qml",
    "config/quickshell/wallpaper-switcher/apply-wallpaper.sh",
)


class RustBackendIntegrationTest(unittest.TestCase):
    def run_native_python_pair(self, name, args, *, stdin=None, env=None):
        native = RELEASE_BACKENDS / f"rice-{name}"
        self.assertTrue(native.is_file(), f"release backend missing: {native}")
        base_env = {**os.environ, **(env or {})}
        native_result = subprocess.run(
            [str(native), *args], input=stdin, env=base_env,
            capture_output=True, text=True, timeout=5,
        )
        python_result = subprocess.run(
            ["python3", "-S" if name == "clipboard" else "-B",
             str({
                 "telemetry": ROOT / "config/quickshell/rice-shell/dashboard/telemetry.py",
                 "clipboard": ROOT / "config/quickshell/clipboard-history/clipboard.py",
                 "launcher": ROOT / "config/quickshell/rice-shell/launcher/universal_search.py",
                 "hotspot": ROOT / "config/quickshell/rice-shell/services/hotspot_backend.py",
             }[name]), *args],
            input=stdin, env=base_env, capture_output=True, text=True, timeout=5,
        )
        self.assertEqual(native_result.returncode, python_result.returncode,
                         (name, native_result.stderr, python_result.stderr))
        return native_result, python_result

    @unittest.skipUnless(
        all((RELEASE_BACKENDS / f"rice-{name}").is_file()
            for name in ("telemetry", "clipboard", "launcher", "hotspot")),
        "release backends required for native parity checks",
    )
    def test_native_and_python_safe_workloads_both_execute(self):
        native, python = self.run_native_python_pair("telemetry", ["--processes"])
        self.assertIsInstance(json.loads(native.stdout), list)
        self.assertIsInstance(json.loads(python.stdout), list)

        with tempfile.TemporaryDirectory() as directory:
            runtime = Path(directory) / "runtime"
            state = Path(directory) / "state/rice-clipboard"
            runtime.mkdir()
            state.mkdir(parents=True)
            (state / "paused").touch()
            env = {"XDG_RUNTIME_DIR": str(runtime), "XDG_STATE_HOME": str(Path(directory) / "state")}
            native, python = self.run_native_python_pair("clipboard", ["capture-status"], env=env)
            self.assertEqual(json.loads(native.stdout), {"capture": "unavailable"})
            self.assertEqual(json.loads(python.stdout), {"capture": "unavailable"})

        native, python = self.run_native_python_pair("launcher", ["--lock-state"])
        self.assertIn(json.loads(native.stdout), (True, False, None))
        self.assertEqual(json.loads(native.stdout), json.loads(python.stdout))

        native, python = self.run_native_python_pair(
            "hotspot", [], stdin='{"op":"status"}\n',
        )
        for result in (native, python):
            payloads = [json.loads(line) for line in result.stdout.splitlines()]
            self.assertGreaterEqual(len(payloads), 1)
            self.assertTrue(all("ok" in payload and "snapshot" in payload for payload in payloads))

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

    def test_theme_wrapper_falls_back_when_native_binary_is_missing(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            wrapper = folder / "rice-theme"
            wrapper.symlink_to(ROOT / "rust/bin/rice-theme-wrapper")
            result = subprocess.run(
                [str(wrapper), "--help"],
                env={**os.environ, "RICE_RUST_BACKENDS": "1", "RICE_DOTFILES_ROOT": str(ROOT)},
                capture_output=True,
                text=True,
                timeout=3,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("usage", result.stdout.lower())
            self.assertIn("native theme backend missing", result.stderr)

    def test_backend_paths_are_user_portable_and_fixture_safe(self):
        for relative in FILES:
            text = (ROOT / relative).read_text()
            if relative.endswith(".qml"):
                self.assertNotIn("/home/admin/", text, relative)
                self.assertIn('shellDir.endsWith("/rice-shell")', text, relative)
                self.assertIn('Quickshell.env("HOME")', text, relative)

    def test_theme_callers_select_native_and_python(self):
        queue = (ROOT / "config/quickshell/rice-shell/services/ThemeCommandQueue.qml").read_text()
        script = (ROOT / "config/quickshell/wallpaper-switcher/apply-wallpaper.sh").read_text()
        self.assertIn('backendDir + "/rice-theme"', queue)
        self.assertIn('["python3", themeScript]', queue)
        self.assertIn('runner=("$backend")', script)
        self.assertIn('runner=(python3 "$script")', script)

    def test_autostart_uses_user_portable_backend_path(self):
        text = (ROOT / "config/hypr/config/autostart.lua").read_text()
        self.assertNotIn("/home/admin/", text)
        self.assertIn('XDG_CONFIG_HOME:-$HOME/.config', text)
        self.assertIn('rice-clipboard', text)
        self.assertIn('systemd-run --user --quiet --collect', text)
        self.assertIn('--unit=rice-clipboard-rust.service', text)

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
