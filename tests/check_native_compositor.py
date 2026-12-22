#!/usr/bin/env python3
"""Opt-in live Hyprland check: open/reverse/close Dashboard on the focused output.

No config changes, synthetic input, restarts, or destructive operations.
Requires a settled desktop; run separately from offscreen regression tests.
"""
import json
import subprocess
import time


def command(*args):
    return subprocess.check_output(args, text=True, timeout=5).strip()


def wait(probe, description, timeout=6):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = probe()
        if value:
            return value
        time.sleep(.015)
    raise RuntimeError("Timed out: " + description)


def main():
    pid = int(command("systemctl", "--user", "show", "rice-shell.service", "-p", "MainPID", "--value"))
    if pid <= 0:
        raise RuntimeError("Live Rice Shell service is not running")
    restarts = command("systemctl", "--user", "show", "rice-shell.service", "-p", "NRestarts", "--value")
    ipc = ["quickshell", "ipc", "--pid", str(pid)]
    assert command(*ipc, "prop", "get", "rice", "status") == "ok"
    monitors = json.loads(command("hyprctl", "-j", "monitors"))
    monitor = next(m for m in monitors if m["focused"])
    output = monitor["name"]

    def layer_map():
        return json.loads(command("hyprctl", "-j", "layers"))

    def layers():
        return [layer for level in layer_map()[output]["levels"].values()
                for layer in level if layer["pid"] == pid]

    def mapped(namespace):
        return any(layer["namespace"] == namespace for layer in layers())

    def geometry():
        layer, = [l for l in layers() if l["namespace"] == "rice-island"]
        return layer["x"], layer["w"], layer["h"]

    def dashboard_input_active():
        # One-screen dashboards use HyprlandFocusGrab instead of a dismiss layer.
        return mapped("rice-island-dismiss") or geometry()[2] >= 500

    def dashboard_closed():
        return not mapped("rice-island-dismiss") and geometry()[2] <= settled[2]

    def call(name, *args):
        command(*ipc, "call", "rice", name, *args)

    modal_names = {"rice-island-dismiss", "rice-launcher", "rice-power-menu",
                   "rice-window-switcher", "clipboard-history", "clipboard-history-dismiss",
                   "rice-connectivity-menu"}
    if any(layer["pid"] == pid and layer["namespace"] in modal_names
           for screen in layer_map().values() for level in screen["levels"].values() for layer in level):
        raise RuntimeError("Close open Rice modal before running this live check")
    settled = geometry()
    if not 0 < settled[2] < 300:
        raise RuntimeError(f"Island not in compact state: {settled}")
    timings = []
    opened_by_test = False
    try:
        for _ in range(3):
            start = time.monotonic()
            call("toggleDashboard", "Home")
            opened_by_test = True
            wait(dashboard_input_active, "dashboard input or focus grab")
            wait(lambda: geometry()[2] >= 500, "expanded buffer")
            assert geometry()[:2] == settled[:2], "initial horizontal shift"
            opened_ms = (time.monotonic() - start) * 1000
            start = time.monotonic()
            call("dismissDashboard")
            time.sleep(.075)
            call("toggleDashboard", "Home")
            wait(dashboard_input_active, "reverse dashboard input or focus grab")
            wait(lambda: geometry()[2] >= 500, "reopened buffer")
            release_ms = (time.monotonic() - start) * 1000
            for _ in range(12):
                assert geometry()[:2] == settled[:2], "horizontal shift during reversal"
                time.sleep(.012)
            start = time.monotonic()
            call("dismissDashboard")
            wait(dashboard_closed, "final dashboard input released")
            wait(lambda: geometry() == settled, "compact buffer reclaimed")
            opened_by_test = False
            timings.append({"open_ms": round(opened_ms, 1), "release_ms": round(release_ms, 1),
                            "reclaim_ms": round((time.monotonic() - start) * 1000, 1)})
    finally:
        if opened_by_test:
            call("dismissDashboard")
    assert command("systemctl", "--user", "show", "rice-shell.service", "-p", "MainPID", "--value") == str(pid)
    assert command("systemctl", "--user", "show", "rice-shell.service", "-p", "NRestarts", "--value") == restarts
    assert command("hyprctl", "configerrors") == ""
    assert command(*ipc, "prop", "get", "rice", "status") == "ok"
    print(json.dumps({"result": "PASS", "screen": output, "pid": pid,
                      "refresh_hz": monitor.get("refreshRate"), "compact_geometry": settled,
                      "reversals": 3, "timings": timings, "restarts": restarts,
                      "measurement": "IPC and compositor map/release/reclaim; not frame time"}, indent=2))


if __name__ == "__main__":
    main()
