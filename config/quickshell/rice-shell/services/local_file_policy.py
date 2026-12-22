"""Shared local-file eligibility and identity policy for Rice Shell."""
import os
import re
import shutil
import stat
from contextlib import suppress
from pathlib import Path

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


def file_exclusions(values):
    exclusions = {
        Path(os.path.abspath(Path(item).expanduser())) for item in values[:64]
        if isinstance(item, str) and item.startswith(("/", "~/")) and len(item) < 1024
    }
    for path in tuple(exclusions):
        with suppress(OSError, RuntimeError):
            exclusions.add(path.resolve())
    return exclusions


def file_version(info):
    return f"{file_identity(info)}:{info.st_size}:{info.st_mtime_ns}:{info.st_ctime_ns}"
