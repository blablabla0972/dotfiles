"""Run with dbus-run-session -- python3 rust/desktop/check.py rust/target/release/rice-desktop."""
from contextlib import ExitStack
from gi.repository import Gio, GLib
import time
import json
import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory


def frame(op, *args):
    return json.dumps(dict(op=op, args=args)).encode() + b"\n"


def line(reader, event):
    result = json.loads(reader.readline())
    assert result["event"] == event, result
    return result


def notify(*args):
    return int(subprocess.check_output(
        ["notify-send", "--print-id", "-a", "Rice test", *args], timeout=3))


def check(binary, base):
    config = base / "cfg"
    state = base / "state"
    (config / "rice/theme").mkdir(parents=True)
    (state / "desktop-wallpaper").mkdir(parents=True)
    endpoint = base / "rice-desktop/socket"
    env = dict(os.environ, XDG_RUNTIME_DIR=str(base), XDG_CONFIG_HOME=str(config),
               XDG_STATE_HOME=str(state))
    with ExitStack() as resources:
        ready = resources.enter_context(socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM))
        ready.settimeout(3)
        address = base / "notify.sock"
        ready.bind(str(address))
        env["NOTIFY_SOCKET"] = str(address)
        process = resources.enter_context(subprocess.Popen([binary, "daemon"], env=env))
        try:
            assert ready.recv(64) == b"READY=1"
            assert stat.S_IMODE(endpoint.stat().st_mode) == 0o600
            with socket.socket(socket.AF_UNIX) as stream:
                stream.settimeout(3)
                stream.connect(str(endpoint))
                reader = stream.makefile("rb")
                stream.sendall(frame("subscribe", "notifications"))
                ready = line(reader, "ready")
                assert ready["notifications"] and ready["watch"], ready
                identity = notify("-t", "0", "Tiếng Việt")
                initial = line(reader, "notification")["notification"]
                assert initial["id"] == identity and initial["summary"] == "Tiếng Việt"
                assert notify("-r", str(identity), "-t", "0", "Updated") == identity
                update = line(reader, "notification")["notification"]
                assert update["deliveryRevision"] > initial["deliveryRevision"]
                stream.sendall(frame("notification", "dismiss", str(identity), str(initial["deliveryRevision"])))

                request = frame("notification", "dismiss", str(identity), str(update["deliveryRevision"]))
                stream.sendall(request[:12])
                new_file = state / "desktop-wallpaper/new.json"
                new_file.write_text("{}")
                new_file.rename(new_file.with_name("adaptive-theme.json"))
                line(reader, "theme-files")
                stream.sendall(request[12:])
                assert line(reader, "notification-closed")["id"] == identity

                subprocess.run([binary, "call", "ui", "launcher"], env=env, timeout=3, check=True)
                assert line(reader, "ui")["action"] == "launcher"
                failed = subprocess.run([binary, "call", "media", "state", "not-mpris"],
                                        env=env, capture_output=True, text=True, timeout=3)
                assert failed.returncode != 0 and "invalid MPRIS bus name" in failed.stderr
                notify("-t", "300", "Expires")
                expired = line(reader, "notification")["notification"]["id"]
                assert line(reader, "notification-closed")["id"] == expired
        finally:
            process.terminate()
            process.wait(timeout=3)
    assert not endpoint.exists()


if __name__ == "__main__":
    with TemporaryDirectory(prefix="rice-desktop-") as temp:
        check(str(Path(sys.argv[1]).resolve()), Path(temp))
