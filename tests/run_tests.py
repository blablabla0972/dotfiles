#!/usr/bin/env python3
"""Run isolated smoke or full regression tests with a compatible native runtime."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
SMOKE = ("test_island_state", "test_island_layer_height", "test_island_mask_regression",
         "test_island_track_transition", "test_modal_ownership", "test_island_monitor_dispatch",
         "test_live_activities", "test_live_activity_qml",
         "test_idle_telemetry", "test_dashboard_home_loading", "test_autostart_ownership", "test_glass_resources")


def compatible_quickshell():
    explicit = os.environ.get("RICE_TEST_QUICKSHELL")
    candidates = [explicit] if explicit else [
        "/usr/bin/quickshell", str(ROOT / ".runtime/quickshell/current/bin/quickshell"),
        shutil.which("quickshell")]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            binary = str(Path(candidate).resolve())
            try:
                result = subprocess.run([binary, "--private-check-compat"], capture_output=True, timeout=10)
            except (OSError, subprocess.TimeoutExpired):
                continue
            if result.returncode == 0:
                return binary
    raise SystemExit("No Qt-compatible Quickshell; rebuild it or set RICE_TEST_QUICKSHELL to its actual binary")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", choices=("smoke", "full", "unit", "integration", "wayland", "list", "performance", "compositor"))
    args = parser.parse_args()
    binary = compatible_quickshell() if args.profile not in ("unit", "list") else None
    required = [] if args.profile == "list" else ["node"]
    if args.profile not in ("list", "unit"):
        required.append("qml6")
    if args.profile in ("full", "integration"):
        required += ["matugen", "lua", "luac", "c++", "pkg-config", "magick", "dbus-run-session", "gdbus"]
    if args.profile == "performance":
        required += ["c++", "pkg-config"]
    missing = [tool for tool in required if not shutil.which(tool)]
    if missing:
        parser.error("Missing test dependencies: " + ", ".join(missing))
    with tempfile.TemporaryDirectory(prefix="rice-test-tools-") as directory:
        if binary:
            for name in ("quickshell", "qs"):
                Path(directory, name).symlink_to(binary)
        env = dict(os.environ, PATH=directory + os.pathsep + os.environ["PATH"],
                   PYTHONPATH=str(ROOT / "tests"), PYTHONDONTWRITEBYTECODE="1")
        print("Quickshell:", binary, flush=True)
        if args.profile == "smoke":
            commands = [[sys.executable, "-m", "unittest", "-v", *SMOKE]]
        elif args.profile == "full":
            commands = [[sys.executable, "tests/validate.py"],
                        [sys.executable, "tests/check_palette_matrix.py", "--no-desktop"],
                        [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-v"]]
        elif args.profile == "performance":
            # Wall-clock harness cost, not a compositor frame-time benchmark.
            commands = [[sys.executable, "tests/suite_profiles.py", "performance"]]
        elif args.profile == "compositor":
            commands = [[sys.executable, "tests/check_native_compositor.py"]]
        else:
            commands = [[sys.executable, "tests/suite_profiles.py", args.profile]]
        statuses = []
        for command in commands:
            start = time.monotonic()
            statuses.append(subprocess.run(command, cwd=ROOT, env=env).returncode)
            print(f"Stage elapsed: {time.monotonic() - start:.2f}s (exit {statuses[-1]})", flush=True)
    return int(any(statuses))


if __name__ == "__main__":
    raise SystemExit(main())
