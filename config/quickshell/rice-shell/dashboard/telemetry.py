#!/usr/bin/env python3
import json
import math
import os
import platform
import subprocess
import sys
import time

def cpu_times():
    with open("/proc/stat") as f:
        fields = [int(v) for v in f.readline().split()[1:9]]
    return sum(fields), fields[3] + fields[4]


def cpu_usage(before, after):
    total = after[0] - before[0]
    idle = after[1] - before[1]
    if total <= 0 or idle < 0:
        return None
    return max(0, min(100, round(100 * (total - idle) / total)))


def root_filesystem():
    try:
        with open("/proc/self/mountinfo") as f:
            for line in f:
                before, after = line.split(" - ", 1)
                if before.split()[4] == "/":
                    return after.split()[0]
    except (OSError, ValueError, IndexError):
        pass
    return "unknown"


def gib(value):
    return f"{value / (1024**3):.1f} GiB" if value is not None else None


def get_telemetry(include_processes=True, *, wait=time.sleep):
    # Measure busy CPU time, not the number of runnable tasks.
    cpu_pct = None
    try:
        before = cpu_times()
        wait(0.2)
        cpu_pct = cpu_usage(before, cpu_times())
    except (OSError, ValueError, IndexError):
        pass

    # 1. System Uptime
    uptime_str = None
    try:
        with open("/proc/uptime") as f:
            up_secs = float(f.read().split()[0])
        if not math.isfinite(up_secs) or up_secs < 0:
            raise ValueError("invalid uptime")
        days = int(up_secs // 86400)
        hours = int((up_secs % 86400) // 3600)
        mins = int((up_secs % 3600) // 60)
        if days > 0:
            uptime_str = f"{days}d {hours}h {mins}m"
        elif hours > 0:
            uptime_str = f"{hours}h {mins}m"
        else:
            uptime_str = f"{mins}m"
    except (OSError, ValueError, IndexError, TypeError):
        pass

    # 2. Memory (RAM)
    mem = {}
    try:
        with open("/proc/meminfo") as f:
            for line in f:
                parts = line.split(":")
                if len(parts) != 2 or (key := parts[0].strip()) not in ("MemTotal", "MemAvailable"):
                    continue
                try:
                    value = int(parts[1].split()[0])
                    if value >= 0:
                        mem[key] = value
                except (ValueError, IndexError):
                    continue
    except OSError:
        pass
    total_kb = mem.get("MemTotal") or None
    avail_kb = mem.get("MemAvailable")
    if total_kb is not None and avail_kb is not None:
        avail_kb = min(total_kb, avail_kb)
        used_kb = total_kb - avail_kb
        ram_pct = max(0, min(100, round((used_kb / total_kb) * 100)))
    else:
        avail_kb = used_kb = ram_pct = None

    # 3. Disk Usage (Root filesystem /)
    try:
        fs = os.statvfs("/")
        block_size = int(fs.f_frsize)
        disk_total = int(fs.f_blocks) * block_size
        if disk_total <= 0 or block_size <= 0 or fs.f_bfree < 0 or fs.f_bavail < 0:
            raise ValueError("invalid filesystem capacity")
        disk_used = min(disk_total, max(0, (int(fs.f_blocks) - int(fs.f_bfree)) * block_size))
        disk_free = min(disk_total, int(fs.f_bavail) * block_size)
        disk_pct = max(0, min(100, round((disk_used / disk_total) * 100)))
        disk_used_gb = gib(disk_used)
        disk_free_gb = gib(disk_free)
        disk_total_gb = gib(disk_total)
    except (OSError, ValueError, TypeError, OverflowError):
        disk_pct = disk_used_gb = disk_free_gb = disk_total_gb = None

    # 4. CPU Model
    cpu_model = "Linux Processor"
    try:
        with open("/proc/cpuinfo") as f:
            for line in f:
                if "model name" in line:
                    cpu_model = line.split(":", 1)[1].strip()
                    break
    except Exception:
        pass

    # Load average is a separate scheduling metric.
    load_str = "—"
    load_1m = "—"
    try:
        loads = os.getloadavg()
        if len(loads) != 3 or not all(math.isfinite(v) and v >= 0 for v in loads):
            raise ValueError("invalid load averages")
        load_str = ", ".join(f"{v:.2f}" for v in loads)
        load_1m = f"{loads[0]:.2f}"
    except (OSError, ValueError, TypeError):
        pass

    try:
        os_name = platform.freedesktop_os_release().get("PRETTY_NAME", "Linux")
    except OSError:
        os_name = "Linux"

    sample = {
        "cpu_pct": cpu_pct,
        "cpu_load": load_str,
        "cpu_model": cpu_model,
        "cpu_threads": os.cpu_count() or 1,
        "load_1m": load_1m,
        "hostname": platform.node(),
        "os_name": os_name,
        "kernel": platform.release(),
        "desktop": os.environ.get("XDG_CURRENT_DESKTOP") or os.environ.get("XDG_SESSION_DESKTOP") or "Linux",
        "filesystem": root_filesystem(),
        "ram_used": gib(used_kb * 1024) if used_kb is not None else None,
        "ram_total": gib(total_kb * 1024) if total_kb is not None else None,
        "ram_pct": ram_pct,
        "ram_available": gib(avail_kb * 1024) if avail_kb is not None else None,
        "disk_used": disk_used_gb,
        "disk_total": disk_total_gb,
        "disk_free": disk_free_gb,
        "disk_pct": disk_pct,
        "uptime": uptime_str
    }
    if include_processes:
        sample["processes"] = top_processes()
    return sample

def top_processes():
    try:
        result = subprocess.run(
            ["ps", "-eo", "pid=,pcpu=,rss=,comm=", "--sort=-pcpu"],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            env={**os.environ, "LC_ALL": "C"}, check=True, timeout=1,
        )
        processes = []
        for row in result.stdout.splitlines():
            pid, cpu, rss, name = row.split(None, 3)
            pid = int(pid)
            if pid == os.getpid() or name == "ps":
                continue
            processes.append({"pid": pid, "name": name, "cpu": float(cpu), "mib": round(int(rss) / 1024)})
            if len(processes) == 3:
                break
        return processes
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


def power_sample(supply, display, modes):
    def cached(obj, key, default=None):
        value = obj.get_cached_property(key) if obj is not None else None
        val = value.unpack() if value is not None else default
        return default if isinstance(val, float) and not math.isfinite(val) else val

    sample = {"battery": None, "profile": ""}
    # Never join an old display device to a new supply.
    owner = supply.get_name_owner() if supply is not None else None
    on_battery = cached(supply, "OnBattery")
    level = cached(display, "Percentage")
    if (owner and display is not None and owner == display.get_name_owner() and isinstance(on_battery, bool)
            and isinstance(level, (int, float))):
        sample["onBattery"] = on_battery
        sample["battery"] = {
            "ready": True, "isPresent": cached(display, "IsPresent", False),
            "isLaptopBattery": cached(display, "Type") == 2,
            "percentage": max(0, min(level, 100)) / 100,
            "state": cached(display, "State", 0),
            "changeRate": cached(display, "EnergyRate", 0),
            "energy": cached(display, "Energy", 0),
            "energyCapacity": cached(display, "EnergyFull", 0),
            "timeToFull": cached(display, "TimeToFull", 0),
            "timeToEmpty": cached(display, "TimeToEmpty", 0),
        }
    if modes is not None and modes.get_name_owner():
        sample["profile"] = cached(modes, "ActiveProfile", "")
        sample["performance"] = any(p.get("Profile") == "performance"
                                    for p in cached(modes, "Profiles", []))
    return sample


def watch_power():
    """Keep the display battery and profiles current across D-Bus owner changes."""
    try:
        from gi.repository import Gio, GLib
    except ImportError:
        return None

    upower = "org.freedesktop.UPower"
    path = "/org/freedesktop/UPower"
    profiles = upower + ".PowerProfiles"
    flags = Gio.DBusProxyFlags.DO_NOT_AUTO_START | Gio.DBusProxyFlags.GET_INVALIDATED_PROPERTIES
    proxies = [None, None, None]
    previous = None

    def publish(*_):
        nonlocal previous
        sample = power_sample(*proxies)
        if previous != sample:
            print(json.dumps({"power": sample}, allow_nan=False), flush=True)
            previous = sample

    def ready(_source, result, index):
        try:
            obj = Gio.DBusProxy.new_for_bus_finish(result)
        except GLib.Error:
            return
        proxies[index] = obj
        obj.connect("notify::g-name-owner", publish)
        obj.connect("g-properties-changed", publish)
        publish()

    # A slow GetAll must not block the other service or the 12 s sample watchdog.
    for index, (name, obj_path, interface) in enumerate((
        (upower, path, upower),
        (upower, path + "/devices/DisplayDevice", upower + ".Device"),
        (profiles, path + "/PowerProfiles", profiles),
    )):
        Gio.DBusProxy.new_for_bus(Gio.BusType.SYSTEM, flags, None, name, obj_path,
                                  interface, None, ready, index)

    loop = GLib.MainLoop()

    def dispatch(seconds):
        GLib.timeout_add(round(seconds * 1000), loop.quit)
        loop.run()

    return dispatch


def watch_telemetry(period=5.0, *, include_processes=True):
    """Stream snapshots at the configured cadence."""
    period = max(0.25, period)
    wait = time.sleep if include_processes else (watch_power() or time.sleep)
    while True:
        started = time.monotonic()
        print(json.dumps(get_telemetry(include_processes, wait=wait), allow_nan=False), flush=True)
        remaining = max(0, period - (time.monotonic() - started))
        wait(remaining)


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--watch-summary":
        watch_telemetry(include_processes=False)
    elif len(sys.argv) >= 2 and sys.argv[1] == "--processes":
        print(json.dumps(top_processes(), allow_nan=False))
    elif len(sys.argv) >= 2 and sys.argv[1] == "--watch":
        watch_telemetry(float(sys.argv[2]) if len(sys.argv) > 2 else 5.0)
    else:
        print(json.dumps(get_telemetry(), allow_nan=False))
