#!/usr/bin/env python3
"""JSON bridge to cliphist. Never log clipboard contents."""

import argparse
import base64
import json
import re
import subprocess

OK = {"ok": True}


def history(action, entry=""):
    result = subprocess.run(["cliphist", action], input=f"{entry}\t\n".encode() if entry else None,
                            capture_output=True, timeout=10)
    if action == "list" and result.stderr.strip() == b"opening db: please store something first":
        return b""
    result.check_returncode()
    return result.stdout


def paste(address):
    if not re.fullmatch(r"0x[0-9a-fA-F]+", address):
        raise ValueError("Không tìm thấy cửa sổ để dán. Nội dung đã được sao chép.")
    active = json.loads(subprocess.check_output(["hyprctl", "activewindow", "-j"], timeout=2))
    if active.get("address") != address:
        raise ValueError("Cửa sổ đích đã mất focus. Nội dung đã được sao chép.")
    terminal = active["initialClass"].lower() in {"kitty", "alacritty", "foot", "ghostty", "org.wezfurlong.wezterm"}
    press, release = ("-M", "shift"), ("-m", "shift")
    subprocess.run(["wtype", "-M", "ctrl", *(press if terminal else ()), "-k", "v",
                    *(release if terminal else ()), "-m", "ctrl"], check=True, timeout=2)
    return OK


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("list", "preview", "thumbnail", "copy", "paste", "delete", "wipe"))
    parser.add_argument("entry", nargs="?", default="")
    arguments = parser.parse_args()
    action, entry = arguments.action, arguments.entry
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
        print(json.dumps(main(), ensure_ascii=False))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"error": str(error) if isinstance(error, ValueError) else "Không thể thực hiện thao tác clipboard."},
                         ensure_ascii=False))
        raise SystemExit(1)
