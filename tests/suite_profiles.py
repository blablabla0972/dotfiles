"""Partition discovery without excluding any test from the full suite."""
import argparse
from pathlib import Path
import unittest
import sys

UNIT = {
    "test_adaptive_tokens", "test_dashboard_home_redesign", "test_idle_telemetry",
    "test_island_state", "test_live_activities", "test_notification_actions", "test_palette_surfaces",
    "test_wifi_drawer_redesign", "test_launcher_quick_actions", "test_hymission",
    "test_launcher_cache.LauncherSearchTests",
}
WAYLAND = {
    "test_launcher_cache.LauncherCacheTests", "test_launcher_calculator",
    "test_launcher_clipboard", "test_launcher_store",
}


def classify(test_id):
    parts = test_id.split(".")
    for group, prefixes in (("unit", UNIT), ("wayland", WAYLAND)):
        if parts[0] in prefixes or ".".join(parts[:2]) in prefixes:
            return group
    return "integration"


def flatten(suite):
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            yield from flatten(test)
        else:
            yield test


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", choices=("unit", "integration", "wayland", "list", "performance"))
    args = parser.parse_args()
    loader = unittest.TestLoader()
    pattern = "test_dashboard_motion.py" if args.profile == "performance" else "test*.py"
    tests = list(flatten(loader.discover(str(Path(__file__).parent), pattern=pattern)))
    if loader.errors:
        print(*loader.errors, file=sys.stderr)
        return 1
    if args.profile == "performance":
        result = unittest.TextTestRunner(verbosity=2).run(unittest.TestSuite(tests))
        return int(not result.wasSuccessful() or bool(result.skipped) or not result.testsRun)
    if args.profile == "list":
        for group in ("unit", "integration", "wayland"):
            print(f"{group}: {sum(classify(t.id()) == group for t in tests)} tests")
        return 0
    selected = unittest.TestSuite(t for t in tests if classify(t.id()) == args.profile)
    result = unittest.TextTestRunner(verbosity=2).run(selected)
    return int(not result.wasSuccessful())


if __name__ == "__main__":
    raise SystemExit(main())
