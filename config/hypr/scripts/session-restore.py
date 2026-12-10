#!/usr/bin/env python3
"""Restore the last clean Hyprland session, then exit."""

from collections import defaultdict
from dataclasses import dataclass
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
import time
from urllib.parse import unquote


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
    header, signature = lines[0].split("\t")
    if header != "rice-session-v1" or not re.fullmatch(r"[\w-]{1,180}", signature) or len(lines) > 530:
        raise ValueError("invalid session header")
    monitors, windows = [], []
    if signature == current:
        return monitors, windows
    for line in lines[1:]:
        if not line:
            continue
        kind, *parts = line.split("\t")
        if kind == "M" and len(parts) == 4 and parts[2] in {"0", "1"}:
            special = workspace(parts[3]) if parts[3] else ""
            if special and not special.startswith("special:"):
                raise ValueError("invalid special workspace")
            monitors.append((field(parts[0]), workspace(parts[1]), parts[2] == "1", special))
        elif kind == "W" and len(parts) == 12:
            app, title, ws, monitor, *values = parts
            x, y, w, h, floating, pinned, fs, fs_client = map(int, values)
            if (abs(x) > 65536 or abs(y) > 65536 or not 0 < w <= 65536 or not 0 < h <= 65536
                    or not 0 <= int(title) <= 0xffffffff or floating not in (0, 1) or pinned not in (0, 1)
                    or not 0 <= fs <= 3 or not 0 <= fs_client <= 3):
                raise ValueError("invalid window state")
            windows.append(Window(field(app).casefold(), int(title), workspace(ws), field(monitor),
                                  x, y, w, h, floating, pinned, fs, fs_client))
        else:
            raise ValueError("invalid session row")
    return monitors, windows


def command(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL, timeout=2)


def query(name):
    return json.loads(command("hyprctl", "-j", name))


def dispatch(code):
    for offset in range(0, len(code), 32):
        reply = command("hyprctl", "eval", "local d, run = hl.dsp, hl.dispatch\n"
                        + "\n".join(code[offset:offset + 32]))
        if reply.strip() != "ok":
            raise ValueError(reply.strip())


def title_hash(value):
    number = 2166136261
    for byte in value.encode():
        number = ((number ^ byte) * 16777619) & 0xffffffff
    return number


def clients():
    return {
        w["address"]: w for w in query("clients")
        if w["mapped"] and re.fullmatch(r"0x[0-9a-f]+", w["address"])
    }


def app_class(window):
    return (window["initialClass"] or window["class"]).casefold()


def matches(windows, live):
    available = set(live)
    found = {}
    # Claim matching initial titles before assigning indistinguishable windows.
    for exact in (True, False):
        for i, window in enumerate(windows):
            if i in found:
                continue
            candidates = [
                address for address in live if address in available and window.app == app_class(live[address])
                and (not exact or window.title_hash == title_hash(live[address]["initialTitle"]))
            ]
            if candidates:
                found[i] = candidates[0]
                available.remove(candidates[0])
    return found


def aliases(app):
    wm_class = app.get_startup_wm_class() or ""
    desktop = Path(app.get_filename()).stem
    executable = Path(app.get_executable() or "").name
    return [desktop.casefold(), wm_class.casefold(), executable.casefold()]


def launch_plan(windows, installed, autostart, existing):
    pending = defaultdict(list)
    seen = set()
    for window in windows:
        pending[window.app].append(window)
    for app_class_, group in pending.items():
        if app_class_ not in installed or app_class_ in autostart or app_class_ in existing:
            continue
        app = installed[app_class_]
        app_id = app.get_id()
        app_aliases = aliases(app)
        desktop_names = set(app_aliases[:2]) - {""}
        if app_id in seen or desktop_names & (existing | autostart):
            continue
        seen.add(app_id)
        exe = app.get_executable()
        if not exe or not shutil.which(exe):
            continue
        argv = ["uwsm", "app", "-t", "service", "--", app_id]
        if Path(exe).name in {"brave", "brave-browser", "brave-origin", "chromium", "google-chrome", "vivaldi"}:
            # UWSM expands URL placeholders, so pass Chromium's native switch to a plain Exec.
            try:
                tokens = shlex.split(app.get_commandline() or "")
            except ValueError:
                tokens = []
            if tokens in ([exe], [exe, "%U"], [exe, "%u"]):
                argv = ["uwsm", "app", "-t", "service", "--", exe, "--restore-last-session"]
        count = len(group) if app_aliases[0] in {"alacritty", "foot"} else 1
        for _ in range(count):
            yield argv


def desktop_apps(needed):
    from gi.repository import Gio, GioUnix

    installed, ranks = {}, {}
    for app in Gio.AppInfo.get_all():
        if not isinstance(app, GioUnix.DesktopAppInfo) or app.get_is_hidden():
            continue
        for rank, alias in enumerate(aliases(app)):
            if alias in needed and rank < ranks.get(alias, 3):
                installed[alias], ranks[alias] = app, rank
    automatic = set()
    try:
        services = command("systemctl", "--user", "show", "app-*@autostart.service",
                           "-p", "ActiveState", "-p", "SourcePath", "-p", "Job")
        for service in services.strip().split("\n\n"):
            props = dict(line.split("=", 1) for line in service.splitlines())
            source = props.get("SourcePath", "")
            if source and (props.get("ActiveState") in {"active", "activating"} or props.get("Job")):
                app = GioUnix.DesktopAppInfo.new_from_filename(source)
                if app:
                    automatic.update(aliases(app))
    except (subprocess.SubprocessError, ValueError):
        pass
    return installed, automatic


def wait(events, deadline):
    ready, _, _ = select.select([events], [], [], max(0, deadline - time.monotonic()))
    return bool(ready and events.recv(65536))


def placement(windows, found):
    statements = []
    for i, address in found.items():
        w = windows[i]
        target = json.dumps("address:" + address)
        ws, mon = json.dumps(w.workspace, ensure_ascii=False), json.dumps(w.monitor, ensure_ascii=False)
        ws_name = json.dumps(w.workspace.removeprefix("name:"), ensure_ascii=False)
        statements.append(f'''do
            local w = hl.get_window({target})
            if w then
                if w.fullscreen ~= 0 or w.fullscreen_client ~= 0 then
                    run(d.window.fullscreen_state({{window=w, internal=0, client=0}}))
                end
                if w.pinned then run(d.window.pin({{window=w, action="disable"}})) end
                if not w.workspace or w.workspace.addressable_name ~= {ws_name} then
                    run(d.window.move({{window=w, workspace={ws}, follow=false}}))
                end
                if w.workspace and w.monitor and w.monitor.name ~= {mon} and hl.get_monitor({mon}) then
                    run(d.workspace.move({{workspace={ws}, monitor={mon}}}))
                end
                run(d.window.float({{window=w, action="{'enable' if w.floating else 'disable'}"}}))
                if w.floating and w.monitor and {w.fullscreen} == 0 then
                    local m = w.monitor
                    local width, height = m.width / m.scale, m.height / m.scale
                    if m.transform % 2 == 1 then width, height = height, width end
                    run(d.window.resize({{window=w, x=math.min({w.width}, width), y=math.min({w.height}, height), relative=false}}))
                    local s = w.size
                    local x = math.max(32 - s.x, math.min({w.x}, width - 32))
                    local y = math.max(32 - s.y, math.min({w.y}, height - 32))
                    run(d.window.move({{window=w, x=m.x + x, y=m.y + y, relative=false}}))
                end
            end
        end''')
    dispatch(statements)


def finish(monitors, windows, found):
    live = clients() if found else {}
    tiled = defaultdict(list)
    state = []
    for i, address in found.items():
        if address not in live:
            continue
        w, current = windows[i], live[address]
        if (not w.floating and not w.fullscreen and not current["floating"] and not current["hidden"]
                and current["workspace"]["address"] == w.workspace.removeprefix("name:")):
            tiled[w.workspace].append((w, address))
        if w.pinned:
            state.append(f'run(d.window.pin({{window="address:{address}", action="enable"}}))')
        if w.fullscreen or w.fullscreen_client:
            state.append(f'run(d.window.fullscreen_state({{window="address:{address}",'
                         f' internal={w.fullscreen}, client={w.fullscreen_client}}}))')
    layout = []
    for ws, wanted in tiled.items():
        # shortcut: reorder and resize existing slots until Hyprland can replay the split tree.
        # Only rearrange layouts whose visible tiles all belong to this restore.
        count = sum(w["workspace"]["address"] == ws.removeprefix("name:")
                    and not w["floating"] and not w["hidden"] for w in live.values())
        if len(wanted) < 2 or count != len(wanted):
            continue
        current = sorted((address for _, address in wanted), key=lambda a: (live[a]["at"][1], live[a]["at"][0]))
        for slot, (w, address) in enumerate(sorted(wanted, key=lambda item: (item[0].y, item[0].x))):
            other = current[slot]
            if other != address:
                layout.append(f'run(d.window.swap({{window="address:{address}", target="address:{other}"}}))')
                old_slot = current.index(address)
                current[slot], current[old_slot] = address, other
            layout.append(f'run(d.window.resize({{window="address:{address}", x={w.width}, y={w.height}, relative=false}}))')
    focus = []
    for name, ws, focused, special in sorted(monitors, key=lambda row: row[2]):
        name, ws = json.dumps(name, ensure_ascii=False), json.dumps(ws, ensure_ascii=False)
        switch = ""
        if special:
            selector = json.dumps(special, ensure_ascii=False)
            label = json.dumps(special.removeprefix("special:"), ensure_ascii=False)
            switch = f'''local active = m.active_special_workspace
                if not active or active.addressable_name ~= {selector} then
                    run(d.workspace.toggle_special({label}))
                end'''
        focus.append(f'''do
            local m = hl.get_monitor({name})
            if m then
                run(d.focus({{monitor={name}}}))
                run(d.focus({{workspace={ws}, on_current_monitor=true}}))
                {switch}
            {'else run(d.focus({workspace=' + ws + '}))' if focused else ''} end
        end''')
    dispatch(layout + state + focus)


def restore(state, runtime, signature):
    monitors, windows = snapshot(read_text(state / "latest.tsv", 262144), signature)
    if not monitors and not windows:
        return
    with (runtime / "rice-session-restore.lock").open("x"):
        pass
    with socket.socket(socket.AF_UNIX) as events:
        events.connect(str(runtime / ".socket2.sock"))
        # Let UWSM enqueue XDG autostart while login continues normally.
        grace = time.monotonic() + 1.25
        while time.monotonic() < grace and wait(events, grace):
            pass
        live = clients()
        found = matches(windows, live)
        missing = [w for i, w in enumerate(windows) if i not in found]
        installed, automatic = desktop_apps({w.app for w in missing}) if missing else ({}, set())
        plan = list(launch_plan(missing, installed, automatic, set(map(app_class, live.values()))))
        for argv in plan:
            try:
                subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL, start_new_session=True)
            except OSError:
                continue

        deadline = time.monotonic() + (18 if plan else 4)
        previous = {}
        needed = {i for i, w in enumerate(windows) if w.app in installed or w.app in automatic}
        while enabled():
            found = matches(windows, clients())
            if found != previous:
                placement(windows, {i: a for i, a in found.items() if previous.get(i) != a})
                previous = found
            if needed <= found.keys() or not wait(events, deadline) or time.monotonic() >= deadline:
                finish(monitors, windows, found)
                return


def main():
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not enabled() or not re.fullmatch(r"[\w-]{1,180}", signature) or not shutil.which("uwsm"):
        return
    try:
        runtime = Path(os.environ["XDG_RUNTIME_DIR"]) / "hypr" / signature
        restore(xdg("XDG_STATE_HOME", ".local/state") / "rice-session-restore", runtime, signature)
    except (FileNotFoundError, FileExistsError):
        pass
    except (OSError, ValueError, TypeError, KeyError, ImportError, subprocess.SubprocessError) as err:
        print(f"Rice session restore skipped: {err}", file=os.sys.stderr)


if __name__ == "__main__":
    main()
