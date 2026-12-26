#!/usr/bin/env python3
"""JSON bridge to cliphist. Never log clipboard contents."""

import argparse
import base64
from contextlib import ExitStack, contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import select
import socket
import subprocess
import sys

OK = {"ok": True}
CAPTURE_ACTIONS = ("capture-status", "capture-pause", "capture-resume", "capture-store", "capture-watch")
CAPTURE_MAX_BYTES = 5_000_000
CAPTURE_MAX_ITEMS = 750


@contextmanager
def capture_lock(path):
    with path.open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def wayland_socket(environment):
    return os.path.join(environment.get(b"XDG_RUNTIME_DIR", b""), environment.get(b"WAYLAND_DISPLAY", b"wayland-0"))


def legacy_watcher_running():
    socket = wayland_socket(os.environb)
    for process in Path("/proc").iterdir():
        if not process.name.isdecimal():
            continue
        try:
            if process.stat().st_uid != os.getuid():
                continue
            command, *arguments = (process / "cmdline").read_bytes().rstrip(b"\0").split(b"\0")
            if os.path.basename(command) != b"wl-paste" or arguments != [b"--watch", b"cliphist", b"store"]:
                continue
            environment = dict(item.split(b"=", 1) for item in (process / "environ").read_bytes().split(b"\0")
                               if item.startswith((b"WAYLAND_DISPLAY=", b"XDG_RUNTIME_DIR=")))
            if wayland_socket(environment) == socket:
                return True
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    return False


@contextmanager
def subscription():
    # wl-paste runs callbacks serially, including one for the current selection
    # (or nil). Never record that first event, even after a watcher restart.
    owner, callback = socket.socketpair()
    with owner, callback:
        owner.sendall(b"0")
        child = subprocess.Popen(["setpriv", "--pdeathsig", "TERM", "wl-paste", "--watch",
                                  "timeout", "--signal=KILL", "12s", sys.executable, "-S",
                                  str(Path(__file__).resolve()), "capture-store", "watch"],
                                 stdout=callback)
        callback.close()
        try:
            if not select.select([owner], [], [], 4)[0] or owner.recv(1) != b"1":
                raise OSError("clipboard watcher unavailable")
            yield owner
        finally:
            owner.close()
            child.kill()
            child.wait()


def watch_capture(state, address):
    paused = state / "paused"
    with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as server, ExitStack() as watch:
        address.unlink(missing_ok=True)
        server.bind(str(address))
        server.listen(4)
        try:
            owner = None if paused.exists() else watch.enter_context(subscription())
            while True:
                ready, _, _ = select.select([server, owner] if owner else [server], [], [])
                if owner in ready:
                    raise OSError("clipboard watcher stopped")
                conn, _ = server.accept()
                with conn:
                    conn.settimeout(1)
                    try:
                        action = conn.recv(32)
                        if action == b"capture-pause" and owner:
                            with capture_lock(state / "capture.lock"):
                                paused.touch(mode=0o600, exist_ok=True)
                                watch.close()
                                owner = None
                        elif action == b"capture-resume" and not owner:
                            try:
                                channel = watch.enter_context(subscription())
                                # A failed handshake or disconnected caller
                                # must leave the persistent pause in place.
                                with capture_lock(state / "capture.lock"):
                                    conn.sendall(b"ready")
                                    paused.unlink(missing_ok=True)
                                    owner = channel
                            except OSError:
                                watch.close()
                                continue
                        conn.sendall(b"active" if owner else b"paused")
                    except (BrokenPipeError, ConnectionResetError, TimeoutError):
                        continue
        finally:
            address.unlink(missing_ok=True)


def should_store():
    # Only the first callback can consume the token. EOF means a paused or
    # dead owner. An old callback must never join a later subscription.
    with socket.fromfd(1, socket.AF_UNIX, socket.SOCK_STREAM) as channel:
        try:
            token = channel.recv(1, socket.MSG_DONTWAIT)
        except BlockingIOError:
            return True
        if token == b"0":
            channel.sendall(b"1")
        return False


def capture(action, source):
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "rice-clipboard"
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    if not state.is_absolute() or not runtime.is_absolute():
        raise ValueError("Đường dẫn trạng thái clipboard không hợp lệ.")
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    address = runtime / "rice-clipboard.sock"
    if action == "capture-watch":
        with (runtime / "rice-clipboard-watcher.lock").open("a") as lock:
            with capture_lock(state / "capture.lock"):
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    return OK
                if legacy_watcher_running():
                    return OK
            return watch_capture(state, address)
    if action == "capture-store":
        with capture_lock(state / "capture.lock"):
            if source == "watch" and not should_store():
                return OK
            if (state / "paused").exists() or os.environ.get("CLIPBOARD_STATE", "data") != "data":
                return OK
            data = sys.stdin.buffer.read(CAPTURE_MAX_BYTES + 1)
            if source == "watch" and not should_store():
                return OK
            if len(data) <= CAPTURE_MAX_BYTES:
                subprocess.run(["cliphist", "-max-items", str(CAPTURE_MAX_ITEMS), "store"], input=data,
                               check=True, timeout=10)
        return OK
    if not legacy_watcher_running():
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as client:
                client.settimeout(5)
                client.connect(str(address))
                client.sendall(action.encode())
                reply = client.recv(32)
                if action == "capture-resume" and reply == b"ready":
                    reply = client.recv(32)
                if reply in (b"active", b"paused"):
                    return {"capture": reply.decode()}
        except (FileNotFoundError, ConnectionError, TimeoutError):
            pass
    return {"capture": "unavailable"}


def history(action, entry=""):
    result = subprocess.run(["cliphist", action], input=f"{entry}\t\n".encode() if entry else None,
                            capture_output=True, timeout=10)
    if action == "list" and result.stderr.strip() == b"opening db: please store something first":
        return b""
    result.check_returncode()
    return result.stdout


def paste(argument):
    address, _, expected = argument.partition("|")
    raw = expected.removeprefix("raw:") if expected.startswith("raw:") else ""
    if not raw and not (expected.isascii() and expected.isdecimal()):
        raise ValueError("Nội dung clipboard không xác định.")
    if not re.fullmatch(r"0x[0-9a-fA-F]+", address):
        raise ValueError("Không tìm thấy cửa sổ để dán. Nội dung đã được sao chép.")
    active = json.loads(subprocess.check_output(["hyprctl", "activewindow", "-j"], timeout=2))
    if active.get("address") != address:
        raise ValueError("Cửa sổ đích đã mất focus. Nội dung đã được sao chép.")
    expected_data = raw.encode() if raw else history("decode", expected)
    current = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, timeout=2, check=True).stdout
    if current != expected_data:
        raise ValueError("Nội dung clipboard đã thay đổi.")
    terminal = active["initialClass"].lower() in {"kitty", "alacritty", "foot", "ghostty", "org.wezfurlong.wezterm"}
    press, release = ("-M", "shift"), ("-m", "shift")
    subprocess.run(["wtype", "-M", "ctrl", *(press if terminal else ()), "-k", "v",
                    *(release if terminal else ()), "-m", "ctrl"], check=True, timeout=2)
    return OK


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("list", "preview", "thumbnail", "copy", "paste", "delete", "wipe", *CAPTURE_ACTIONS))
    parser.add_argument("entry", nargs="?", default="")
    arguments = parser.parse_args()
    action, entry = arguments.action, arguments.entry
    if action in CAPTURE_ACTIONS:
        return capture(action, entry)
    if action == "paste":
        return paste(entry)
    if action == "list":
        rows = history(action).decode("utf-8", errors="replace").splitlines()
        return {"entries": [{"id": key, "preview": text} for key, tab, text in (row.partition("\t") for row in rows)
                            if tab and key.isascii() and key.isdecimal()]}
    if action != "wipe" and (not entry.isascii() or not entry.isdecimal()):
        raise ValueError("ID clipboard không hợp lệ.")
    if action in {"wipe", "delete"}:
        history(action, entry if action == "delete" else "")
        return OK

    data = history("decode", entry)
    mime = subprocess.check_output(["file", "--mime-type", "--brief", "-"], input=data, stderr=subprocess.DEVNULL, timeout=10).decode().strip()
    reply = {"id": entry, "mime": mime}
    if action == "thumbnail":
        fmt = mime.removeprefix("image/")
        if fmt not in {"png", "jpeg", "webp", "gif", "bmp", "tiff"}:
            return {}
        png = subprocess.check_output(["magick", "-limit", "thread", "1", "-limit", "memory", "64MiB",
                                       "-limit", "map", "64MiB", "-limit", "disk", "0", f"{fmt}:-[0]",
                                       "-auto-orient", "-thumbnail", "256x256", "-strip", "png:-"],
                                      input=data, stderr=subprocess.DEVNULL, timeout=3)
        return {"source": "data:image/png;base64," + base64.b64encode(png).decode()}
    if action == "copy":
        if mime.startswith("text/") or mime == "application/json":
            mime = "text/plain;charset=utf-8"
        # wl-copy's child keeps the selection after this command returns.
        subprocess.run(["wl-copy", "--type", mime], input=data, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=True, timeout=10)
        return OK
    if mime.startswith("image/"):
        return dict(reply, kind="image", source=f"data:{mime};base64," + base64.b64encode(data).decode())
    try:
        text = data.decode()
    except UnicodeDecodeError:
        text = "\0"
    if "\0" in text:
        return dict(reply, kind="binary", text=f"{len(data)} byte · {mime}")
    # shortcut: previews stop at 20,000 characters. Add paging if longer previews are needed.
    return dict(reply, kind="text", text=text[:20000], truncated=len(text) > 20000)


if __name__ == "__main__":
    try:
        result = main()
        if not (len(sys.argv) > 1 and sys.argv[1] in ("capture-watch", "capture-store")):
            print(json.dumps(result, ensure_ascii=False))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        if sys.argv[1:2] == ["capture-store"]:
            raise SystemExit(1)
        print(json.dumps({"error": str(error) if isinstance(error, ValueError) else "Không thể thực hiện thao tác clipboard."},
                         ensure_ascii=False))
        raise SystemExit(1)
