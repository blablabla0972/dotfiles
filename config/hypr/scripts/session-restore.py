#!/usr/bin/env python3
"""One-shot Hyprland capture and login restore. Never persist command lines."""

from collections import defaultdict
from contextlib import contextmanager
from dataclasses import dataclass, replace
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import select
import shlex
import shutil
import socket
import stat
import subprocess
import tempfile
import time
from urllib.parse import quote, unquote


@dataclass(frozen=True)
class Window:
    app: str
    title_hash: int
    workspace: str
    monitor: str
    x: int
    y: int
    width: int
    height: int
    floating: int
    pinned: int
    fullscreen: int
    fullscreen_client: int
    cwd: str = ""
    active: bool = False
    screen: tuple = ()


def xdg(name, fallback):
    path = Path(os.environ.get(name, ""))
    return path if path.is_absolute() else Path.home() / fallback


def read_text(path, limit):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as handle:
        if not stat.S_ISREG(os.fstat(handle.fileno()).st_mode):
            raise ValueError("invalid file type")
        data = handle.read(limit + 1)
    if len(data) > limit:
        raise ValueError("file too large")
    return data.decode()


@contextmanager
def snapshot_lock(state, exclusive, nonblocking=False):
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = state.stat(follow_symlinks=False)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("unsafe snapshot directory")
    lock_path = state / "snapshot.lock"
    fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    try:
        lock_info = os.fstat(fd)
        if (not stat.S_ISREG(lock_info.st_mode) or lock_info.st_uid != os.getuid()
                or lock_info.st_mode & 0o077):
            raise ValueError("unsafe snapshot lock")
        flags = fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH
        if nonblocking:
            flags |= fcntl.LOCK_NB
        fcntl.flock(fd, flags)
        yield
    finally:
        os.close(fd)


LIMIT = 262144


def atomic_write(path, data):
    # Only under snapshot_lock. Never open the old destination for writing.
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".session-", delete=False) as handle:
        temp = Path(handle.name)
        try:
            handle.write(data.encode())
            handle.flush()
            os.fsync(handle.fileno())
            os.replace(temp, path)
            directory = os.open(path.parent, os.O_DIRECTORY | os.O_NOFOLLOW)
            try:
                os.fsync(directory)
            finally:
                os.close(directory)
        finally:
            temp.unlink(missing_ok=True)


def safe_directory(path):
    # UWSM/systemd can expand dollar and percent specifiers.
    try:
        p = Path(path)
        return (0 < len(path) <= 1024 and p.is_absolute() and not set("$%").intersection(path)
                and path.isprintable() and p.is_relative_to(Path.home()) and p.resolve(strict=True) == p
                and p.is_dir() and p.stat().st_uid == os.getuid())
    except (ValueError, OSError, RuntimeError):
        return False


def working_directory(pid, app):
    if app not in TERMINALS or pid <= 0:
        return ""
    proc = Path("/proc") / str(pid)
    try:
        if proc.stat().st_uid != os.getuid() or (proc / "exe").readlink().name != app:
            return ""
        children = read_text(proc / "task" / str(pid) / "children", 4096).split()
        shells = [Path("/proc") / child for child in children
                  if (Path("/proc") / child / "exe").readlink().name in
                  {"zsh", "bash", "fish", "sh", "nu", "dash", "elvish"}]
        if len(shells) == 1:
            cwd = str((shells[0] / "cwd").readlink())
            if safe_directory(cwd):
                return cwd
    except (OSError, ValueError):
        pass
    return ""


def digest(signature, payload):
    return hashlib.sha256((signature + "\n" + payload).encode()).hexdigest()


def seal(raw, signature):
    # The PID is transient. Never collect cmdline, shell history, URLs or document titles.
    lines = raw.rstrip("\n").split("\n")
    if (len(lines) < 3 or lines[0] != "rice-capture-v2\t" + signature
            or lines[-1] != "end\t" + str(len(lines) - 2)):
        raise ValueError("incomplete capture")
    rows = []
    for line in lines[1:-1]:
        if line.startswith("W\t"):
            line, pid = line.rsplit("\t", 1)
            directory = working_directory(int(pid), field(line.split("\t")[1]).casefold())
            line += "\t" + quote(directory)
        rows.append(line)
    payload = "\n".join(rows) + "\n"
    return f"rice-session-v2\t{signature}\t{digest(signature, payload)}\n" + payload


def valid_snapshot(raw):
    if len(raw.encode()) > LIMIT:
        raise ValueError("snapshot too large")
    monitors, windows = snapshot(raw, "")
    if not monitors or not windows:
        raise ValueError("empty session")
    return raw.partition("\n")[0].split("\t")[1], monitors, windows


def load_snapshot(state, current):
    for name in ("latest.tsv", "previous.tsv"):
        try:
            signature, monitors, windows = valid_snapshot(read_text(state / name, LIMIT))
        except (OSError, ValueError):
            continue
        return ([], []) if signature == current else (monitors, windows)
    return [], []


def save_locked(state, raw):
    signature, _, _ = valid_snapshot(raw)
    latest = state / "latest.tsv"
    try:
        old = read_text(latest, LIMIT)
        old_signature, _, _ = valid_snapshot(old)
    except (OSError, ValueError):
        pass
    else:
        # Pin the login source across subsequent checkpoints of this session.
        backup = state / "previous.tsv"
        try:
            valid_snapshot(read_text(backup, LIMIT))
        except (OSError, ValueError):
            atomic_write(backup, old)
        else:
            if old_signature != signature:
                atomic_write(backup, old)
        if old == raw:
            return
    atomic_write(latest, raw)


def capture_snapshot(raw):
    state = xdg("XDG_STATE_HOME", ".local/state") / "rice-session-restore"
    with snapshot_lock(state, True, True):
        save_locked(state, raw)


def enabled():
    try:
        prefs = xdg("XDG_CONFIG_HOME", ".config") / "rice-settings/preferences.json"
        data = json.loads(read_text(prefs, 65536))
        return data["version"] == 1 and data["ui"]["automaticSessionRestore"] is True
    except (OSError, ValueError, RecursionError, TypeError, KeyError):
        return False


def field(value):
    value = unquote(value, errors="strict")
    if not 0 < len(value) <= 256 or any(ord(c) < 32 for c in value):
        raise ValueError("invalid field")
    return value


def workspace(value):
    value = field(value)
    if not re.fullmatch(r"[1-9][0-9]{0,8}|(?:name|special):.{1,128}|special", value):
        raise ValueError("invalid workspace")
    return value


def snapshot(raw, current):
    lines = raw.split("\n")
    header, signature, *extra = lines[0].split("\t")
    v2 = header == "rice-session-v2"
    if (not re.fullmatch(r"[\w-]{1,180}", signature) or len(lines) > 530 or not raw.endswith("\n")
            or (v2 and extra != [digest(signature, raw.partition("\n")[2])])
            or (not v2 and (header != "rice-session-v1" or extra))):
        raise ValueError("invalid session header")
    monitors, windows, screens = [], [], {}
    if signature == current:
        return monitors, windows
    for line in lines[1:]:
        if not line:
            continue
        kind, *parts = line.split("\t")
        if kind == "M" and len(parts) == (7 if v2 else 4) and parts[2] in {"0", "1"}:
            name = field(parts[0])
            if name in screens:
                raise ValueError("duplicate monitor")
            screens[name] = ()
            if v2:
                width, height, fingerprint = map(int, parts[4:])
                if not (0 < width <= 65536 and 0 < height <= 65536 and 0 <= fingerprint <= 0xffffffff):
                    raise ValueError("bad display")
                screens[name] = (width, height, fingerprint)
            special = workspace(parts[3]) if parts[3] else ""
            if special and special != "special" and not special.startswith("special:"):
                raise ValueError("invalid special workspace")
            monitors.append((field(parts[0]), workspace(parts[1]), parts[2] == "1", special))
        elif kind == "W" and len(parts) == (14 if v2 else 12):
            app, title, ws, monitor, *values = parts[:12]
            screen = screens.get(field(monitor))
            if screen is None or (v2 and parts[12] not in ("0", "1")):
                raise ValueError("unknown display or focus")
            cwd = unquote(parts[13], errors="strict") if v2 else ""
            if cwd and (not cwd.startswith("/") or not cwd.isprintable() or len(cwd) > 1024):
                raise ValueError("invalid directory")
            x, y, w, h, floating, pinned, fs, fs_client = map(int, values)
            if (abs(x) > 65536 or abs(y) > 65536 or not 0 < w <= 65536 or not 0 < h <= 65536
                    or not 0 <= int(title) <= 0xffffffff or floating not in (0, 1) or pinned not in (0, 1)
                    or not 0 <= fs <= 3 or not 0 <= fs_client <= 3):
                raise ValueError("invalid window state")
            windows.append(Window(field(app).casefold(), int(title), workspace(ws), field(monitor),
                                  x, y, w, h, floating, pinned, fs, fs_client, cwd,
                                  v2 and parts[12] == "1", screen))
        else:
            raise ValueError("invalid session row")
    if sum(w.active for w in windows) > 1 or len(windows) > 512:
        raise ValueError("invalid window count")
    return monitors, windows


def command(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL, timeout=2)


def query(name):
    return json.loads(command("hyprctl", "-j", name))


def title_hash(value):
    number = 2166136261
    for byte in value.encode():
        number = ((number ^ byte) * 16777619) & 0xffffffff
    return number


def clients():
    live, ids = {}, set()
    rows = query("clients")
    if not isinstance(rows, list):
        raise ValueError("invalid clients reply")
    for w in rows:
        if w["mapped"] is False:
            continue
        if (w.get("mapped") is not True or not isinstance(w.get("initialClass"), str)
                or not isinstance(w.get("class"), str) or type(w.get("pid")) is not int
                or w["pid"] <= 0 or not isinstance(w.get("initialTitle"), str)):
            raise ValueError("ambiguous window identity")
        # Layer-shell helpers and compositor-owned placeholders can be mapped with
        # no class. They cannot be relaunched or matched to an application.
        if not app_class(w):
            continue
        address, stable = w.get("address"), w.get("stableId")
        if (not isinstance(address, str) or not isinstance(stable, str)
                or not re.fullmatch(r"0x[1-9a-f][0-9a-f]*", address)
                or not re.fullmatch(r"[0-9a-f]+", stable) or not int(stable, 16)
                or address in live or stable in ids):
            raise ValueError("ambiguous window identity")
        live[address] = w
        ids.add(stable)
    return live


def app_class(window):
    return (window["initialClass"] or window["class"]).casefold()


def identity(window):
    return window["stableId"], window["address"], window["pid"]


def matches(windows, live):
    available = set(live)
    found = {}
    # Occupancy only. Neither a title hash nor a class match proves ownership.
    for exact in (True, False):
        for i, window in enumerate(windows):
            if i in found:
                continue
            candidates = [
                address for address in available if window.app == app_class(live[address])
                and (not exact or window.title_hash == title_hash(live[address]["initialTitle"]))
            ]
            if candidates:
                label = window.workspace.removeprefix("name:")
                found[i] = min(candidates, key=lambda a: (live[a].get("workspace", {}).get("address") != label, a))
                available.remove(found[i])
    return found


def aliases(app):
    wm_class = app.get_startup_wm_class() or ""
    desktop = Path(app.get_filename()).stem
    executable = Path(app.get_executable() or "").name
    return [desktop.casefold(), wm_class.casefold(), executable.casefold()]


TERMINALS = {"alacritty", "foot"}
CHROMIUM = {"brave", "brave-browser", "brave-origin", "chromium", "google-chrome", "vivaldi"}


def by_app(windows):
    groups = defaultdict(list)
    for window in windows:
        groups[window.app].append(window)
    return groups


def launch_plan(windows, installed, autostart, existing):
    """Plan only the missing rows, after one-to-one occupancy matching."""
    seen = set()
    for app_class_, group in by_app(windows).items():
        if app_class_ not in installed:
            continue
        app = installed[app_class_]
        app_id = app.get_id()
        names = {app_class_, *aliases(app)} - {""}
        if not app_id or app_id in seen or names & autostart:
            continue
        exe = app.get_executable()
        executable = shutil.which(exe) if exe else None
        if not executable:
            continue
        try:
            tokens = shlex.split(app.get_commandline() or "")
        except ValueError:
            continue
        if (not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9.+_-]*\.desktop", app_id)
                or not tokens or app.get_boolean("Terminal")):
            continue
        # An installed desktop ID may itself be a command launcher.
        program = tokens[0]
        if Path(program).name == "env":
            program = next((t for t in tokens[1:] if not re.match(r"^[A-Za-z_]\w*=", t)), "")
            if not program or program.startswith("-"):
                continue
        if re.fullmatch(r"(?:ba|da|z|k|t?c|fi|a)?sh|nu|elvish|pwsh|python[\d.]*|node|perl|ruby|sudo|pkexec|systemctl|"
                        r"hyprctl|uwsm|env|xargs|nohup|systemd-run|xdg-open|tmux|busybox|lua[\d.]*",
                        Path(program).name) or any(t in {"-c", "-e", "--command", "--execute", "--eval",
                                                        "--command-line"} for t in tokens[1:]):
            continue
        multiple = app_class_ in TERMINALS
        if names & TERMINALS:
            # Only a plain standalone terminal, never a wrapper, server or IPC client.
            if (not multiple or names != {app_class_} or app_id.casefold() != app_class_ + ".desktop"
                    or exe not in {app_class_, "/usr/bin/" + app_class_}
                    or executable != "/usr/bin/" + app_class_ or tokens != [exe]
                    or app.get_boolean("DBusActivatable") or app.get_boolean("Terminal")):
                continue
        elif names & existing:
            continue
        seen.add(app_id)
        argv = ["uwsm", "app", "-t", "service", "--", executable if multiple else app_id]
        if Path(exe).name in CHROMIUM:
            # UWSM expands URL placeholders, so pass Chromium's native switch to a plain Exec.
            if tokens in ([exe], [exe, "%U"], [exe, "%u"]):
                argv = ["uwsm", "app", "-t", "service", "--", exe, "--restore-last-session"]
        count = len(group) if multiple else 1
        for window in group[:count]:
            if multiple and safe_directory(window.cwd):
                yield [*argv, "--working-directory", window.cwd]
            else:
                yield argv


def desktop_apps(needed):
    from gi.repository import Gio, GioUnix

    choices = defaultdict(list)
    for app in Gio.AppInfo.get_all():
        if not isinstance(app, GioUnix.DesktopAppInfo) or app.get_is_hidden():
            continue
        keys = needed.intersection(aliases(app))
        for key in keys:
            choices[key].append(app if len(keys) == 1 else None)
    installed = {}
    for key, apps in choices.items():
        if None in apps:
            continue
        # A reverse-DNS app ID can also be the StartupWMClass of a legacy launcher.
        if len(apps) > 1 and key.count(".") >= 2:
            apps = [a for a in apps if (a.get_id() or "").casefold() == key + ".desktop"]
        if len(apps) == 1:
            installed[key] = apps[0]
    return installed


def autostart():
    from gi.repository import GioUnix

    target = "xdg-desktop-autostart.target"
    services = command("systemctl", "--user", "show", target, "app-*@autostart.service",
                       "-p", "Id", "-p", "ActiveState", "-p", "SourcePath", "-p", "Job")
    automatic, ready = set(), False
    for service in services.strip().split("\n\n"):
        props = dict(line.split("=", 1) for line in service.splitlines())
        if props["Id"] == target:
            ready = props["ActiveState"] == "active"
        elif props["ActiveState"] in {"active", "activating"} or props["Job"]:
            app = GioUnix.DesktopAppInfo.new_from_filename(props["SourcePath"])
            if not app:
                raise ValueError("unidentified autostart service")
            automatic.update(aliases(app))
    return automatic if ready else None


def wait(events, deadline, *, allow_reload=False):
    ready, _, _ = select.select([events], [], [], max(0, deadline - time.monotonic()))
    if not ready:
        return False
    data = events.recv(65536)
    # A stream read can stop inside an event, including a monitor removal.
    while data and not data.endswith(b"\n") and len(data) < 65536:
        more = events.recv(65536 - len(data))
        if not more:
            break
        data += more
    if not data.endswith(b"\n"):
        raise ValueError("incomplete Hyprland event")
    for line in data.splitlines():
        event = line.partition(b">>")[0]
        if event in {b"monitorremoved", b"monitorremovedv2"} or (not allow_reload and event == b"configreloaded"):
            raise ValueError("Hyprland event stream changed")
    return True


def placement(saved, owned):
    # Recheck ownership in one Lua call. Never move a pre-existing workspace.
    if (owned["workspace"]["address"] == saved.workspace.removeprefix("name:")
            and not (saved.floating or saved.pinned or owned.get("floating"))):
        return
    target = json.dumps("address:" + owned["address"])
    origin = json.dumps(owned["workspace"]["address"], ensure_ascii=False)
    ws = json.dumps(saved.workspace, ensure_ascii=False)
    label = json.dumps(saved.workspace.removeprefix("name:"), ensure_ascii=False)
    mon = json.dumps(saved.monitor, ensure_ascii=False)
    app = json.dumps(saved.app, ensure_ascii=False)
    special = json.dumps(saved.workspace.startswith("special"))
    siblings = ",".join(f'["{sid}"]=true' for sid in owned.get("_siblings", ()))
    code = f'''local d, run = hl.dsp, hl.dispatch
        local w, dest = hl.get_window({target}), hl.get_workspace({ws})
        if w and w.mapped and (not not w.xwayland) == {json.dumps(owned["xwayland"])} and not w.group and not w.pinned
            and w.pid == {owned["pid"]} and w.stable_id == "{owned["stableId"]}"
            and w.initial_class:lower() == {app} and w.class:lower() == {app}
            and w.monitor and w.monitor.id == {owned["monitor"]}
            and w.workspace and w.workspace.addressable_name == {origin} then
            local siblings = {{{siblings}}}
            for _, other in ipairs(hl.get_windows()) do
                if other.pid == w.pid and other.stable_id ~= w.stable_id and not siblings[other.stable_id] then return end
            end
            if not dest then
                if ({special} and #hl.get_monitors() ~= 1) or not w.monitor.enabled
                    or w.monitor.is_mirror then return end
                local target = hl.get_monitor({mon})
                if not target or not target.enabled or target.is_mirror or not target.active_workspace
                    or target.active_workspace.has_fullscreen or target.active_special_workspace then return end
                if not run(d.window.move({{window=w, workspace={ws}, follow=false}})).ok then return end
                dest = w.workspace
                -- New workspaces inherit the focused monitor even with follow=false.
                -- Relocate only the workspace just created for this one owned window.
                if not {special} and dest and not dest.special and not dest.active
                    and dest.addressable_name == {label} and dest.monitor
                    and dest.monitor.name ~= {mon} and not dest.has_fullscreen
                    and dest.monitor.active_workspace and dest.monitor.active_workspace.id ~= dest.id then
                    local members = hl.get_workspace_windows(dest)
                    if #members ~= 1 or members[1].stable_id ~= w.stable_id then return end
                    if not run(d.workspace.move({{workspace=dest, monitor=target}})).ok then return end
                end
            end
            if not dest or dest.addressable_name ~= {label} or not dest.monitor or not dest.monitor.enabled
                or dest.monitor.name ~= {mon} or dest.monitor.is_mirror or dest.has_fullscreen then return end
            if w.workspace.addressable_name ~= dest.addressable_name then
                run(d.window.move({{window=w, workspace=dest, follow=false}}))
            end
            if not w.workspace or w.workspace.addressable_name ~= dest.addressable_name
                or not w.monitor or w.monitor.name ~= {mon} then return end
            run(d.window.float({{window=w, action="{'enable' if saved.floating else 'disable'}"}}))
            if {saved.floating} == 1 and {saved.fullscreen} == 0 then
                local m = dest.monitor
                local width, height = m.width / m.scale, m.height / m.scale
                if m.transform % 2 == 1 then width, height = height, width end
                run(d.window.resize({{window=w, x=math.min({saved.width}, width), y=math.min({saved.height}, height), relative=false}}))
                local s = w.size
                local r = m.reserved or {{left=0,top=0,right=0,bottom=0}}
                local x = math.max(r.left, math.min({saved.x}, width - r.right - s.x))
                local y = math.max(r.top, math.min({saved.y}, height - r.bottom - s.y))
                run(d.window.move({{window=w, x=m.x + x, y=m.y + y, relative=false}}))
            end
            if {saved.pinned} == 1 then run(d.window.pin({{window=w, action="enable"}})) end
        end'''
    if command("hyprctl", "eval", code).strip() != "ok":
        raise ValueError("placement failed")


def split_plan(saved):
    """Recover nested cuts from v1 rectangles. Indices refer to the Lua window array."""
    rects = {i: (w.x, w.y, w.x + w.width, w.y + w.height) for i, w in enumerate(saved, 1)}

    def bounds(ids, axis):
        return min(rects[i][axis] for i in ids), max(rects[i][axis + 2] for i in ids)

    def divide(ids):
        if len(ids) == 1:
            return ids[0], []
        for axis, direction in enumerate(("r", "d")):
            order = sorted(ids, key=lambda i: rects[i][axis])
            for cut in range(1, len(ids)):
                first, second = order[:cut], order[cut:]
                start, end = bounds(first, axis)
                if end > rects[second[0]][axis] or bounds(first, 1 - axis) != bounds(second, 1 - axis):
                    continue
                left, right = divide(first), divide(second)
                if left and right:
                    a, b = left[0], right[0]
                    return a, [(a, b, direction, end - start), *left[1], *right[1]]
        return None

    tree = divide(list(rects)) if 2 <= len(saved) <= 16 else None
    return tree[1] if tree else []


def tiled_groups(windows):
    groups = defaultdict(list)
    for w in windows:
        groups[w.workspace].append(w)
    for ws, group in groups.items():
        tiled = [w for w in group if not (w.floating or w.pinned or w.fullscreen or w.fullscreen_client)]
        if (ws.startswith("special") or len({w.monitor for w in tiled}) != 1
                or len(tiled) < 2):
            continue
        cuts = split_plan(tiled)
        if cuts:
            yield tiled, cuts


def layout_scripts(saved, cuts, owned):
    # Prefer the verified service-to-slot pairing, including terminals with different titles.
    label = saved[0].workspace.removeprefix("name:")
    saved_slots = set(saved)
    candidates = defaultdict(list)
    for w in owned:
        if w["workspace"]["address"] == label and (w.get("_slot") is None or w.get("_slot") in saved_slots):
            candidates[app_class(w)].append(w)
    for name, rows in by_app(saved).items():
        if len(candidates[name]) != len(rows):
            return None
        if all(any(w.get("_slot") is slot for w in candidates[name]) for slot in rows):
            candidates[name] = [next(w for w in candidates[name] if w.get("_slot") is slot) for slot in rows]
            continue
        if len(rows) > 1 and (name not in TERMINALS or len({w.title_hash for w in rows}) != 1
                              or len({w["initialTitle"] for w in candidates[name]}) != 1):
            return None
    items = []
    for w in saved:
        c = candidates[w.app].pop(0)
        items.append(f'{{"address:{c["address"]}", "{c["stableId"]}", {c["pid"]}, '
                     f'{json.dumps(w.app, ensure_ascii=False)}, {w.x}, {w.y}, {w.width}, {w.height}, '
                     f'{json.dumps(c["xwayland"])}}}')
    steps = [f'{{{a},{b},"{side}",{span}}}' for a, b, side, span in cuts]
    ignored = []
    for window in owned:
        slot = window.get("_slot")
        if (slot is not None and slot not in saved_slots
                and slot.workspace.removeprefix("name:") == label):
            ignored.append(f'[{json.dumps(window["stableId"])}]=true')
    probe = (f'local plan, cuts = {{{",".join(items)}}}, {{{",".join(steps)}}}\n'
             f'local ignored = {{{",".join(ignored)}}}\n'
             f'local label, output = {json.dumps(label, ensure_ascii=False)}, '
             f'{json.dumps(saved[0].monitor, ensure_ascii=False)}\n' + TILE_CHECK)
    return probe + DWINDLE, probe + 'return "mismatch"'


TILE_CHECK = '''
local ws, m, pivot = hl.get_active_workspace(), hl.get_active_monitor(), hl.get_active_window()
local ignored_count = 0
for _ in pairs(ignored) do ignored_count = ignored_count + 1 end
if not ws or not m or m.name ~= output or m.active_special_workspace
    or not m.enabled or m.is_mirror or ws.addressable_name ~= label or ws.special
    or ws.tiled_layout ~= "dwindle" or ws.has_fullscreen
    or ws.windows ~= #plan + ignored_count then return "guard-workspace" end
local tiles, original, active, owners = {}, {}, nil, {}
local function same(w, p)
    return w and w.mapped and not w.hidden and not w.group and not w.pinned and w.xwayland == p[9]
        and w.stable_id == p[2] and w.pid == p[3] and w.initial_class:lower() == p[4]
        and w.class:lower() == p[4] and w.workspace and w.workspace.addressable_name == label
        and w.monitor and w.monitor.name == output
end
local function box(w)
    local at, size = w.at, w.size
    return at.x - m.x, at.y - m.y, size.x, size.y
end
local function fits(w,p)
    local x,y,width,height = box(w)
    return math.abs(x-p[5]) <= 1 and math.abs(y-p[6]) <= 1
        and math.abs(width-p[7]) <= 1 and math.abs(height-p[8]) <= 1
end
local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
local sx, sy, ex, ey = x1, y1, x2, y2
local correct = true
for i, p in ipairs(plan) do
    local w = hl.get_window(p[1])
    if not same(w, p) or w.floating or w.fullscreen ~= 0 or w.fullscreen_client ~= 0 then return "guard-window" end
    owners[w.pid] = owners[w.pid] or {}
    owners[w.pid][p[2]] = true
    if pivot and w.stable_id == pivot.stable_id then active = i end
    tiles[i], original[i] = w, w
    local x,y,width,height = box(w)
    x1,y1,x2,y2 = math.min(x1,x),math.min(y1,y),math.max(x2,x+width),math.max(y2,y+height)
    sx,sy,ex,ey = math.min(sx,p[5]),math.min(sy,p[6]),math.max(ex,p[5]+p[7]),math.max(ey,p[6]+p[8])
    correct = correct and fits(w,p)
end
local tiled_count = 0
for _,w in ipairs(hl.get_windows()) do
    if w.mapped and w.workspace and w.workspace.addressable_name == label
        and not w.hidden and not w.group and not w.pinned and not w.floating
        and not ignored[w.stable_id] then tiled_count = tiled_count + 1 end
    if w.mapped and (owners[w.pid] or (w.workspace and w.workspace.addressable_name == label))
        and not (owners[w.pid] and owners[w.pid][w.stable_id]) and not ignored[w.stable_id] then return "guard-window" end
end
if tiled_count ~= #plan then return "guard-workspace" end
if correct then return "matched" end
'''


DWINDLE = '''
-- Only these two replies allow another attempt. No dispatcher has run yet.
if not pivot then return "wait-focus" end
if not active then return "guard-focus" end
if x1 ~= sx or y1 ~= sy or x2 ~= ex or y2 ~= ey then return "wait-area" end
local function option(key, expected)
    local value = hl.get_config("dwindle." .. key)
    return value == expected or value == (expected and 1 or 0)
end
if not option("use_active_for_splits", true) or not option("preserve_split", true)
    or not option("smart_resizing", true) or not option("permanent_direction_override", false) then return "guard-options" end

local d = hl.dsp
local function run(action)
    assert(hl.dispatch(action).ok)
end
local function swap(a,b)
    if a == b then return end
    run(d.window.swap({window=tiles[a], target=tiles[b]}))
    tiles[a], tiles[b] = tiles[b], tiles[a]
end
-- If only the occupants changed, keep the existing split tree.
local slots = {}
for i,p in ipairs(plan) do
    for _,w in ipairs(tiles) do
        if fits(w,p) then slots[i] = w; break end
    end
    if not slots[i] then slots = nil; break end
end
local pending = false
local function rebuild()
    -- Keep the focused window tiled. Each insertion splits its slot.
    for i,w in ipairs(tiles) do
        if i ~= active then run(d.window.float({window=w,action="enable"})) end
    end
    local slot = cuts[1][1]
    tiles[active], tiles[slot] = tiles[slot], tiles[active]
    for _,cut in ipairs(cuts) do
        local a,b,side,span = table.unpack(cut)
        assert(hl.get_active_window().stable_id == pivot.stable_id and ws.active and not m.active_special_workspace)
        swap(slot, a)
        slot = a
        pending = true
        run(d.layout("preselect " .. side))
        run(d.window.float({window=tiles[b],action="disable"}))
        assert(not tiles[b].floating)
        pending = false
        local dx = side == "r" and span - pivot.size.x or 0
        local dy = side == "d" and span - pivot.size.y or 0
        if dx ~= 0 or dy ~= 0 then run(d.window.resize({window=pivot,x=dx,y=dy,relative=true})) end
    end
end
local ok = pcall(function()
    if slots then tiles = slots else rebuild() end
    for i,w in ipairs(original) do
        for j,t in ipairs(tiles) do
            if w.stable_id == t.stable_id then swap(i,j); break end
        end
    end
    for i,w in ipairs(original) do assert(not w.floating and fits(w,plan[i])) end
end)
if not ok then
    if pending and ws.active then hl.dispatch(d.layout("preselect none")) end
    for i,w in ipairs(original) do
        if same(w,plan[i]) and w.floating then hl.dispatch(d.window.float({window=w,action="disable"})) end
    end
    error("dwindle restore interrupted")
end
return "applied"
'''


def restore_view(launched, focus, apply_fullscreen):
    """Apply state last. Never focus over a user's window or fullscreen over an unrelated tile."""
    targets = [w for w in launched if w.get("_slot")]
    if not targets:
        return
    plan = []
    for w in targets:
        saved = w["_slot"]
        label = json.dumps(saved.workspace.removeprefix("name:"), ensure_ascii=False)
        monitor = json.dumps(saved.monitor, ensure_ascii=False)
        plan.append(f'["{w["stableId"]}"]={{"address:{w["address"]}",{w["pid"]},{label},{monitor},'
                    f'{saved.fullscreen},{saved.fullscreen_client},{json.dumps(saved.active and focus)},'
                    f'{json.dumps(saved.app, ensure_ascii=False)},{json.dumps(w["xwayland"])}}}')
    code = "local plan={" + ",".join(plan) + f"}}\nlocal apply_fullscreen={str(apply_fullscreen).lower()}\n" + VIEW
    return command("hyprctl", "repl", code).strip()


VIEW = """
local touched, blocked, current = {}, {}, hl.get_active_window()
local safe = current and plan[current.stable_id] ~= nil
for _,w in ipairs(hl.get_windows()) do
    if w.mapped and w.workspace then
        local p = plan[w.stable_id]
        local label = w.workspace.addressable_name
        if p and w.pid == p[2] and hl.get_window(p[1]) == w and label == p[3]
            and w.initial_class:lower() == p[8] and w.class:lower() == p[8] and w.xwayland == p[9]
            and w.monitor and w.monitor.name == p[4] and not w.group and not w.hidden then
            touched[w.stable_id] = w
        else
            blocked[label] = true
            safe = false
        end
    end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if not w or blocked[p[3]] then return "guard-view" end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if not apply_fullscreen and (p[5] ~= 0 or p[6] ~= 0) then
        if w.fullscreen ~= 0 or w.fullscreen_client ~= 0 then
            if not hl.dispatch(hl.dsp.window.fullscreen_state({window=w,action="set",internal=0,client=0})).ok then
                return "guard-view"
            end
        end
        if not w.floating and not hl.dispatch(hl.dsp.window.float({window=w,action="enable"})).ok then
            return "guard-view"
        end
    elseif apply_fullscreen and (p[5] ~= 0 or p[6] ~= 0) and not w.workspace.has_fullscreen and not w.pinned then
        if w.floating and not hl.dispatch(hl.dsp.window.float({window=w,action="disable"})).ok then
            return "guard-view"
        end
        if not hl.dispatch(hl.dsp.window.fullscreen_state({window=w,action="set",internal=p[5],client=p[6]})).ok then
            return "guard-view"
        end
    end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if apply_fullscreen and safe and p[7] and not w.active and not current.workspace.special
        and not w.workspace.special and not w.monitor.active_special_workspace
        and (not w.workspace.has_fullscreen or w.fullscreen ~= 0) then
        if not hl.dispatch(hl.dsp.focus({window=w})).ok then return "guard-view" end
    end
end
return "view"
"""


def restore_layouts(layouts, launched, events, deadline, report, focus=False):
    # Activate a saved window only after a clean login with complete ownership.
    view = any((w.fullscreen or w.fullscreen_client or (focus and w.active))
               for w in (c.get("_slot") for c in launched) if w)
    if not layouts and not view:
        return report("no-layout")
    if not launched:
        return report("unowned")
    if time.monotonic() >= deadline or not enabled():
        return report("expired")
    # Pause only the layout budget and verify membership afresh after unlocking.
    start = time.monotonic()
    unlock_by = start + 60
    while time.monotonic() < unlock_by and enabled():
        locked = query("locked")["locked"]
        if locked is False:
            break
        if locked is not True:
            return report("unknown-lock")
        wait(events, min(unlock_by, time.monotonic() + 1))
    else:
        return report("locked")
    deadline += time.monotonic() - start
    if view and layouts and time.monotonic() < deadline and enabled():
        if restore_view(launched, focus, False) != "view":
            report("guard-view")
    if not layouts:
        if view and time.monotonic() < deadline and enabled():
            if restore_view(launched, focus, True) != "view":
                report("guard-view")
        return report("no-layout")

    live = clients()
    verified = []
    for original in launched:
        window = live.get(original["address"])
        if (window and identity(window) == identity(original) and app_class(window) == app_class(original)
                and window["xwayland"] is original["xwayland"]):
            verified.append(dict(window, _slot=original.get("_slot")))
    pending = {}
    for group, cuts in layouts:
        label = group[0].workspace.removeprefix("name:")
        if sum(w["workspace"]["address"] == label and not w.get("floating")
               and not w.get("fullscreen") and not w.get("fullscreenClient")
               for w in live.values()) != len(group):
            report("membership")
            continue
        scripts = layout_scripts(group, cuts, verified)
        if not scripts:
            report("unowned")
            continue
        pending[group[0].monitor, label] = scripts
    deferred = set()
    while pending and time.monotonic() < deadline and enabled():
        focus = query("activewindow")
        if not focus:
            wait(events, min(deadline, time.monotonic() + 0.5))
            continue
        monitors = query("monitors")
        if wait(events, 0):
            continue
        key = next(((m["name"], m["activeWorkspace"]["address"]) for m in monitors
                    if m["focused"] and not m["disabled"] and m["mirrorOf"] == "none"
                    and not m["specialWorkspace"]["address"]), None)
        if (key not in pending or focus["workspace"]["address"] != key[1]
                or not any(identity(focus) == identity(w) for w in verified)):
            if not wait(events, deadline):
                break
            continue
        if time.monotonic() >= deadline or not enabled():
            break
        if key in deferred and query("locked")["locked"] is not False:
            return report("locked")
        apply, check = pending[key]
        # eval discards Lua return values. A one-shot repl request preserves them.
        result = command("hyprctl", "repl", apply).strip()
        if result in {"wait-area", "wait-focus"}:
            if key not in deferred:
                report(result)
                deferred.add(key)
            wait(events, min(deadline, time.monotonic() + 0.5))
            continue
        del pending[key]
        if result == "applied":
            # Sample again after the compositor has processed queued panel changes.
            if time.monotonic() + 0.35 >= deadline:
                report("unverified")
                continue
            time.sleep(0.35)
            outcome = command("hyprctl", "repl", check).strip()
            report({"matched": "verified", "mismatch": "mismatch"}.get(outcome, "unverified"))
        elif result in {"matched", "guard-focus", "guard-window", "guard-workspace", "guard-options"}:
            report(result)
        else:
            report("unknown-reply")
    if pending:
        report("expired")
    if view and layouts and time.monotonic() < deadline and enabled():
        if restore_view(launched, focus, True) != "view":
            report("guard-view")


def start_service(argv):
    # uwsm's PID is the launcher, not the client. Query this request's transient service.
    unit = f"app-rice-restore@{os.urandom(12).hex()}.service"
    command(*argv[:4], "-u", unit, *argv[4:])
    return unit


def browser_child(window, parent):
    # Chromium can enter a separate scope while its wrapper stays the service MainPID.
    if window["xwayland"] is not False:
        return False
    try:
        raw = read_text(Path("/proc") / str(window["pid"]) / "stat", 4096)
    except (OSError, ValueError):
        return False
    fields = raw.rpartition(") ")[2].split()
    return len(fields) > 1 and fields[1] == str(parent)


def service_windows(requests, events, deadline):
    """Wait for all native units on the same event stream, without serial timeouts."""
    pending = {unit: (name, slots, before) for unit, name, slots, before in requests}
    pids = {}
    start = time.monotonic()
    while pending and time.monotonic() < deadline and enabled():
        live = clients()
        if wait(events, 0):
            continue
        retry = False
        for unit, (name, slots, before) in list(pending.items()):
            if time.monotonic() >= deadline:
                return
            try:
                pid = int(command("systemctl", "--user", "show", unit, "-p", "MainPID", "--value"))
            except subprocess.CalledProcessError:
                # A short-lived launcher can already have relinquished its unit.
                del pending[unit]
                continue
            if pid == 0 and unit not in pids and time.monotonic() < start + 2:
                retry = True
                continue
            if pid <= 0 or pid != pids.setdefault(unit, pid) or any(c["pid"] == pid for c in before.values()):
                del pending[unit]
                continue
            created = [c for c in live.values() if c["pid"] == pid or
                       (name in CHROMIUM and app_class(c) == name and browser_child(c, pid))]
            if len(created) < len(slots):
                continue
            del pending[unit]
            if len(created) != len(slots) or len({w["pid"] for w in created}) != 1:
                continue
            if any(type(w["xwayland"]) is not bool or w["initialClass"].casefold() != name
                   or w["class"].casefold() != name or type(w.get("monitor")) is not int
                   or not isinstance(w.get("workspace"), dict) or not w["workspace"].get("address")
                   or not isinstance(w["workspace"]["address"], str) or w["address"] in before
                   or any(c["stableId"] == w["stableId"] for c in before.values()) for w in created):
                continue
            if any(w["xwayland"] for w in created):
                # 0.57.2 uses XRes LOCAL_CLIENT_PID. Require independent service membership too.
                if name in TERMINALS or query("version")["version"] != "0.57.2":
                    continue
                groups = read_text(Path("/proc") / str(pid) / "cgroup", 4096).splitlines()
                if not any(line.startswith("0::/") and line.endswith("/" + unit) for line in groups):
                    continue
            if len(slots) > 1:
                # A title can assign a slot only after ownership of the entire group is proven.
                titles = {title_hash(w["initialTitle"]): w for w in created}
                if len(titles) != len(slots) or titles.keys() != {w.title_hash for w in slots}:
                    continue
                created = [titles[w.title_hash] for w in slots]
            siblings = tuple(w["stableId"] for w in created) if len(slots) > 1 else ()
            for w, slot in zip(created, slots, strict=True):
                yield dict(w, _slot=slot, _siblings=siblings)
        if pending:
            until = min(deadline, time.monotonic() + 0.25) if retry else deadline
            if not wait(events, until) and not retry:
                return


def remap_monitors(windows, saved_monitors, current_monitors):
    outputs = {m["name"]: m for m in current_monitors if not m["disabled"] and m["mirrorOf"] == "none"}
    if not outputs:
        return windows
    saved = {w.monitor: w.screen for w in windows}
    fingerprints = [screen[2] for screen in saved.values() if screen]
    mapping = {}
    # A renamed display may even have traded connectors with another one.
    for name, screen in saved.items():
        if not screen or fingerprints.count(screen[2]) != 1:
            continue
        candidates = [n for n, m in outputs.items() if m.get("fingerprint") == screen[2]
                      or m.get("description") and title_hash(m["description"]) == screen[2]]
        if len(candidates) == 1 and candidates[0] not in mapping.values():
            mapping[name] = candidates[0]
    for name in saved:
        if name in outputs and name not in mapping.values():
            mapping.setdefault(name, name)
    unused = [n for n in outputs if n not in mapping.values()]
    fallback = next((n for n, m in outputs.items() if m.get("focused")), next(iter(outputs)))
    for name, *_ in saved_monitors:
        if name in saved and name not in mapping:
            mapping[name] = unused.pop(0) if unused else fallback

    result = []
    for w in windows:
        target = mapping.get(w.monitor, fallback)
        m = outputs[target]
        if w.screen and "width" in m:
            width, height = m["width"], m["height"]
            if m["transform"] % 2:
                width, height = height, width
            width, height = (int(v / m["scale"] + 0.5) for v in (width, height))
            old_w, old_h, _ = w.screen
            if width != old_w or height != old_h:
                if w.floating:
                    w = replace(w, x=round(w.x * width / old_w), y=round(w.y * height / old_h),
                                width=max(1, round(w.width * width / old_w)),
                                height=max(1, round(w.height * height / old_h)))
                else:
                    # Preserve panel/border margins. Remap shared boundaries, keeping gap pixels fixed.
                    w = scale_tile(w, windows, width - old_w, height - old_h)
        result.append(replace(w, monitor=target))
    return result


def scale_tile(window, windows, dx, dy):
    group = [w for w in windows if w.workspace == window.workspace and w.monitor == window.monitor
             and not w.floating and not w.fullscreen]
    if window not in group:
        return window

    def axis(pos, size, delta):
        lo = min(getattr(w, pos) for w in group)
        hi = max(getattr(w, pos) + getattr(w, size) for w in group)
        first, extent = getattr(window, pos), getattr(window, size)
        last = first + extent
        def shift(edge):
            if edge in (lo, hi):
                return edge + (delta if edge == hi else 0)
            # Both edges of a gutter receive the same offset.
            opposite = [getattr(w, pos) + getattr(w, size) for w in group] if edge == first else [
                getattr(w, pos) for w in group]
            other = min(opposite, key=lambda v: abs(edge - v))
            return edge + round(delta * ((edge + other) / 2 - lo) / (hi - lo))
        return shift(first), max(1, shift(last) - shift(first))
    x, width = axis("x", "width", dx)
    y, height = axis("y", "height", dy)
    return replace(window, x=x, y=y, width=width, height=height)


class Activity:
    """Use the shell's existing producer protocol. Feedback never gates restore."""
    def __init__(self):
        self.instance = None
        self.generation = 0

    def send(self, action, **values):
        tool = shutil.which("rice-activity")
        if not tool or (action != "start" and not self.instance):
            return
        args = [tool]
        if action == "start":
            self.generation = int(time.time() * 1000)
        else:
            args.extend(["--instance", self.instance])
        payload = dict(id="rice.session", generation=self.generation, **values)
        try:
            response = subprocess.run([*args, "send", action], input=json.dumps(payload), text=True,
                                      capture_output=True, check=True, timeout=1.2)
            if action == "start":
                self.instance = json.loads(response.stdout)["instance"]
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
            pass


def readiness_deadline(guard):
    try:
        marker = read_text(guard, 64)
    except FileNotFoundError:
        return 0
    return int(marker.split(" ", 1)[1]) if re.fullmatch(r"readiness \d+", marker) else 0


def restore(state, runtime, signature, activity=None):
    # Keep the snapshot lock for the full restore. A shutdown capture
    # then skips instead of replacing the file being used by this attempt.
    marker = runtime / "rice-session-restore.lock"
    guard = runtime / "rice-session.incomplete"
    if marker.exists() and readiness_deadline(guard) <= time.monotonic():
        return
    with snapshot_lock(state, True):
        skip = state / "skip-once"
        if skip.exists():
            if read_text(skip, 180) != signature:
                (runtime / "rice-session-restore.lock").touch(mode=0o600)
                skip.unlink(missing_ok=True)
            return
        saved_monitors, windows = load_snapshot(state, signature)
        if not windows:
            return
        # One attempt per compositor, including failed or still-pending launches.
        resuming = readiness_deadline(guard) > time.monotonic()
        try:
            lock = marker.open("a" if resuming else "x", encoding="ascii")
        except FileExistsError:
            return
        with lock:
            # Only fixed outcome codes, never window details or raw IPC responses.
            def report(code):
                print(code, file=lock, flush=True)

            atomic_write(guard, "")
            report("started")
            partial = retry = False
            def record(code):
                nonlocal partial, retry
                if code == "autostart-timeout":
                    retry = True
                if code not in {"matched", "verified", "no-layout", "wait-area", "wait-focus"}:
                    partial = True
                report(code)
            if activity:
                activity.send("start", title="Restoring windows", kind="task", source="Rice",
                              subtitle=f"{len(windows)} saved", ttlMs=100000)
            try:
                if restore_windows(windows, runtime, record, saved_monitors, activity):
                    guard.unlink(missing_ok=True)
                else:
                    # A late application may still fill the missing slots. An exception or
                    # killed process leaves the guard empty and requires an explicit save.
                    outcome = f"readiness {int(time.monotonic() + 45)}" if retry and not resuming else "pending"
                    atomic_write(guard, outcome)
            except Exception:
                partial = True
                report("aborted")
                raise
            finally:
                if activity:
                    activity.send("end", revision=2, status="failed" if partial or guard.exists() else "completed",
                                  subtitle="Some windows skipped" if partial or guard.exists() else "Login finished")


def restore_windows(windows, runtime, report, saved_monitors=(), activity=None):
    with socket.socket(socket.AF_UNIX) as events:
        events.settimeout(2)
        events.connect(str(runtime / ".socket2.sock"))
        grace = time.monotonic() + 1.25
        # Login plugins reload Hyprland config before we have sampled any live state.
        while time.monotonic() < grace and wait(events, grace, allow_reload=True):
            pass
        deadline = time.monotonic() + 18
        windows = remap_monitors(windows, saved_monitors, query("monitors"))
        groups = by_app(windows)
        layouts = list(tiled_groups(windows))
        launched, native = [], []
        requested = False
        installed = desktop_apps(set(groups))
        initial = clients()
        for name, saved in groups.items():
            if name not in installed:
                continue
            occupied = {identity(w) for w in initial.values() if app_class(w) == name}
            # Fresh standalone terminals can be assigned a slot before launch. Never
            # infer an existing terminal's destination from the order of IPC replies.
            fresh = not occupied and (all(w.screen for w in saved) or len({w.title_hash for w in saved}) == 1)
            while len(occupied) < len(saved) and time.monotonic() < deadline and enabled():
                automatic = autostart()
                if automatic is None:
                    if time.monotonic() >= grace + 8:
                        report("autostart-interrupted" if requested else "autostart-timeout")
                        return False
                    wait(events, min(time.monotonic() + 0.25, grace + 8))
                    continue
                outputs = {m["name"] for m in query("monitors") if not m["disabled"] and m["mirrorOf"] == "none"}
                if any(w.monitor not in outputs for w in saved):
                    break
                live = clients()
                current = {identity(w) for w in live.values() if app_class(w) == name}
                if not occupied <= current:
                    break
                classes = {(w["initialClass"].casefold(), w["class"].casefold()) for w in live.values()}
                if any(first != last and name in (first, last) for first, last in classes):
                    break
                found = matches(saved, live)
                missing = [w for i, w in enumerate(saved) if i not in found]
                existing = {key for pair in classes for key in pair}
                # Issue one request, then recompute occupancy before taking another.
                fresh = fresh and current == occupied
                slot = saved[len(current)] if missing and (fresh or len(set(saved)) == 1) else None
                if name in TERMINALS and missing:
                    missing = [slot or replace(missing[0], cwd="")]
                argv = next(launch_plan(missing, installed, automatic, existing), None)
                if not argv or time.monotonic() >= deadline or not enabled():
                    break
                if wait(events, 0):
                    continue
                requested = True
                if name not in TERMINALS:
                    if len(saved) <= 16 and len({w.title_hash for w in saved}) == len(saved):
                        native.append((start_service(argv), name, saved, live))
                    else:
                        command(*argv)
                    break
                request = (start_service(argv), name, [slot], live)
                owned = next(service_windows([request], events, min(deadline, time.monotonic() + 4)), None)
                if not owned:
                    break
                launched.append(owned)
                occupied = current | {identity(owned)}
                if slot and time.monotonic() < deadline and enabled():
                    placement(slot, owned)
        for owned in service_windows(native, events, min(deadline, time.monotonic() + 10)):
            launched.append(owned)
            if time.monotonic() < deadline and enabled():
                placement(owned["_slot"], owned)
        if activity:
            if not activity.instance:
                activity.send("start", title="Restoring windows", kind="task", source="Rice", ttlMs=90000)
            activity.send("update", revision=1, subtitle="Checking layout", progress=0.8)
        restore_layouts(layouts, launched, events, deadline, report,
                        focus=not initial and len(launched) == len(windows))
        final = clients()
        count = len(matches(windows, final))
        if count < len(windows):
            report("partial")
            return False
        monitors = {m.get("id"): m["name"] for m in query("monitors") if not m["disabled"] and m["mirrorOf"] == "none"}
        for original in launched:
            slot = original.get("_slot")
            if slot is None:
                continue
            now = final.get(original["address"])
            if (not now or identity(now) != identity(original)
                    or now["workspace"]["address"] != slot.workspace.removeprefix("name:")
                    or monitors.get(now["monitor"]) != slot.monitor):
                report("wrong-destination")
                return False
        destinations = defaultdict(int)
        for w in final.values():
            destinations[app_class(w), w["workspace"]["address"], monitors.get(w["monitor"])] += 1
        for w in windows:
            key = w.app, w.workspace.removeprefix("name:"), w.monitor
            if not destinations[key]:
                report("wrong-destination")
                return False
            destinations[key] -= 1
        return True


def process_start(pid):
    fields = read_text(Path("/proc") / str(pid) / "stat", 4096).rpartition(") ")[2].split()
    return int(fields[19])


def preparation_active(marker):
    try:
        pid, start = map(int, read_text(marker, 64).split())
        return pid > 1 and process_start(pid) == start
    except (FileNotFoundError, ProcessLookupError, ValueError, IndexError):
        return False


def checkpoint(state, runtime, signature, mode):
    prepared = runtime / "rice-session.prepared"
    guard = runtime / "rice-session.incomplete"
    skip = state / "skip-once"
    automatic = mode in {"--capture", "--checkpoint"}
    # Never wait on Hyprland while the shutdown hook is writing to us.
    raw = os.sys.stdin.buffer.read(LIMIT + 1).decode() if mode == "--capture" else None
    if mode == "--checkpoint" and readiness_deadline(guard) > time.monotonic() and not prepared.exists():
        restore(state, runtime, signature, Activity())
        return
    with snapshot_lock(state, True, True):
        if mode == "--cancel":
            if prepared.exists():
                skip.unlink(missing_ok=True)
                prepared.unlink()
            return
        pending = automatic and guard.exists()
        if automatic and prepared.exists():
            if mode == "--capture" or preparation_active(prepared):
                return
            prepared.unlink()
            skip.unlink(missing_ok=True)
        if pending:
            if mode != "--checkpoint":
                return
            if readiness_deadline(guard):
                atomic_write(guard, "pending")
            if read_text(guard, 64) != "pending":
                return
        if mode != "--skip":
            if raw is None:
                raw = command("hyprctl", "repl", 'return require("config.rice-session-restore").dump()')
            if len(raw.encode()) > LIMIT:
                raise ValueError("oversize capture")
            if not raw.startswith("rice-session-v1\t" + signature + "\n"):
                raw = seal(raw, signature)
            monitors, windows = snapshot(raw, "")
            if not monitors:
                raise ValueError("no display")
            if windows:
                if pending:
                    old_monitors, saved = load_snapshot(state, signature)
                    screens = {w.monitor: w.screen for w in windows if w.screen}
                    outputs = [dict(name=name, disabled=False, mirrorOf="none", focused=focused,
                                    fingerprint=screens[name][2] if name in screens else None)
                               for name, _, focused, _ in monitors]
                    saved = remap_monitors(saved, old_monitors, outputs)
                    destinations = defaultdict(int)
                    for window in windows:
                        destinations[window.app, window.workspace, window.monitor] += 1
                    for window in saved:
                        destinations[window.app, window.workspace, window.monitor] -= 1
                    if not saved or min(destinations.values()) < 0:
                        return
                save_locked(state, raw)
                guard.unlink(missing_ok=True)
            elif mode == "--prepare":
                mode = "--skip"
            else:
                return
        if not automatic:
            owner = os.getppid()
            atomic_write(prepared, f"{owner} {process_start(owner)}")
            try:
                if mode == "--skip":
                    atomic_write(skip, signature)
                else:
                    skip.unlink(missing_ok=True)
            except OSError:
                prepared.unlink(missing_ok=True)
                raise


def main():
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    args = os.sys.argv[1:]
    if len(args) > 1 or args and args[0] not in {"--capture", "--checkpoint", "--prepare", "--skip", "--cancel"}:
        return 2
    if not re.fullmatch(r"[\w-]{1,180}", signature):
        return 1
    mode = args[0] if args else ""
    if mode != "--cancel" and not enabled():
        return 1 if mode in {"--prepare", "--skip"} else 0
    try:
        runtime = Path(os.environ["XDG_RUNTIME_DIR"]) / "hypr" / signature
        state = xdg("XDG_STATE_HOME", ".local/state") / "rice-session-restore"
        if mode:
            checkpoint(state, runtime, signature, mode)
        elif shutil.which("uwsm"):
            restore(state, runtime, signature, Activity())
    except (OSError, ValueError, TypeError, KeyError, IndexError, ImportError, subprocess.SubprocessError) as err:
        print(f"Rice session skipped ({type(err).__name__})", file=os.sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main() or 0)
