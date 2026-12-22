"""Send confirmed capture receipts and revalidate local capture actions."""
import base64
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tempfile
import uuid

from local_file_policy import allowed, file_exclusions, file_identity, file_target, file_version


FIELDS = {"captureId", "kind", "path", "originPath", "identity", "monitor", "status"}
SUFFIXES = {"screenshot": ".png", "recording": ".mkv"}
PIN_BYTES = 8 * 1024 * 1024
EDIT_BYTES = 64 * 1024 * 1024
UNAVAILABLE = "Capture file is unavailable or has changed."


class CaptureError(ValueError):
    pass


def within_limit(text):
    return len(text.encode("utf-16-le")) <= 8192


def validate_receipt(receipt):
    if (set(receipt) != FIELDS or not within_limit(json.dumps(receipt, ensure_ascii=False, separators=(",", ":")))
            or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", receipt["captureId"])
            or receipt["kind"] not in SUFFIXES):
        raise ValueError("Invalid capture receipt")
    monitor = receipt["monitor"]
    if monitor is not None and (not monitor or len(monitor) > 128 or not monitor.isprintable()):
        raise ValueError("Invalid capture monitor")
    if receipt["status"] == "success":
        if (not receipt["path"].startswith("/")
                or (receipt["originPath"] is not None and not receipt["originPath"].startswith("/"))
                or not re.fullmatch(r"[0-9]+:[0-9]+", receipt["identity"])):
            raise ValueError("Invalid capture file")
    elif (receipt["status"] != "failed" or receipt["kind"] != "recording"
          or any(receipt[key] is not None for key in ("path", "originPath", "identity"))):
        raise ValueError("Invalid capture status")


def validated_target(row, exclusions, require_version=False):
    path, info = file_target(row, exclusions)
    if (str(path) != row["path"] or path.suffix.lower() != SUFFIXES[row["kind"]]
            or not stat.S_ISREG(info.st_mode) or info.st_size <= 0
            or (require_version and row.get("fileVersion") != file_version(info))):
        raise FileNotFoundError
    return path, info


@contextmanager
def open_png(path, maximum, version=None):
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    with os.fdopen(os.open(path, flags), "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or (version is not None and file_version(info) != version):
            raise FileNotFoundError
        if info.st_size > maximum:
            raise CaptureError("Capture image exceeds the size limit.")
        header = stream.read(24)
        if not header.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR") or len(header) != 24:
            raise CaptureError("Capture image is not a PNG.")
        width, height = struct.unpack(">II", header[16:])
        if not (0 < width <= 8192 and 0 < height <= 8192 and width * height <= 16_777_216):
            raise CaptureError("Capture image exceeds the dimensions limit.")
        stream.seek(0)
        yield stream, info.st_size
        if file_version(os.fstat(stream.fileno())) != file_version(info):
            raise FileNotFoundError


def copy_png(source, destination, version=None):
    with open_png(source, EDIT_BYTES, version) as (stream, size):
        remaining = size
        while remaining > 0:
            chunk = stream.read(min(remaining, 256 * 1024))
            if not chunk:
                raise FileNotFoundError
            destination.write(chunk)
            remaining -= len(chunk)


def stop_on_term(_signum, _frame):
    raise InterruptedError


def edit_copy(path, row, exclusions):
    editor = shutil.which("satty")
    if editor is None:
        raise CaptureError("Satty is unavailable.")
    os.umask(0o077)
    signal.signal(signal.SIGTERM, stop_on_term)
    with tempfile.TemporaryDirectory(prefix="rice-capture-edit-", dir=os.environ["XDG_RUNTIME_DIR"]) as temporary:
        scratch = Path(temporary)
        source, output = scratch / "source.png", scratch / "edited.png"
        with source.open("xb") as destination:
            copy_png(path, destination, row["fileVersion"])
        validated_target(row, exclusions, require_version=True)

        config = scratch / "satty.toml"
        config.write_text("[general]\n", encoding="utf-8")
        child = subprocess.Popen([editor, "--config", str(config), "--filename", str(source),
                                  "--output-filename", str(output).replace("%", "%%"),
                                  "--copy-command", "true", "--actions-on-enter", "save-to-file,exit",
                                  "--actions-on-escape", "exit"],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            if child.wait() != 0:
                raise CaptureError("Satty could not edit the capture copy.")
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()

        if not output.exists():
            return {"ok": True}
        parent = allowed(path.parent, exclusions)
        if parent != path.parent:
            raise FileNotFoundError
        fd, staged = tempfile.mkstemp(prefix=".rice-capture-edit-", dir=parent)
        edited = parent / f"{path.stem[:48]}-edited-{uuid.uuid4().hex[:8]}.png"
        try:
            with os.fdopen(fd, "wb") as destination:
                copy_png(output, destination)
            os.link(staged, edited)
        finally:
            os.unlink(staged)
    return {"ok": True, "path": str(edited)}


def work(operation, row, exclusions):
    if operation == "ingest":
        validate_receipt(row)
        if row["status"] == "failed":
            return {"ok": True, "row": row}
    elif operation not in {"check", "pin", "edit"} or row["status"] != "success":
        raise ValueError("Unknown capture action")
    path, info = validated_target(row, exclusions, require_version=operation != "ingest")
    if operation == "ingest":
        return {"ok": True, "row": dict(row, name=path.name, fileVersion=file_version(info))}
    if operation == "check":
        return {"ok": True}
    if row["kind"] != "screenshot":
        raise ValueError("Action requires a screenshot")
    if operation == "edit":
        return edit_copy(path, row, exclusions)
    with open_png(path, PIN_BYTES, row["fileVersion"]) as (stream, size):
        image = stream.read(size)
    validated_target(row, exclusions, require_version=True)
    return {"ok": True, "image": base64.b64encode(image).decode("ascii")}


def emit(kind, filename, capture_id="", monitor="", status="success"):
    receipt = dict(captureId=capture_id or uuid.uuid4().hex, kind=kind,
                   path=None, originPath=None, identity=None, monitor=monitor or None, status=status)
    if status == "success":
        try:
            origin = Path(filename)
            path = allowed(origin, ())
            if path is None or origin.is_symlink():
                raise FileNotFoundError
            receipt.update(path=str(path), originPath=str(origin) if origin != path else None,
                           identity=file_identity(path.stat()))
            validated_target(receipt, ())
        except (OSError, ValueError):
            if kind != "recording":
                return
            receipt.update(path=None, originPath=None, identity=None, status="failed")
    validate_receipt(receipt)
    payload = json.dumps(receipt, ensure_ascii=False, separators=(",", ":"))
    pid = subprocess.check_output(["systemctl", "--user", "show", "--property=MainPID", "--value",
                                   "rice-shell.service"], text=True, timeout=0.5).strip()
    if re.fullmatch(r"[1-9][0-9]*", pid):
        ipc = shutil.which("qs") or shutil.which("quickshell")
        if ipc:
            subprocess.run([ipc, "ipc", "--pid", pid, "call", "rice", "captureResult", payload],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=0.5, check=True)


def main():
    if sys.argv[1] == "emit":
        try:
            emit(*sys.argv[2:])
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
        return
    try:
        request = json.loads(sys.stdin.buffer.readline(512 * 1024))
        result = work(request["operation"], request["row"], file_exclusions(request["exclusions"]))
    except CaptureError as error:
        result = {"ok": False, "error": str(error)}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        result = {"ok": False, "error": UNAVAILABLE}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
