"""Validate current Hyprland outputs and optionally watch hotplug changes."""
import argparse
import json
import subprocess
import time


def snapshot():
    monitors = json.loads(subprocess.check_output(["hyprctl", "-j", "monitors"], text=True))
    errors = subprocess.check_output(["hyprctl", "configerrors"], text=True).strip()
    return {"monitors": [{key: monitor.get(key) for key in ("name", "scale", "width", "height", "focused")}
                         for monitor in monitors], "config_errors": errors}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--watch-seconds", type=float, default=0)
    parser.add_argument("--interval", type=float, default=1)
    args = parser.parse_args()
    if args.interval <= 0 or args.watch_seconds < 0:
        parser.error("interval must be positive and watch duration cannot be negative")
    samples = []
    deadline = time.monotonic() + args.watch_seconds
    while True:
        current = snapshot()
        if current["config_errors"]:
            raise SystemExit(current["config_errors"])
        if not current["monitors"] or any(item["scale"] <= 0 for item in current["monitors"]):
            raise SystemExit("no valid Hyprland monitor snapshot")
        samples.append(current)
        if time.monotonic() >= deadline:
            break
        time.sleep(args.interval)
    output = {"samples": samples, "monitor_names": sorted({item["name"] for sample in samples for item in sample["monitors"]}),
              "changes": sum(a["monitors"] != b["monitors"] for a, b in zip(samples, samples[1:]))}
    print(json.dumps(output, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
