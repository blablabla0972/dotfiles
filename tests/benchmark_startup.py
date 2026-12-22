"""Measure the real run/ready scripts on throwaway systemd units in run_headless.sh."""
import argparse
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
START = ROOT / "config/hypr/scripts/start-rice-shell.sh"
BACKENDS = ROOT / "rust/target/release"
RUNTIME = Path(os.environ["XDG_RUNTIME_DIR"])


def manager(*args, **kwargs):
    runtime = os.environ["RICE_MANAGER_RUNTIME"]
    env = dict(os.environ, XDG_RUNTIME_DIR=runtime, DBUS_SESSION_BUS_ADDRESS=f"unix:path={runtime}/bus")
    return subprocess.run([args[0], "--user", *args[1:]], env=env, text=True,
                          capture_output=True, timeout=24, **kwargs)


def measure(index, cold, lifecycle):
    label = "cold" if cold else "warm"
    unit = f"rice-lab-{RUNTIME.name}-{index}-{label}.service"
    log = RUNTIME / f"{unit}.log"
    cache = RUNTIME / f"cache-{index}"
    env = {k: os.environ[k] for k in ("HOME", "PATH", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
           "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "DBUS_SYSTEM_BUS_ADDRESS", "WAYLAND_DISPLAY")}
    env.update(XDG_CACHE_HOME=str(cache), XDG_CURRENT_DESKTOP="sway", QT_QPA_PLATFORM="wayland",
               PIPEWIRE_RUNTIME_DIR=str(RUNTIME), QS_DISABLE_CRASH_HANDLER="1",
               RICE_BACKEND_DIR=str(BACKENDS), RICE_RUST_BACKENDS="1")
    sample = dict(mode=label, iteration=index)
    members = None
    try:
        result = manager("systemd-run", "--quiet", "--collect", "--unit=" + unit, "--service-type=exec",
                         "-p", "TimeoutStartSec=15s", "-p", "TimeoutStopSec=5s", "-p", "RuntimeMaxSec=60s",
                         "-p", f"StandardOutput=file:{log}", "-p", "StandardError=inherit",
                         "-p", "UnsetEnvironment=DISPLAY HYPRLAND_INSTANCE_SIGNATURE WAYLAND_SOCKET",
                         "-p", f"ExecStartPost={START} ready ${{MAINPID}}",
                         *(f"--setenv={k}={v}" for k, v in env.items()), str(START), "run")
        if result.returncode:
            raise RuntimeError(result.stderr.strip())
        fields = manager("systemctl", "show", unit, "-p", "MainPID,ExecMainStartTimestampMonotonic,"
                         "ActiveEnterTimestampMonotonic,ControlGroup", check=True)
        info = dict(line.split("=", 1) for line in fields.stdout.splitlines())
        pid = int(info["MainPID"])
        sample["ready_ms"] = (int(info["ActiveEnterTimestampMonotonic"])
                              - int(info["ExecMainStartTimestampMonotonic"])) / 1000
        if not pid or sample["ready_ms"] <= 0:
            raise RuntimeError("No managed shell reached active state")
        sample["pid"] = pid
        for line in Path(f"/proc/{pid}/smaps_rollup").read_text().splitlines():
            if line.startswith(("Pss:", "Rss:", "SwapPss:")):
                sample[line.split(":")[0] + "_KiB"] = int(line.split()[1])
        members = Path("/sys/fs/cgroup" + info["ControlGroup"]) / "cgroup.procs"
        if lifecycle:
            sample["lifecycle"] = check_lifecycle(pid, members)
    except (OSError, subprocess.SubprocessError, RuntimeError, ValueError) as exc:
        sample["failure"] = str(exc)
    finally:
        stopped = manager("systemctl", "stop", unit)
        if stopped.returncode and "failure" not in sample:
            sample["failure"] = stopped.stderr
        try:
            if members and members.read_text().strip():
                sample["failure"] = "Orphan processes in stopped unit"
        except FileNotFoundError:
            pass  # systemd removes the empty cgroup after stopping the unit.
        sample["stderr"] = [line for line in log.read_text(errors="replace").splitlines()
                            if " WARN " in line or " ERROR" in line] if log.exists() else []
    return sample


def check_lifecycle(pid, members):
    def ipc(*args):
        return subprocess.run(["quickshell", "ipc", "--pid", str(pid), *args], check=True,
                              capture_output=True, text=True, timeout=3).stdout.strip()

    def workers():
        found = {}
        for member in members.read_text().split():
            try:
                args = Path(f"/proc/{member}/cmdline").read_bytes().split(b"\0")
                if b"--watch-summary" in args:
                    if Path(f"/proc/{member}/exe").readlink() != BACKENDS / "rice-telemetry":
                        raise RuntimeError("Expected the release telemetry binary")
                    found[int(member)] = "telemetry"
                elif any(word.endswith((b"hotspot_backend.py", b"rice-hotspot")) for word in args):
                    found[int(member)] = "hotspot"
                elif b"--no-duplicate" in args and int(member) != pid:
                    raise RuntimeError("Second Quickshell in managed unit")
            except FileNotFoundError:
                continue
        return found

    def settled(previous):
        until = time.monotonic() + 9
        while time.monotonic() < until:
            current = workers()
            if (not previous.intersection(current) and list(current.values()).count("telemetry") == 1
                    and list(current.values()).count("hotspot") <= 1 and ipc("prop", "get", "rice", "status") == "ok"):
                return current
            time.sleep(.1)
        raise RuntimeError(f"Worker replacement failed: {previous}, {workers()}")

    current = settled(set())
    for _ in range(2):
        ipc("call", "rice", "reloadShell")
        current = settled(set(current))
    time.sleep(1.7)  # Cover the telemetry restart timer after the second reload.
    if current != workers():
        raise RuntimeError("Worker changed after reload")
    screens = []
    for cmd, count in [("create_output", 2), ("output HEADLESS-2 scale 1.5", 2),
                       ("output HEADLESS-2 disable", 1), ("output HEADLESS-2 enable", 2)]:
        result = subprocess.run(["swaymsg", "-r", cmd], check=True, text=True, capture_output=True, timeout=3)
        if not all(item["success"] for item in json.loads(result.stdout)):
            raise RuntimeError(result.stdout)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            outputs = json.loads(subprocess.check_output(["swaymsg", "-rt", "get_outputs"], timeout=3))
            scales = {item["name"]: item["scale"] for item in outputs if item["active"]}
            if len(scales) == count and ipc("prop", "get", "rice", "screenCount") == str(count):
                break
            time.sleep(.1)
        else:
            raise RuntimeError(f"Screen count mismatch after {cmd}: {scales}")
        screens.append(scales)
    if screens[1] != {"HEADLESS-1": 1.0, "HEADLESS-2": 1.5} or screens[-1] != screens[1]:
        raise RuntimeError(f"Mixed scale missing: {screens}")
    return dict(reloads=2, screens=screens, workers=list(current.values()))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=10)
    args = parser.parse_args()
    if args.runs < 1 or not RUNTIME.name.startswith("rice-lab.") or not os.environ.get("RICE_MANAGER_RUNTIME"):
        parser.error("run via tests/run_headless.sh startup --runs N")
    for unit in ("telemetry", "clipboard", "launcher", "hotspot"):
        if not os.access(BACKENDS / f"rice-{unit}", os.X_OK):
            parser.error("build the four native backends in rust/ with cargo build --locked --release")
    (Path(os.environ["XDG_CONFIG_HOME"]) / "quickshell").symlink_to(ROOT / "config/quickshell")
    samples = []
    for number in range(1, args.runs + 1):
        for cold in (True, False):
            samples.append(measure(number, cold, not cold and number == args.runs))
            if "failure" in samples[-1]:
                break
        if "failure" in samples[-1]:
            break
    failures = sum("failure" in row for row in samples)
    report = dict(samples=samples, failures=failures)
    for name in ("cold", "warm"):
        values = sorted(row["ready_ms"] for row in samples if row["mode"] == name and "failure" not in row)
        if values:
            report[name] = dict(median_ms=statistics.median(values), p95_ms=values[math.ceil(len(values)*.95)-1])
    print(json.dumps(report))
    raise SystemExit(bool(failures))
