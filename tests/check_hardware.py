"""Validate current Hyprland outputs and optionally watch hotplug changes."""
import argparse
import json
import math
import subprocess
import time


def snapshot():
    monitors = json.loads(subprocess.check_output(["hyprctl", "-j", "monitors"], text=True, timeout=3))
    errors = subprocess.check_output(["hyprctl", "configerrors"], text=True, timeout=3).strip()
    return {"monitors": [{key: monitor.get(key) for key in ("name", "scale", "width", "height", "focused")}
                         for monitor in monitors], "config_errors": errors}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--watch-seconds", type=float, default=0)
    parser.add_argument("--interval", type=float, default=1)
    args = parser.parse_args()
    if not (0 < args.interval < math.inf and 0 <= args.watch_seconds < math.inf):
        parser.error("interval must be positive and watch duration cannot be negative")
    samples = []
    deadline = time.monotonic() + args.watch_seconds
    while True:
        current = snapshot()
        if current["config_errors"]:
            raise SystemExit(current["config_errors"])
        monitors = current["monitors"]
        if (not monitors or len({item["name"] for item in monitors}) != len(monitors)
                or any(not item["name"] or any(not isinstance(item[key], (int, float))
                       or not 0 < item[key] < math.inf for key in ("scale", "width", "height"))
                       for item in monitors)):
            raise SystemExit("no valid Hyprland monitor snapshot")
        samples.append(current)
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        time.sleep(min(args.interval, remaining))
    output = {"samples": samples, "monitor_names": sorted({item["name"] for sample in samples for item in sample["monitors"]}),
              "changes": sum(a["monitors"] != b["monitors"] for a, b in zip(samples, samples[1:]))}
    print(json.dumps(output, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
