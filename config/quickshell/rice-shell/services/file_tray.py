#!/usr/bin/env python3
"""Bounded local references. State writes never touch the referenced files."""
import fcntl
import hashlib
import json
import mimetypes
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import unquote, urlsplit

from local_file_policy import allowed, file_exclusions, file_identity, file_target, file_version, read_regular

ITEM_LIMIT = 128
PIN_LIMIT = 32
PATH_LIMIT = 4095
MESSAGE_LIMIT = 4 * 1024 * 1024
UNAVAILABLE = "File unavailable or excluded"


def path_text(value):
    return (isinstance(value, str) and value.startswith("/") and not value.startswith("//")
            and not re.search(r"[\x00-\x1f\ud800-\udfff]", value)
            and len(os.fsencode(value)) <= PATH_LIMIT)


def reference(path, origin, identity):
    if (not path_text(path) or (origin is not None and not path_text(origin))
            or not isinstance(identity, str) or not re.fullmatch(r"[0-9]{1,24}:[0-9]{1,24}", identity)):
        raise ValueError("Invalid reference")
    key = hashlib.sha256(os.fsencode(path) + b"\0" + identity.encode("ascii")).hexdigest()
    return {"id": key, "path": path, "originPath": origin, "identity": identity}


def deserialize(rows, limit):
    if not isinstance(rows, list) or len(rows) > limit:
        raise ValueError("Invalid references")
    clean = {}
    for row in rows:
        ref = reference(row["path"], row.get("originPath"), row["identity"])
        if row.get("id") != ref["id"] or ref["id"] in clean:
            raise ValueError("Invalid reference ID")
        clean[ref["id"]] = ref
    return clean


def target(ref, exclusions):
    path = ref["path"]
    return file_target({**ref, "originPath": ref["originPath"] or path}, exclusions)


def intake(value, exclusions):
    if isinstance(value, dict):
        ref = reference(value["path"], value.get("originPath"), value["identity"])
        _, info = target(ref, exclusions)
        if value.get("fileVersion") not in (None, file_version(info)):
            raise FileNotFoundError
        return ref
    if (not isinstance(value, str) or value[:5].lower() != "file:"
            or len(value) > PATH_LIMIT * 12 + 32
            or re.search(r"[\x00-\x1f]|%(?![a-fA-F0-9]{2})|[?#]", value)):
        raise ValueError("Invalid URL")
    parts = urlsplit(value)
    if parts.scheme != "file" or parts.netloc.lower() not in {"", "localhost"}:
        raise ValueError("Invalid URL")
    origin = unquote(parts.path, errors="strict")
    if not path_text(origin):
        raise ValueError("Invalid URL path")
    path = allowed(Path(origin), exclusions)
    if path is None:
        raise FileNotFoundError
    canonical = str(path)
    ref = reference(canonical, origin if origin != canonical else None, file_identity(path.stat()))
    target(ref, exclusions)
    return ref


def display(ref, pinned, exclusions):
    name = Path(ref["originPath"] or ref["path"]).name or "/"
    try:
        path, info = target(ref, exclusions)
    except (OSError, ValueError):
        return dict(ref, name=name, uri="", fileVersion="", pinned=pinned, available=False,
                    directory=False, icon="text-x-generic", kind="files")
    directory = stat.S_ISDIR(info.st_mode)
    mime = mimetypes.guess_type(path)[0] or ""
    icon = {"audio": "audio-x-generic", "video": "video-x-generic", "image": "image-x-generic",
            "application": "application-pdf" if mime == "application/pdf" else "text-x-generic"}.get(
                mime.partition("/")[0], "text-x-generic")
    return dict(ref, name=name, uri=path.as_uri(), fileVersion=file_version(info), pinned=pinned,
                available=True, directory=directory, size=None if directory else info.st_size, icon="folder" if directory else icon,
                kind="folders" if directory else "files")


def state_path():
    base = Path(os.environ.get("XDG_STATE_HOME", ""))
    return (base if base.is_absolute() else Path.home() / ".local/state") / "rice-file-tray/pinned.json"


def load_pins(path):
    try:
        data = read_regular(path, MESSAGE_LIMIT + 1, os.O_NOFOLLOW)
        if data is None or len(data) > MESSAGE_LIMIT:
            raise ValueError
        data = json.loads(data)
        if data["version"] != 1:
            raise ValueError
        return deserialize(data["pinned"], PIN_LIMIT), ""
    except FileNotFoundError:
        return {}, ""
    except (OSError, TypeError, ValueError, KeyError, AttributeError):
        return {}, "Pinned file tray data could not be read"


@contextmanager
def state_writer(path):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def save_pins(path, pinned):
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=".pinned-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump({"version": 1, "pinned": list(pinned.values())}, stream, ensure_ascii=False)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def file_action(operation, ref, exclusions):
    try:
        path, _ = target(ref, exclusions)
        if operation == "drag":
            return {"uri": path.as_uri()}, ""
        if operation == "copy-uri":
            copier = shutil.which("wl-copy")
            if copier and not subprocess.run(
                    [copier, "--type", "text/uri-list"], input=(path.as_uri() + "\r\n").encode(),
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1).returncode:
                return {}, ""
        else:
            destination = path if operation == "open" else allowed(path.parent, exclusions)
            opener = shutil.which("xdg-open")
            if opener and destination is not None:
                return {"command": [opener, str(destination)]}, ""
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return {}, UNAVAILABLE
    return {}, "This file action is unavailable"


def update(request, path):
    exclusions = file_exclusions(request.get("exclusions", []))
    pinned, error = load_pins(path)
    unpinned = deserialize(request.get("unpinned", []), ITEM_LIMIT)
    unpinned = {key: ref for key, ref in unpinned.items() if key not in pinned}
    unpinned = dict(list(unpinned.items())[:ITEM_LIMIT - len(pinned)])
    operation = request["operation"]
    original_pins = pinned.copy()
    extra = {}

    if operation == "add":
        urls = request["urls"]
        if not isinstance(urls, list):
            raise ValueError("Invalid file list")
        if len(urls) > ITEM_LIMIT:
            error = "File tray is limited to 128 references"
        for value in urls[:ITEM_LIMIT]:
            try:
                ref = intake(value, exclusions)
            except (OSError, ValueError, TypeError, KeyError):
                error = error or UNAVAILABLE
                continue
            key = ref["id"]
            if key in pinned:
                if ref["originPath"] and not pinned[key]["originPath"]:
                    pinned[key] = ref
            elif key in unpinned:
                if ref["originPath"] and not unpinned[key]["originPath"]:
                    unpinned[key] = ref
            elif len(pinned) + len(unpinned) < ITEM_LIMIT:
                unpinned[key] = ref
            else:
                error = "File tray is limited to 128 references"
    elif operation == "pin":
        key = request["id"]
        should_pin = request["pinned"]
        if not isinstance(should_pin, bool):
            raise ValueError("Invalid pin operation")
        if error:
            error = "Pinned data unreadable. Back up and repair pinned.json before pinning."
        elif should_pin and key in unpinned:
            if len(pinned) == PIN_LIMIT:
                error = "File tray is limited to 32 pinned references"
            else:
                pinned[key] = unpinned.pop(key)
        elif not should_pin and key in pinned:
            unpinned[key] = pinned.pop(key)
    elif operation == "remove":
        for key in request["ids"][:ITEM_LIMIT]:
            pinned.pop(key, None)
            unpinned.pop(key, None)
    elif operation == "clear":
        unpinned.clear()
    elif operation in {"open-reference", "reveal-reference"}:
        row = request["row"]
        if not isinstance(row, dict) or not row.get("fileVersion"):
            raise ValueError("Missing preview identity")
        ref = intake(row, exclusions)
        extra, error = file_action(operation.removesuffix("-reference"), ref, exclusions)
    elif operation in {"open", "reveal", "copy-uri", "drag"}:
        key = request["id"]
        ref = pinned.get(key) or unpinned.get(key)
        extra, action_error = file_action(operation, ref, exclusions) if ref else ({}, UNAVAILABLE)
        error = action_error or error
    elif operation != "refresh":
        raise ValueError("Unknown operation")

    if pinned != original_pins:
        save_pins(path, pinned)
    items = [display(ref, True, exclusions) for ref in pinned.values()]
    items.extend(display(ref, False, exclusions) for ref in unpinned.values())
    return dict(extra, items=items, unpinned=list(unpinned.values()), error=error)


def main(request):
    path = state_path()
    if request["operation"] in {"add", "pin", "remove"}:
        with state_writer(path):
            return update(request, path)
    return update(request, path)


if __name__ == "__main__":
    for line in iter(lambda: sys.stdin.buffer.readline(MESSAGE_LIMIT + 1), b""):
        revision = None
        try:
            if len(line) > MESSAGE_LIMIT:
                while not line.endswith(b"\n") and line:
                    line = sys.stdin.buffer.readline(MESSAGE_LIMIT + 1)
                raise ValueError("Request too long")
            request = json.loads(line)
            revision = request["revision"]
            if type(revision) is not int or not 0 < revision < 2**53:
                raise ValueError("Invalid revision")
            response = main(request)
        except (AttributeError, OSError, UnicodeError, ValueError, KeyError, TypeError):
            response = {"error": "File tray request failed"}
        print(json.dumps(dict(response, revision=revision), ensure_ascii=False), flush=True)
        if "--once" in sys.argv:
            break
