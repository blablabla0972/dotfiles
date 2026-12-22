"""Read and change laptop radios. Never forward Tailscale peer or login data."""

import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys


def run(*command, timeout=3):
    return subprocess.run(command, env=dict(os.environ, LC_ALL="C"), check=True,
                          text=True, capture_output=True, timeout=timeout).stdout


def vpn():
    data = json.loads(run("tailscale", "status", "--json", "--peers=false"))
    state = data.get("BackendState")
    if state == "Running":
        return "online" if (data.get("Self") or {}).get("Online") else "connecting"
    return {"Stopped": "off", "Starting": "connecting", "NeedsLogin": "login"}.get(state, "")


def radios():
    items = json.loads(run("rfkill", "--json", "--output", "ID,TYPE,DEVICE,SOFT,HARD"))["rfkilldevices"]
    return {f'{r["type"]}:{r["device"]}': (str(r["id"]), r["soft"] == "blocked")
            for r in items if r["type"] in ("wlan", "bluetooth", "wwan", "wimax")
            and r["hard"] == "unblocked" and r["soft"] in ("blocked", "unblocked")}


def airplane(enable, path):
    devices = radios()
    if not devices:
        raise ValueError("No available radios")
    current = [key for key, (_, blocked) in devices.items() if not blocked]
    if enable:
        if not current:
            return
        # Store names, since rfkill numbers can change after hotplug.
        path.write_text(json.dumps(current))
        targets = current
    else:
        if current:
            return
        saved = json.loads(path.read_text()) if path.exists() else list(devices)
        targets = [key for key in devices if key in saved]
        if not targets:
            raise ValueError("Previously active devices are gone")
    try:
        run("rfkill", "block" if enable else "unblock", *(devices[key][0] for key in targets))
        after = radios()
        if any(key not in after or after[key][1] != enable for key in targets):
            raise ValueError("Radio change was not confirmed")
    except (OSError, ValueError, subprocess.SubprocessError):
        # A multi-device request can fail after changing the first radio.
        run("rfkill", "unblock" if enable else "block", *(devices[key][0] for key in targets))
        raise
    if not enable:
        path.unlink(missing_ok=True)


def status():
    result = {"vpn": "", "airplane": None}
    try:
        result["vpn"] = vpn()
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    try:
        devices = radios()
        if devices:
            result["airplane"] = all(blocked for _, blocked in devices.values())
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return result


def main(action):
    os.umask(0o077)
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    with (runtime / "rice-laptop-controls.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if action in ("vpn-on", "vpn-off"):
            # Bare 'up' preserves the current tailnet and all saved flags.
            if vpn() not in ("online", "off", "connecting"):
                raise ValueError("Sign in to Tailscale")
            run("tailscale", "up" if action == "vpn-on" else "down", timeout=10)
        elif action in ("airplane-on", "airplane-off"):
            airplane(action == "airplane-on", runtime / "rice-airplane.json")
        elif action != "status":
            return 2
        print(json.dumps(status()))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1]))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError):
        sys.exit(1)
