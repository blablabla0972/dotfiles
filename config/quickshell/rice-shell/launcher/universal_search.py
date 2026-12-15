#!/usr/bin/env python3
"""Local-only search and preview for the Rice Launcher."""
import base64
import json
import mimetypes
import os
import re
import resource
import select
import time
import shutil
import signal
import stat
import subprocess
import sys
import unicodedata
import xml.etree.ElementTree as ET
from codecs import utf_8_decode
from contextlib import closing, suppress
from functools import lru_cache
from itertools import islice
from pathlib import Path
from platform import freedesktop_os_release
from tempfile import TemporaryFile
from urllib.parse import unquote, urlsplit

HOME = Path.home().resolve()
ALLOWED_ROOTS = (HOME, Path("/mnt"), Path("/media"), Path("/run/media") / HOME.name)
HIDDEN_PATH = re.compile(
    r"(?:^|/)\.|(?:^|[/_.\- ])(?:credentials?|secrets?|passwords?|passkeys?|tokens?|private[-_ ]?keys?|"
    r"api[-_ ]?keys?|id[-_]?(?:rsa|ed25519|ecdsa|dsa)|keyrings?)(?:$|[/_.\- ])"
    r"|\.(?:pem|p12|pfx|kdbx|key|jks|keystore|gpg|age)(?:$|/)", re.I)
SECRET_TEXT = re.compile(
    r"-----BEGIN [^-\n]{0,40}PRIVATE KEY-----|\b(?:gh[pousr]_[\w]{12,}|github_pat_[\w]{12,}|"
    r"AKIA[A-Z0-9]{16}|sk-[\w-]{16,}|xox[baprs]-[\w-]{10,}|eyJ[\w-]+\.eyJ[\w-]+\.[\w-]+)\b"
    r"|\b(?:password|passwd|client[_ -]?secret|api[_ -]?key|access[_ -]?token|authorization)\s*[:=]"
    r"|\bBearer\s+[\w.\-]{8,}", re.I)
TEXT_LIMIT = 16384
TEXT_SUFFIXES = {".txt", ".md", ".log", ".json", ".js", ".ts", ".qml", ".py", ".sh", ".c",
                 ".h", ".cpp", ".rs", ".lua", ".toml", ".yaml", ".yml", ".xml", ".html", ".css", ".csv"}
TEXT_EDITOR = shutil.which("gnome-text-editor")
CATEGORY_DIRS = ("Documents", "Download", "Downloads", "Desktop", "Projects", "Pictures",
                 "Music", "Videos", "Public", "Templates")

def normalize(text):
    if text.isascii():
        return text.lower()
    return "".join(char for char in unicodedata.normalize("NFD", text.casefold().replace("đ", "d"))
                   if not unicodedata.combining(char))

def command(args, limit=.7):
    try:
        done = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=limit)
        return done.stdout, done.returncode
    except subprocess.TimeoutExpired as error:
        return error.stdout or b"", -1

def allowed(path, exclusions, strict=True):
    if not path.is_absolute() or re.search(r"[\x00-\x1f]", str(path)):
        return None
    try:
        lexical = Path(os.path.normpath(path))
        if HIDDEN_PATH.search(str(lexical)):
            return None
        real = lexical.resolve(strict=strict)
        if not any(real.is_relative_to(root) for root in ALLOWED_ROOTS):
            return None
        if real != lexical and HIDDEN_PATH.search(str(real)):
            return None
        blocked = any(real.is_relative_to(p) or (real != lexical and lexical.is_relative_to(p)) for p in exclusions)
        return None if blocked else real
    except (RuntimeError, OSError, ValueError):
        return None

def file_identity(info):
    return f"{info.st_dev}:{info.st_ino}"


def read_regular(path, maximum, flags=0, identity=None):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK | flags), "rb") as stream:
        info = os.fstat(stream.fileno())
        if stat.S_ISREG(info.st_mode) and (identity is None or identity == file_identity(info)):
            return stream.read(maximum)
        return None


def file_row(path, kind, exclusions):
    real = allowed(path, exclusions)
    if not real:
        return None
    try:
        info = real.stat()
    except OSError:
        return None
    folder = stat.S_ISDIR(info.st_mode)
    if not folder and not stat.S_ISREG(info.st_mode):
        return None
    if (kind == "folders" and not folder) or (kind in {"recent", "files"} and folder):
        return None
    return {"kind": "folders" if folder else kind if kind == "recent" else "files", "path": str(real),
            "originPath": str(path) if path != real else None, "identity": file_identity(info),
            "name": path.name or "/", "comment": str(path.parent), "directory": folder,
            "editor": TEXT_EDITOR if not folder and path.suffix.lower() in TEXT_SUFFIXES else None}

def file_rows(paths, kind, exclusions):
    for path in paths:
        row = file_row(path, kind, exclusions)
        if row:
            yield row["path"], row


def xdg_dirs(exclusions):
    names = [HOME / name for name in CATEGORY_DIRS]
    path = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "user-dirs.dirs"
    with suppress(OSError, UnicodeError):
        for match in re.finditer(r'^XDG_\w+_DIR="([^"\n]+)"$', path.read_text()[:16384], re.M):
            names.append(Path(match[1].replace("$HOME", str(HOME))))
    roots = dict.fromkeys(allowed(name, exclusions) for name in names)
    return [p for p in roots if p and p != HOME and p.is_dir()]

def fd_pattern(term):
    vietnamese = {"a": "aàáảãạăằắẳẵặâầấẩẫậ", "e": "eèéẻẽẹêềếểễệ", "i": "iìíỉĩị",
                  "o": "oòóỏõọôồốổỗộơờớởỡợ", "u": "uùúủũụưừứửữự", "y": "yỳýỷỹỵ", "d": "dđ"}
    escaped = (f"[{vietnamese[c]}]\\p{{M}}*" if c in vietnamese else re.escape(c) for c in term)
    return "".join(escaped)

def result_paths(args, timeout):
    # Count only usable matches. Stream NUL-delimited records so an ignored
    # subtree cannot consume a provider quota or force an unbounded capture.
    deadline = time.monotonic() + timeout
    with subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        try:
            pending = b""
            while (left := deadline - time.monotonic()) > 0:
                if not select.select([proc.stdout], [], [], left)[0]:
                    break
                chunk = os.read(proc.stdout.fileno(), 65536)
                if not chunk:
                    break
                *records, pending = (pending + chunk).split(b"\0")
                if len(pending) > 65536:
                    break
                for raw in records:
                    if raw:
                        yield Path(os.fsdecode(raw))
        finally:
            if proc.poll() is None:
                proc.kill()

def home_may_match(term):
    # A negative check is enough to skip fd; positive entries still honor its ignore rules.
    try:
        with os.scandir(HOME) as children:
            return any(count == 256 or (not child.name.startswith(".") and term in normalize(child.path))
                       for count, child in enumerate(children))
    except OSError:
        return True


def find_files(query, terms, kind, exclusions, explicit):
    if not terms or len(query) > 160:
        return []
    roots = xdg_dirs(exclusions)
    rows = {}

    if shutil.which("plocate") and all(len(term) >= 3 for term in terms):
        prefix = os.path.commonpath((HOME, *roots)).rstrip("/")
        scope = [prefix + "/*"] if prefix and not any(char in prefix for char in "*?[\\") else []
        indexed = result_paths(["plocate", "-i", "-0", "--", *scope, *terms], .25)
        with closing(indexed):
            eligible = (path for path in indexed if not any(path.is_relative_to(skip) for skip in exclusions)
                        and (path.parent == HOME or any(path.is_relative_to(root) for root in roots)))
            rows.update(islice(file_rows(eligible, kind, exclusions), 100))
    if shutil.which("fd") and (explicit or len(query) >= 3):
        # The index can miss new and accent-normalized names.
        anchor = max(terms, key=len)
        pattern = fd_pattern(anchor)
        flags = ["fd", "-i", "-0", "-j", "4",
                 "--exclude", "node_modules", "--exclude", "vendor", "--exclude", "target"]
        flags += {"files": ["-t", "f"], "folders": ["-t", "d"]}.get(kind, [])
        if "/" in query or " " in query:
            flags.append("--full-path")
        scopes = [(roots, "7" if explicit else "4")]
        if home_may_match(anchor):
            scopes.append(([HOME], "1"))
        for search_roots, depth in scopes:
            if not search_roots:
                continue
            paths = result_paths([*flags, "--max-depth", depth, "--", pattern, *map(str, search_roots)], .45)
            normalized = ((path, normalize(str(path))) for path in paths)
            eligible = (path for path, name in normalized if all(term in name for term in terms)
                        and not any(path.is_relative_to(skip) for skip in exclusions))
            with closing(paths):
                live = dict(islice(file_rows(eligible, kind, exclusions), 100))
            rows = {**live, **rows}
    return list(rows.values())[:100]

def navigate(query, exclusions):
    path = HOME / os.path.expanduser(query)
    if not allowed(path, exclusions, strict=False):
        return []
    safe_folder = allowed(path if query.endswith("/") else path.parent, exclusions)
    selected = file_row(path, "path", exclusions)
    rows = [selected] if selected else []
    if not safe_folder or not safe_folder.is_dir():
        return rows
    needle = normalize(path.name) if not query.endswith("/") else ""
    with suppress(OSError), os.scandir(safe_folder) as items:
        paths = (Path(child.path) for child in islice(items, 3000) if normalize(child.name).startswith(needle))
        skip = selected["path"] if selected else None
        matches = (row for path, row in file_rows(paths, "path", exclusions) if path != skip)
        rows.extend(islice(matches, 72 - len(rows)))
    return rows

@lru_cache(maxsize=1)
def recent_bookmarks(data, version):
    encoded = read_regular(data, 2_000_001)
    if encoded is None or len(encoded) > 2_000_000:
        return ()
    bookmarks = ET.fromstring(encoded).findall("bookmark")
    bookmarks.sort(key=lambda item: item.get("visited", item.get("modified", "")), reverse=True)
    paths = []
    for item in bookmarks:
        if item.find(".//{http://www.freedesktop.org/standards/desktop-bookmarks}private") is not None:
            continue
        url = urlsplit(item.get("href", ""))
        if url.scheme == "file" and url.netloc in ("", "localhost"):
            path = Path(unquote(url.path))
            paths.append((path, normalize(str(path))))
    return tuple(paths)


def recent(exclusions, terms):
    data = Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share")) / "recently-used.xbel"
    try:
        info = data.stat()
    except FileNotFoundError:
        return []
    if not stat.S_ISREG(info.st_mode) or info.st_size > 2_000_000:
        return []
    version = info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns
    paths = (path for path, name in recent_bookmarks(data, version) if all(term in name for term in terms))
    rows = {}
    for path, row in file_rows(paths, "recent", exclusions):
        rows.setdefault(path, row)
        if len(rows) >= 90:
            break
    return list(rows.values())


def listed_rows(kind, term):
    process = kind == "process"
    args = ["ps", "-u", str(os.getuid()), "-o", "pid=,comm="] if process else ["pacman", "-Q"]
    data, _ = command(args)
    for line in data.decode(errors="replace").splitlines():
        fields = line.strip().split(maxsplit=1) if process else line.split(" ", 1)
        if len(fields) != 2 or not all(fields):
            continue
        key, value = fields
        name, detail = (value, f"PID {key}") if process else (key, value)
        if term in normalize(name) or (process and term in key):
            yield {"kind": kind, "key": key, "name": name, "comment": detail}


def file_target(request, exclusions):
    origin = request.get("originPath")
    path = allowed(Path(origin or request["path"]), exclusions)
    if path is None or (origin and path != Path(request["path"])):
        raise FileNotFoundError
    info = path.stat()
    identity = request.get("identity")
    if (identity and identity != file_identity(info)) or not (stat.S_ISREG(info.st_mode) or stat.S_ISDIR(info.st_mode)):
        raise FileNotFoundError
    return path, info


def clipboard_text(path, info):
    if (path.suffix.lower() not in TEXT_SUFFIXES or info.st_size > TEXT_LIMIT
            or not stat.S_ISREG(info.st_mode)):
        return None
    with suppress(OSError, UnicodeError):
        raw = read_regular(path, TEXT_LIMIT + 1, os.O_NOFOLLOW, file_identity(info))
        if raw and len(raw) <= TEXT_LIMIT and not re.search(rb"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", raw):
            if not SECRET_TEXT.search(raw.decode("utf-8")):
                return raw
    return None


def terminal_command(path):
    terminal = shutil.which(os.environ.get("TERMINAL", "").strip() or "alacritty")
    if not terminal:
        return []
    options = {
        "kitty": ["--directory", str(path)],
        "foot": ["--working-directory", str(path)],
        "alacritty": ["--working-directory", str(path)],
        "ghostty": [f"--working-directory={path}"],
        "wezterm": ["start", "--cwd", str(path)],
    }.get(Path(terminal).name)
    return [terminal, *options] if options else []


def associated_apps(path):
    with suppress(ImportError, ValueError):
        from gi.repository import Gio

        mime, _ = Gio.content_type_guess(path.name, None)
        return {app.get_id(): app for app in Gio.AppInfo.get_recommended_for_type(mime)[:16]
                if app.get_id() and app.should_show()}
    return {}


def file_action(request, exclusions):
    operation = request["fileAction"]
    try:
        path, info = file_target(request, exclusions)
        folder = stat.S_ISDIR(info.st_mode)
        parent = None if folder else allowed(path.parent, exclusions)
        terminal = terminal_command(path if folder else parent) if folder or parent else []
        opener = shutil.which("xdg-open")
        copier = shutil.which("wl-copy") if os.environ.get("WAYLAND_DISPLAY") else None
        editor = TEXT_EDITOR if not folder and path.suffix.lower() in TEXT_SUFFIXES else None
        if operation in {"probe", "open-with"}:
            apps = associated_apps(path) if not folder else {}
            if operation == "probe":
                actions = ["preview"] + (["browse"] if folder else [])
                if opener:
                    actions += ["open"] + (["open-parent"] if parent else [])
                if terminal:
                    actions.append("terminal")
                if editor:
                    actions.append("edit-text")
                if copier:
                    actions += ["copy-path", "copy-name", "copy-uri"]
                    if clipboard_text(path, info):
                        actions.append("copy-contents")
                return {"actions": actions, "applications": [{"id": key, "name": app.get_display_name()[:120]}
                                                              for key, app in apps.items()]}
            app = apps.get(request.get("application"))
            if app:
                from gi.repository import Gio, GLib

                with suppress(GLib.Error):
                    if app.launch([Gio.File.new_for_path(str(path))], None):
                        return {"ok": True}
        elif operation == "save-link":
            return {"ok": True}
        elif operation == "find" or operation == "browse" and folder:
            return {"ok": True, "browse": str(path).rstrip("/") + "/" if folder else str(path)}
        elif operation.startswith("copy-") and copier:
            values = {"copy-path": (str(path), "text/plain;charset=utf-8"),
                      "copy-name": (Path(request.get("originPath") or path).name or "/", "text/plain;charset=utf-8"),
                      "copy-uri": (path.as_uri() + "\r\n", "text/uri-list")}
            if operation == "copy-contents":
                data, mime = clipboard_text(path, info), "text/plain;charset=utf-8"
            else:
                text, mime = values.get(operation, ("", ""))
                data = text.encode("utf-8")
            if data:
                completed = subprocess.run([copier, "--type", mime], input=data, timeout=1,
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if completed.returncode == 0:
                    return {"ok": True, "copied": True}
        else:
            args = {"open": [opener, str(path)], "open-parent": [opener if parent else None, str(parent)],
                    "edit-text": [editor, str(path)], "terminal": terminal}.get(operation)
            if args and args[0]:
                subprocess.Popen(args, start_new_session=True, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return {"ok": True}
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        return {"error": "File unavailable or excluded"}
    return {"error": "This file action is unavailable"}


def preview(request, exclusions):
    kind = request["kind"]
    if kind == "system":
        kernel = os.uname()
        release = freedesktop_os_release().get("PRETTY_NAME", kernel.sysname)
        return {"text": f"{release}\n"
                        f"Kernel {kernel.release} · {kernel.machine}\nSession: {os.getenv('XDG_CURRENT_DESKTOP', 'Linux')}"}
    if kind == "packages":
        name = request["key"]
        if not re.fullmatch(r"[A-Za-z0-9@_.+][A-Za-z0-9@_.+\-]*", name):
            return {"error": "Invalid package"}
        data, code = command(["pacman", "-Qi", "--", name])
        return {"text": data[:TEXT_LIMIT].decode(errors="replace")} if not code else {"error": "Package unavailable"}
    try:
        path, info = file_target(request, exclusions)
    except OSError:
        return {"error": "File unavailable"}
    mime = "Folder" if stat.S_ISDIR(info.st_mode) else mimetypes.guess_type(path)[0] or "Unknown type"
    result = {"detail": f"{path}\n{mime} · {info.st_size:,} bytes"}
    if stat.S_ISDIR(info.st_mode):
        return result
    if mime == "application/pdf" and info.st_size <= 20_000_000 and shutil.which("pdftoppm"):
        args = ["pdftoppm", "-f", "1", "-l", "1", "-scale-to", "440", "-png", "-singlefile", str(path)]
    elif mime in {"image/png", "image/jpeg", "image/webp", "image/gif", "image/bmp"} and info.st_size <= 12_000_000 and shutil.which("magick"):
        args = ["magick", "-limit", "thread", "1", "-limit", "memory", "48MiB", "-limit", "map", "48MiB",
                "-limit", "disk", "0", str(path) + "[0]", "-auto-orient", "-thumbnail", "480x360>", "-strip", "png:-"]
    elif mime == "application/pdf" or mime.startswith("image/"):
        result["error"] = "Preview unavailable for this file size, type or renderer"
        return result
    else:
        raw = read_regular(path, TEXT_LIMIT + 1, os.O_NOFOLLOW, file_identity(info))
        if raw and b"\0" not in raw:
            truncated = len(raw) > TEXT_LIMIT
            with suppress(UnicodeDecodeError):
                text, _ = utf_8_decode(raw[:TEXT_LIMIT], "strict", not truncated)
                if text and not SECRET_TEXT.search(text):
                    result.update(text=text, truncated=truncated)
        return result
    png, status = command(args, 1.25)
    if not status and png.startswith(b"\x89PNG") and len(png) <= 650_000:
        result["image"] = "data:image/png;base64," + base64.b64encode(png).decode("ascii")
    else:
        result["error"] = "Preview timed out" if status == -1 else "Preview rendering failed"
    return result


def calculate(expression):
    if not isinstance(expression, str) or len(expression) > 512 or re.search(
            r"[\x00-\x1f\x7f\"'\x60;]|\b(?:command|plot|load|export|function)\b", expression, re.I):
        return {"error": "Unsupported expression"}
    args = ["qalc", "-defaults", "-set", "upxrates 0", "+u8",
            "-terse", "-time", "350", "--", expression]
    env = dict(os.environ, XDG_DATA_HOME="/dev/null", XDG_CONFIG_HOME="/dev/null", XDG_CACHE_HOME="/dev/null")
    limit = 8193
    try:
        with TemporaryFile() as output:
            # Apply the output limit in the child, leaving the search worker's limits intact.
            done = subprocess.run(args, stdout=output, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                                  env=env, timeout=1.2,
                                  preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_FSIZE, (limit, limit)))
            output.seek(0)
            data = output.read(limit)
    except (FileNotFoundError, PermissionError):
        return {"fallback": True}
    except subprocess.TimeoutExpired:
        return {"error": "Calculation timed out"}
    if len(data) == limit:
        return {"error": "Result is too long"}
    value = data.decode(errors="replace").strip()
    if done.returncode < 0 or done.returncode == 9:
        return {"error": "Calculation timed out"}
    if done.returncode or not value or re.fullmatch(
            r"(?:aborted|timed out|undefined|[+-]?(?:nan|inf(?:inity)?|\u221e))", value, re.I):
        return {"error": "Could not evaluate expression"}
    return {"value": value, "display": value.replace("\n", " ")}

def main(request):
    if "calculate" in request:
        return calculate(request["calculate"])
    exclusions = {
        Path(os.path.abspath(Path(item).expanduser())) for item in request.get("exclusions", [])[:64]
        if isinstance(item, str) and item.startswith(("/", "~/")) and len(item) < 1024
    }
    for path in tuple(exclusions):
        with suppress(OSError, RuntimeError):
            exclusions.add(path.resolve())
    if "fileAction" in request:
        return file_action(request, exclusions)
    if request.get("preview"):
        return preview(request, exclusions)
    query = request.get("query", "")[:256]
    term = normalize(query)
    terms = term.split()
    rows, errors = [], []
    for kind in request.get("sources", []):
        try:
            if kind in {"files", "folders", "documents"}:
                rows.extend(find_files(query, terms, kind, exclusions, request.get("explicit")))
            elif kind == "path":
                rows.extend(navigate(query, exclusions))
            elif kind == "recent":
                rows.extend(recent(exclusions, terms))
            elif kind in {"process", "packages"}:
                rows.extend(islice(listed_rows(kind, term), 80))
        except (OSError, ValueError, ET.ParseError):
            errors.append(kind)
    return {"rows": rows, "errors": errors}

if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(130))
    for line in iter(lambda: sys.stdin.readline(76000), ""):
        try:
            oversized = len(line) == 76000 and not line.endswith("\n")
            while len(line) == 76000 and not line.endswith("\n"):
                line = sys.stdin.readline(76000)
            if oversized:
                raise ValueError("Request too long")
            response = main(json.loads(line))
        except (AttributeError, OSError, ValueError, KeyError, TypeError):
            response = {"error": "Source unavailable"}
        print(json.dumps(response), flush=True)
        if "--stream" not in sys.argv:
            break
