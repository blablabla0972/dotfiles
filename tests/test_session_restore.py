import json
import os
import runpy
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, patch


restore = runpy.run_path(str(Path(__file__).resolve().parents[1] / "config/hypr/scripts/session-restore.py"))
header = "rice-session-v1\tprevious\nM\teDP-1\t3\t1\tspecial:tools\n"
row = "W\t{}\t{}\t{}\teDP-1\t40\t60\t800\t600\t1\t0\t0\t0\n"


def app(app_id, app_class, exe, args=""):
    return SimpleNamespace(get_id=lambda: app_id, get_startup_wm_class=lambda: app_class,
                           get_executable=lambda: exe, get_filename=lambda: "/applications/" + app_id,
                           get_commandline=lambda: exe + args, get_boolean=lambda key: False,
                           get_is_hidden=lambda: False)


terminal = app("Alacritty.desktop", "Alacritty", "alacritty")

# A full-height left tile and three more alternating splits on the right.
boxes = [(14, 48, 938, 1024), (968, 48, 938, 504), (968, 568, 458, 504),
         (1442, 568, 464, 241), (1442, 825, 464, 247)]
saved_four = [(953, 48, 953, 504), (14, 48, 923, 1024), (1434, 568, 472, 504), (953, 568, 465, 504)]
four_apps = ["Codeblocks", "Brave-Origin", "Alacritty", "Alacritty"]
login_tiles = [(968, 568, 458, 504), (968, 48, 458, 504), (1442, 568, 464, 504),
               (1442, 48, 464, 504), (14, 48, 938, 1024)]
login_apps = ["Alacritty"] * 4 + ["brave-origin"]
six_tiles = [(14, 48, 938, 1024), (968, 48, 938, 504), (1442, 568, 464, 504),
             (968, 825, 458, 247), (968, 568, 221, 241), (1205, 568, 221, 241)]


def tiled_rows(rectangles, names=None, workspace=1):
    names = names or ["Alacritty"] * len(rectangles)
    return "".join(f"W\t{name}\t0\t{workspace}\teDP-1\t{x}\t{y}\t{w}\t{h}\t0\t0\t0\t0\n"
                   for name, (x, y, w, h) in zip(names, rectangles, strict=True))


def client(n, pid=None, name="Alacritty"):
    return dict(address=hex(n), stableId=f"{n:08x}", pid=pid or 100 + n, mapped=True, xwayland=False,
                initialClass=name, initialTitle=name, monitor=0, workspace={"address": "1"}, **{"class": name})


class SessionRestore(unittest.TestCase):
    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_shutdown_capture_after_a_new_window(self):
        module = Path(__file__).resolve().parents[1] / "config/hypr/config/rice-session-restore.lua"
        harness = """
local handlers, windows = {}, {}
local ws = {id=1, addressable_name="1"}
local monitor = {name="DP-1", enabled=true, active_workspace=ws, transform=0, scale=1,
                 width=1280, height=720, x=0, y=0}
local function window(app)
    return {mapped=true, class=app, initial_class=app, initial_title="", workspace=ws,
            monitor=monitor, at={x=11.0,y=12.5}, size={x=640.0,y=480.25},
            fullscreen=0, fullscreen_client=0, pid=0}
end
hl = {on=function(event, fn) handlers[event]=fn end,
      timer=function() return {set_timeout=function() end} end,
      get_monitors=function() return {monitor} end, get_windows=function() return windows end}
io.open = function() return {read=function() return '{"automaticSessionRestore":true}' end,
                             close=function() end} end
io.popen = function() return {write=function(_, ...) io.write(...) end, close=function() end} end
dofile(arg[1])
windows = {window("Closed")}
handlers["window.close"]()
windows = {window("New")}
handlers["window.open"](windows[1])
handlers["hyprland.shutdown"]()
"""
        result = subprocess.run(["/usr/bin/lua", "-E", "-", str(module)], input=harness,
                                env={"HYPRLAND_INSTANCE_SIGNATURE": "test", "HOME": "/unused"},
                                capture_output=True, text=True, timeout=2, check=True)
        self.assertIn("W\tNew\t", result.stdout)
        saved = restore["valid_snapshot"](restore["seal"](result.stdout, "test"))[2]
        self.assertEqual([(w.app, w.x, w.y, w.width, w.height) for w in saved],
                         [("new", 11, 13, 640, 480)])

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_unopened_workspace_on_renamed_output_without_follow(self):
        old = restore["snapshot"](header + row.format("Alacritty", 0, "name:dev"), "")[1][0]
        fingerprint = restore["title_hash"]("external")
        saved = restore["replace"](old, monitor="DP-1", screen=(1920, 1080, fingerprint))
        monitors = [dict(name="DP-2", description="external", disabled=False, mirrorOf="none")]
        slot = restore["remap_monitors"]([saved], [], monitors)[0]
        scripts = []
        with patch.dict(restore["placement"].__globals__, command=lambda *args: scripts.append(args[-1]) or "ok"):
            restore["placement"](slot, client(1))
        harness = """
for _,scenario in ipairs({"new", "assigned", "existing", "occupied", "active", "special", "visible", "unknown", "refused", "stale", "blocked"}) do
    local a = {name="eDP-1",enabled=true,id=0}
    local b = {name="DP-2",enabled=true,id=1,active_workspace={},width=1920,height=1080,x=0,y=0,scale=1,transform=0}
    local origin={addressable_name="1",monitor=a,id=1}
    a.active_workspace=origin
    local dest={addressable_name="dev",monitor=a,id=3}
    if scenario=="blocked" then b.active_workspace=nil end
    local other={workspace=origin,pid=777,stable_id="foreign"}
    local w={monitor=a,workspace=origin,pid=101,stable_id="00000001",mapped=true,
             initial_class="Alacritty",class="Alacritty",size={x=800,y=600}}
    local function move(t)
        assert(t.window==w)
        if t.workspace then
            assert(scenario~="existing" and t.follow==false and t.workspace=="name:dev")
            -- Hyprland normally creates on the focused monitor, irrespective of w.monitor.
            if scenario=="assigned" then dest.monitor=b end
            if scenario=="active" then a.active_workspace=dest end
            if scenario=="unknown" then a.active_workspace=nil end
            dest.special=scenario=="special"
            dest.active=scenario=="visible"
            w.workspace=dest; w.monitor=dest.monitor
        end
        return t
    end
    local function relocate(t)
        assert(t.monitor==b and t.workspace==dest and (scenario=="new" or scenario=="refused"))
        if scenario=="refused" then return {ok=false} end
        dest.monitor=b; w.monitor=b
        return t
    end
    local function noop(t) return t end
    local hl={get_window=function() return w end,
              get_workspace=function() if scenario=="existing" then return dest end end,
              get_workspace_windows=function() return scenario=="occupied" and {w,other} or scenario=="stale" and {other} or {w} end,
              get_windows=function() return {w,other} end, get_monitor=function(n) assert(n==b.name); return b end,
              dispatch=function(t) return {ok=t.ok~=false} end,
              dsp={window={move=move,float=noop,resize=noop},workspace={move=relocate}}}
    local function place()
""" + scripts[-1] + """
    end
    place()
    assert(other.workspace==origin)
    if scenario=="new" or scenario=="assigned" then
        assert(w.monitor==b and w.workspace==dest and dest.monitor==b)
    else
        assert(w.monitor==a and dest.monitor==a)
        if scenario=="existing" or scenario=="blocked" then
            assert(w.workspace==origin)
        else
            -- A refused relocation leaves only our window on the wrong output.
            -- The final inventory must still return wrong-destination.
            assert(w.workspace==dest)
        end
    end
end
"""
        subprocess.run(["/usr/bin/lua", "-E", "-"], input=harness, text=True,
                       check=True, capture_output=True, timeout=2, env={})

    def test_unnamed_special_workspace_can_be_saved(self):
        data = header.replace("special:tools", "special") + row.format("Editor", 0, "special")
        _, monitors, windows = restore["valid_snapshot"](data)
        self.assertEqual((monitors[0][3], windows[0].workspace), ("special", "special"))

    def test_saved_splits_do_not_depend_on_capture_order(self):
        order = [1, 2, 3, 4, 0]
        _, saved = restore["snapshot"](header + tiled_rows([boxes[i] for i in order]), "current")
        self.assertEqual(restore["split_plan"](saved), [
            (5, 1, "r", 938), (1, 2, "d", 504), (2, 3, "r", 458), (3, 4, "d", 241)])

    def test_tiled_layout_survives_fullscreen_sibling(self):
        fullscreen = "W\tbrave-origin\t0\t1\teDP-1\t14\t48\t1892\t1024\t0\t0\t2\t2\n"
        _, _, saved = restore["valid_snapshot"](header + tiled_rows(boxes) + fullscreen)
        groups = list(restore["tiled_groups"](saved))
        self.assertEqual(len(groups), 1)
        self.assertEqual(len(groups[0][0]), len(boxes))

    def test_reject_incomplete_or_overlapping_partitions(self):
        for bad in (boxes[:-1], boxes + boxes[:1], [boxes[0], boxes[1]]):
            _, saved = restore["snapshot"](header + tiled_rows(bad), "current")
            self.assertFalse(restore["split_plan"](saved))

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_place_in_unopened_special_workspace_without_switching(self):
        _, saved = restore["snapshot"](header + row.format("Alacritty", 0, "special:tools"), "current")
        calls = []
        with patch.dict(restore["placement"].__globals__, command=lambda *args: calls.append(args[-1]) or "ok"):
            restore["placement"](saved[0], client(1))
        harness = """
local function test(multiple, stale)
    local m={name="eDP-1",enabled=true,id=0,active_workspace={},width=1920,height=1080,x=0,y=0,scale=1,transform=0}
    local w={monitor=m,workspace={addressable_name="1"},initial_class="Alacritty",class="Alacritty",
             pid=101, stable_id=stale and "02" or "00000001",mapped=true,size={x=800,y=600}}
    local moved=0
    local function dispatch(t)
        assert(t.window==w)
        if t.workspace then
            assert(t.workspace=="special:tools" and t.follow==false)
            moved=moved+1
            w.workspace={addressable_name=t.workspace,monitor=m,windows=1}
        end
        return {ok=true}
    end
    local function identity(t) return t end
    local hl={get_workspace=function() return nil end,get_window=function() return w end,
        get_monitor=function(n) assert(n==m.name); return m end,
        get_windows=function() return {w} end,get_monitors=function() return multiple and {m,m} or {m} end,
        dispatch=dispatch, dsp={window={move=identity,float=identity,resize=identity}}}
    local function apply()
""" + calls[0] + """
    end
    apply()
    assert(moved==((multiple or stale) and 0 or 1))
end
test(false,false); test(true,false); test(false,true)
"""
        result = subprocess.run(["/usr/bin/lua", "-E", "-"], env={}, timeout=2, capture_output=True,
                                input=harness, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_dwindle_replay_geometry_and_abort_guards(self):
        initial = [(14, 48+i*208, 1892, 192) for i in range(5)]
        self.check_replay(boxes, ["Alacritty"] * 5, initial)

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_restore_923px_browser_from_narrow_column_and_wrong_tile_order(self):
        initial = [(115, 568, 884, 504), (14, 48, 85, 1024), (1015, 568, 891, 504), (115, 48, 1791, 504)]
        self.check_replay(saved_four, four_apps, initial)

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_restore_browser_column_and_four_terminal_grid_after_unlock(self):
        initial = [(14, 568, 938, 504), (968, 568, 938, 504), (14, 48, 464, 504),
                   (968, 48, 938, 504), (494, 48, 458, 504)]
        self.check_replay(login_tiles, login_apps, initial)

    @unittest.skipUnless(Path("/usr/bin/lua").is_file(), "offline Lua interpreter unavailable")
    def test_six_tiles_with_browser_and_nested_terminal_splits(self):
        initial = [(14, 568, 464, 504), (1442, 48, 464, 504), (14, 48, 938, 504),
                   (968, 568, 938, 504), (968, 48, 458, 504), (494, 568, 458, 504)]
        self.check_replay(six_tiles, ["brave-origin"] + ["Alacritty"] * 5, initial)

    def check_replay(self, rectangles, names, initial):
        _, saved = restore["snapshot"](header + tiled_rows(rectangles, names), "current")
        owned = [dict(client(i, name=name), xwayland=name == "Codeblocks") for i,name in enumerate(names, 1)]
        code, check = restore["layout_scripts"](saved, restore["split_plan"](saved), owned)
        self.assertNotIn("hl.dispatch", check)
        # The only Lua API exposed to the generated script is this in-memory Hyprland double.
        harness = """
local function test(case, focus)
    local m = {name="eDP-1",enabled=true,x=0,y=0}
    local ws = {addressable_name="1",windows=#EXPECTED,active=true,tiled_layout="dwindle"}
    local wins = {}
    for i,p in ipairs(INITIAL) do
        wins[i] = {mapped=true, xwayland=NAMES[i]=="Codeblocks", monitor=m, workspace=ws, stable_id=string.format("%08x", i),
            pid=100+i, initial_class=NAMES[i], class=NAMES[i], fullscreen=0,fullscreen_client=0,
            at={x=p[1],y=p[2]},size={x=p[3],y=p[4]}}
    end
    local anchor, side, last, calls = wins[focus], nil, nil, 0
    if case=="permuted" then
        for i,w in ipairs(wins) do
            local p=EXPECTED[#EXPECTED+1-i]
            w.at,w.size={x=p[1],y=p[2]},{x=p[3],y=p[4]}
        end
    elseif case=="late" then ws.windows=#wins+1
    elseif case=="reuse" then wins[3].stable_id="other"
    elseif case=="pid" then wins[1].pid=120
    elseif case=="monitor" then m.name="other"
    elseif case=="workspace" then ws.addressable_name="2"
    elseif case=="foreign" then anchor={stable_id="other"}
    elseif case=="fullscreen" then ws.has_fullscreen=true
    elseif case=="floating" then wins[4].floating=true
    elseif case=="bounds" then wins[1].at.x=0 end
    local function split(w, axis, other, start, extent)
        anchor.size[axis] = extent
        w.at[axis], w.size[axis] = anchor.at[axis]+extent+16, start-extent-16
        w.at[other], w.size[other] = anchor.at[other], anchor.size[other]
    end
    local function dispatch(t)
        calls = calls+1
        if case=="permuted" then assert(t.target) end
        local w = t.window
        if t.msg then side = t.msg:match("preselect ([rd])$")
        elseif t.target then
            w.at,t.target.at = t.target.at,w.at
            w.size,t.target.size = t.target.size,w.size
        elseif t.action=="enable" then
            w.floating=true
            anchor.at,anchor.size={x=14,y=48},{x=1892,y=1024}
        elseif t.action=="disable" then
            if case=="error" and side then return {ok=false} end
            w.floating=false
            if side then
                local a,b = side=="r" and "x" or "y", side=="r" and "y" or "x"
                split(w,a,b,anchor.size[a],math.floor((anchor.size[a]-16)/2))
                side,last=nil,w
            end
        elseif t.relative then
            for _,a in ipairs({"x","y"}) do
                w.size[a],last.at[a],last.size[a] = w.size[a]+t[a],last.at[a]+t[a],last.size[a]-t[a]
            end
        else error("unexpected dispatcher") end
        return {ok=true}
    end
    local function identity(t) return t end
    local hl = {get_active_workspace=function() return ws end, get_active_monitor=function() return m end,
        get_active_window=function() return anchor end, get_windows=function() return wins end,
        get_window=function(s) return wins[tonumber(s:match("0x%x+"))] end,
        get_config=function(k) return k~="dwindle.permanent_direction_override" end,
        dispatch=dispatch, dsp={layout=function(s) return {msg=s} end,
            window={float=identity,swap=identity,resize=identity}}}
    local function apply()
""" + code + """
    end
    local function verify()
""" + check + """
    end
    local ok, result = pcall(apply)
    if case=="error" then
        assert(not ok and not side)
        for _,w in ipairs(wins) do assert(not w.floating) end
    elseif case=="valid" or case=="permuted" then
        assert(ok and result=="applied" and calls>0)
        for i,b in ipairs(EXPECTED) do
            local w=wins[i]
            assert(not w.floating and w.at.x==b[1] and w.at.y==b[2] and w.size.x==b[3] and w.size.y==b[4])
        end
        calls=0
        assert(verify()=="matched" and apply()=="matched")
        wins[1].size.x=wins[1].size.x-10
        assert(verify()=="mismatch")
        assert(calls==0)
    elseif case=="bounds" then assert(ok and result=="wait-area" and calls==0)
    else assert(ok and calls==0 and result:match("^guard%-"), case) end
end
for i=1,#EXPECTED do test("valid",i); test("permuted",i) end
for _,case in ipairs({"late","reuse","pid","monitor","workspace","foreign","fullscreen","floating","bounds","error"}) do
    test(case,1)
end
"""
        data = json.dumps([rectangles, initial, names]).replace("[", "{").replace("]", "}")
        result = subprocess.run(["/usr/bin/lua", "-E", "-"], env={}, timeout=2, capture_output=True,
                                input="local EXPECTED,INITIAL,NAMES=table.unpack(" + data + ")\n" + harness, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_snapshot_matches_titles_first_and_rejects_invalid_state(self):
        one = restore["title_hash"]("document")
        monitors, windows = restore["snapshot"](
            header + row.format("Editor", 0, "2") + row.format("Editor", one, "name:projet%20été"), "current"
        )
        live = {
            "0x1": {"initialClass": "Editor", "initialTitle": "document"},
            "0x2": {"initialClass": "editor", "initialTitle": "other"},
        }
        self.assertEqual(restore["matches"](windows, live), {0: "0x2", 1: "0x1"})
        self.assertEqual(windows[1].workspace, "name:projet été")
        self.assertEqual(monitors, [("eDP-1", "3", True, "special:tools")])
        self.assertEqual(restore["snapshot"](header, "previous"), ([], []))
        for value in ("+1", "name:%0A", "active", "name:" + "a" * 129):
            with self.assertRaises(ValueError):
                restore["snapshot"](header + row.format("Editor", one, value), "current")
        for version in ("rice-session-v0", "rice-session-v2", "legacy"):
            with self.assertRaises(ValueError):
                restore["snapshot"](header.replace("rice-session-v1", version), "current")

    def test_mapped_classless_shell_surface_is_ignored(self):
        hidden = dict(client(99), initialClass="", **{"class": ""})
        with patch.dict(restore["clients"].__globals__,
                        query=lambda name: [hidden, client(1)]):
            live = restore["clients"]()
        self.assertEqual(list(live), ["0x1"])

    def test_monitor_mapping_preserves_exact_outputs_and_falls_back(self):
        _, windows = restore["snapshot"](header + row.format("Editor", 0, 2), "current")
        current = [{"name": "DP-1", "disabled": False, "mirrorOf": "none", "focused": True}]
        remapped = restore["remap_monitors"](windows, [("eDP-1", "2", True, "")], current)
        self.assertEqual(remapped[0].monitor, "DP-1")
        exact = restore["remap_monitors"](windows, [],
                                           [{"name": "eDP-1", "disabled": False, "mirrorOf": "none",
                                             "focused": True}])
        self.assertEqual(exact[0].monitor, "eDP-1")

    def test_capture_is_durable_and_rejects_invalid_replacement(self):
        with TemporaryDirectory() as temp, patch.dict("os.environ", {"XDG_STATE_HOME": temp}):
            root = Path(temp) / "rice-session-restore"
            root.mkdir(mode=0o700)
            path = root / "latest.tsv"
            path.write_text("valid")
            path.chmod(0o600)
            with self.assertRaises(ValueError):
                restore["capture_snapshot"]("not-a-session")
            self.assertEqual(path.read_text(), "valid")
            restore["capture_snapshot"](header + row.format("Editor", 0, 2))
            self.assertEqual(path.read_text(), header + row.format("Editor", 0, 2))
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            restore["capture_snapshot"](header.replace("previous", "new") + row.format("Editor", 0, 2))
            path.write_text("broken")
            _, recovered = restore["load_snapshot"](root, "other")
            self.assertEqual(recovered[0].app, "editor")
            with restore["snapshot_lock"](root, False):
                with self.assertRaises(BlockingIOError):
                    restore["capture_snapshot"](header + row.format("Editor", 0, 2))

    @patch("shutil.which", return_value="/usr/bin/alacritty")
    def test_terminal_deficit(self, _):
        _, windows = restore["snapshot"](header + row.format("Alacritty", 0, 2) * 3, "current")
        for count, expected in [(0, 3), (1, 2), (2, 1), (3, 0), (4, 0)]:
            with self.subTest(live=count):
                live = {hex(i): client(i) for i in range(1, count + 1)}
                found = restore["matches"](windows, live)
                self.assertEqual(len(set(found.values())), min(3, count))
                missing = [w for i, w in enumerate(windows) if i not in found]
                existing = {restore["app_class"](c) for c in live.values()}
                plan = restore["launch_plan"](missing, {"alacritty": terminal}, set(), existing)
                self.assertEqual(len(list(plan)), expected)

    def test_launch_once_for_native_app_and_skip_autostart_and_missing(self):
        apps = {"brave-origin": app("brave-origin.desktop", "brave-origin", "brave-origin", " %U"),
                "com.t3tools.t3code": app("com.t3tools.T3Code.desktop", None, "t3-code"),
                "autostart": app("autostart.desktop", "autostart", "auto"),
                "removed": app("removed.desktop", "removed", "removed")}
        _, windows = restore["snapshot"](
            header + "".join(row.format(name, 0, "2") for name in
                             ("brave-origin", "autostart", "brave-origin", "removed", "unknown",
                              "com.t3tools.T3Code")), "current"
        )
        automatic = {"autostart", ""}
        with patch("shutil.which", side_effect=lambda name: name if name != "removed" else None):
            self.assertEqual(list(restore["launch_plan"](windows, apps, automatic, set())), [
                ["uwsm", "app", "-t", "service", "--", "brave-origin", "--restore-last-session"],
                ["uwsm", "app", "-t", "service", "--", "com.t3tools.T3Code.desktop"],
            ])
            self.assertEqual(list(restore["launch_plan"](windows, apps, automatic,
                                                        {"brave-origin", "com.t3tools.t3code"})), [])

    @patch("shutil.which", return_value="/usr/bin/alacritty")
    def test_terminal_exceptions_are_narrow(self, _):
        _, windows = restore["snapshot"](header + row.format("Alacritty", 0, 2) * 2, "current")
        for candidate in (app("Alacritty.desktop", "Alacritty", "alacritty", " msg create-window"),
                          app("Alacritty.desktop", "Alacritty", "wrapper"),
                          app("Other.desktop", "Alacritty", "alacritty"),
                          app("Alacritty.desktop", "Alias", "alacritty"),
                          app("Alacritty.desktop", "Alacritty", "/tmp/alacritty")):
            plan = restore["launch_plan"](windows, {"alacritty": candidate}, set(), {"alacritty"})
            self.assertEqual(list(plan), [])

    def test_foot_client_is_not_a_standalone_terminal(self):
        _, windows = restore["snapshot"](header + row.format("Foot", 0, 2) * 2, "current")
        for exe, count in (("foot", 2), ("footclient", 0)):
            with patch("shutil.which", return_value="/usr/bin/" + exe):
                installed = {"foot": app("foot.desktop", "Foot", exe)}
                self.assertEqual(len(list(restore["launch_plan"](windows, installed, set(), {"foot"}))), count)

    def test_desktop_alias_collision_is_not_broken_by_enumeration_order(self):
        other = app("Other.desktop", "Alacritty", "other")
        for entries in ([terminal, other], [other, terminal]):
            gio = SimpleNamespace(AppInfo=SimpleNamespace(get_all=lambda: entries))
            repository = SimpleNamespace(Gio=gio, GioUnix=SimpleNamespace(DesktopAppInfo=SimpleNamespace))
            with patch.dict(sys.modules, {"gi.repository": repository}):
                self.assertEqual(restore["desktop_apps"]({"alacritty"}), {})
                self.assertEqual(restore["desktop_apps"]({"other", "alacritty"}), {})

    def test_exact_application_id_takes_precedence_over_legacy_wm_class(self):
        primary = app("com.example.Editor.desktop", None, "open-url")
        legacy = app("editor.desktop", "com.example.Editor", "editor")
        for entries in ([primary, legacy], [legacy, primary]):
            gio = SimpleNamespace(AppInfo=SimpleNamespace(get_all=lambda: entries))
            repository = SimpleNamespace(Gio=gio, GioUnix=SimpleNamespace(DesktopAppInfo=SimpleNamespace))
            with patch.dict(sys.modules, {"gi.repository": repository}):
                installed = restore["desktop_apps"]({"com.example.editor"})
                self.assertEqual(installed, {"com.example.editor": primary})

    def test_autostart_target_and_queued_service(self):
        info = SimpleNamespace(new_from_filename=lambda source: terminal)
        repo = SimpleNamespace(GioUnix=SimpleNamespace(DesktopAppInfo=info))
        target = "Id=xdg-desktop-autostart.target\nActiveState="
        job = "\n\nId=app-x@autostart.service\nActiveState=inactive\nJob=1\nSourcePath=/auto.desktop"
        with patch.dict(sys.modules, {"gi.repository": repo}):
            for status, expected in (("activating", None), ("active", {"alacritty"})):
                with patch.dict(restore["autostart"].__globals__, command=lambda *args: target + status + job):
                    self.assertEqual(restore["autostart"](), expected)


class DurableSession(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.state = Path(temporary.name)
        self.runtime = self.state / "runtime"
        self.runtime.mkdir()
        self.raw = ("rice-capture-v2\tbefore\nM\tHDMI-1\t1\t1\t\t1920\t1080\t123\n"
                    "W\tAlacritty\t0\t1\tHDMI-1\t14\t48\t938\t1024\t0\t0\t0\t0\t1\t555\n"
                    "W\tAlacritty\t0\t1\tHDMI-1\t968\t48\t938\t1024\t0\t0\t0\t0\t0\t556\nend\t3\n")
        self.snap = restore["seal"](self.raw, "before")
        self.latest = self.state / "latest.tsv"
        self.old = header + row.format("Editor", 0, 1)
        self.latest.write_text(self.old)
        self.env = restore["restore"].__globals__

    def test_sealed_rows_reject_truncation_tamper_and_wrong_compositor(self):
        for data in [self.raw[:-4], self.raw.replace("before", "another"), self.raw.replace("end\t3", "end\t2")]:
            with self.assertRaises(ValueError):
                restore["seal"](data, "before")
        for data in [self.snap[:-1], self.snap.replace("938", "999"), self.snap.replace("before", "after"),
                     self.snap[:self.snap.rfind("W\t")], header]:
            with self.assertRaises(ValueError):
                restore["save_locked"](self.state, data)
            self.assertEqual(self.latest.read_text(), self.old)

    def test_restore_fallback_is_never_rotated_out_by_a_broken_snapshot(self):
        restore["save_locked"](self.state, self.snap)
        original = self.latest.stat().st_mtime_ns
        restore["save_locked"](self.state, self.snap)
        self.assertEqual(self.latest.stat().st_mtime_ns, original)
        self.latest.write_text(self.snap.replace("938", "123"))
        self.assertEqual(restore["load_snapshot"](self.state, "new")[1][0].app, "editor")
        restore["save_locked"](self.state, self.snap)
        self.assertEqual((self.state / "previous.tsv").read_text(), self.old)
        self.assertEqual(restore["load_snapshot"](self.state, "before"), ([], []))

    def test_failed_fsync_does_not_replace_current(self):
        with patch("os.fsync", side_effect=OSError("full")), self.assertRaises(OSError):
            restore["save_locked"](self.state, self.snap)
        self.assertEqual(self.latest.read_text(), self.old)
        self.assertFalse(list(self.state.glob(".session-*")))

    def test_bad_same_session_backup_is_repaired_even_for_identical_input(self):
        backup = self.state / "previous.tsv"
        for data in (self.snap, restore["seal"](self.raw.replace("938", "936"), "before")):
            self.latest.write_text(self.snap)
            backup.write_text("truncated")
            restore["save_locked"](self.state, data)
            self.latest.write_text("damaged")
            self.assertEqual(restore["load_snapshot"](self.state, "after"),
                             restore["snapshot"](self.snap, ""))
        self.latest.write_text(self.snap)
        backup.write_text(self.old)
        restore["save_locked"](self.state, self.snap)
        self.assertEqual(backup.read_text(), self.old)

    def test_checkpoint_resumes_after_skip_controller_dies(self):
        restore["checkpoint"](self.state, self.runtime, "before", "--skip")
        with patch.dict(self.env, command=MagicMock(side_effect=AssertionError("active controller"))):
            restore["checkpoint"](self.state, self.runtime, "before", "--checkpoint")
        with patch.dict(self.env, process_start=MagicMock(side_effect=ProcessLookupError),
                        command=lambda *_: self.raw):
            restore["checkpoint"](self.state, self.runtime, "before", "--checkpoint")
        self.assertEqual(self.latest.read_text(), self.snap)
        self.assertFalse((self.state / "skip-once").exists())
        self.assertFalse((self.runtime / "rice-session.prepared").exists())

    def test_skip_once_cancel_and_duplicate_login(self):
        for mode in ["--skip", "--cancel", "--skip"]:
            restore["checkpoint"](self.state, self.runtime, "before", mode)
            self.assertEqual((self.state / "skip-once").exists(), mode == "--skip")
        with patch.dict(self.env, restore_windows=MagicMock(side_effect=AssertionError("unwanted launch"))):
            for _ in range(2):
                restore["restore"](self.state, self.runtime, "after")
        self.assertFalse((self.state / "skip-once").exists())
        self.assertEqual(self.latest.read_text(), self.old)

    def test_prepared_snapshot_frozen_until_cancel(self):
        with patch.dict(self.env, command=lambda *args: self.raw):
            restore["checkpoint"](self.state, self.runtime, "before", "--prepare")
        with patch.dict(self.env, command=MagicMock(side_effect=AssertionError("IPC after prepare"))):
            restore["checkpoint"](self.state, self.runtime, "before", "--checkpoint")
        self.assertEqual(self.latest.read_text(), self.snap)

    def test_failed_skip_does_not_freeze_checkpoints(self):
        with patch.dict(self.env, atomic_write=MagicMock(side_effect=OSError("full"))):
            with self.assertRaises(OSError):
                restore["checkpoint"](self.state, self.runtime, "before", "--skip")
        self.assertFalse((self.runtime / "rice-session.prepared").exists())
        self.assertEqual(self.latest.read_text(), self.old)

    def test_complete_late_arrival_releases_guard_and_pins_original(self):
        self.latest.write_text(self.snap)
        guard = self.runtime / "rice-session.incomplete"
        with patch.dict(self.env, restore_windows=lambda *_: False):
            restore["restore"](self.state, self.runtime, "after")
        raw = self.raw.replace("before", "after")
        with patch.dict(self.env, command=lambda *_: raw.replace("Alacritty", "Other", 1)):
            restore["checkpoint"](self.state, self.runtime, "after", "--checkpoint")
        self.assertTrue(guard.exists())
        self.assertEqual(self.latest.read_text(), self.snap)
        with patch.dict(self.env, command=lambda *_: raw):
            restore["checkpoint"](self.state, self.runtime, "after", "--checkpoint")
        self.assertFalse(guard.exists())
        self.assertEqual(self.latest.read_text(), restore["seal"](raw, "after"))
        self.assertEqual((self.state / "previous.tsv").read_text(), self.snap)

    def test_unsafe_state_and_symlink_cannot_replace_user_file(self):
        link = self.state / "snapshot.lock"
        link.symlink_to(self.latest)
        with self.assertRaises(OSError), restore["snapshot_lock"](self.state, True):
            self.fail("followed a symlink")
        link.unlink()
        self.state.chmod(0o755)
        with self.assertRaises(ValueError), restore["snapshot_lock"](self.state, True):
            self.fail("public state directory")
        self.assertEqual(self.latest.read_text(), self.old)

    def test_empty_prepare_skips_once_and_preserves_previous(self):
        empty = self.raw.partition("W\t")[0] + "end\t1\n"
        with patch.dict(self.env, command=lambda *_: empty):
            restore["checkpoint"](self.state, self.runtime, "before", "--prepare")
        self.assertEqual((self.state / "skip-once").read_text(), "before")
        self.assertEqual(self.latest.read_text(), self.old)

    def test_abort_freezes_auto_save_and_releases_os_lock(self):
        with patch.dict(self.env, restore_windows=MagicMock(side_effect=ValueError("interrupted"))):
            with self.assertRaises(ValueError):
                restore["restore"](self.state, self.runtime, "after")
        restore["checkpoint"](self.state, self.runtime, "after", "--checkpoint")
        self.assertEqual(self.latest.read_text(), self.old)

    def test_cwd_is_one_argument_and_no_pid_or_shell_flags_persist(self):
        cwd = self.state / "a project; test"
        cwd.mkdir()
        with patch.dict(os.environ, HOME=str(self.state)), patch.dict(self.env, working_directory=lambda *_: str(cwd)):
            data = restore["seal"](self.raw, "before")
            self.assertNotIn("\t555", data)
            windows = restore["snapshot"](data, "")[1]
            argv = next(restore["launch_plan"](windows, {"alacritty": terminal}, set(), set()))
            self.assertEqual(argv[-2:], ["--working-directory", str(cwd)])
            cwd.rmdir()
            self.assertNotIn("--working-directory", next(restore["launch_plan"](windows, {"alacritty": terminal}, set(), set())))
            self.assertFalse(restore["safe_directory"]("/tmp"))
            self.assertFalse(restore["safe_directory"]("../../tmp"))

    def test_block_shell_entries_including_env(self):
        for exe, args in [("sh", " -c false"), ("env", " X=1 /usr/bin/bash -c false"),
                          ("python3", " -c pass"), ("env", " -S sh"), ("nu", " script.nu"),
                          ("kitty", " -e bash"), ("gnome-terminal", " --command sh")]:
            entry = app("Editor.desktop", "Editor", exe, args)
            self.assertEqual(list(restore["launch_plan"](restore["snapshot"](self.old, "")[1],
                                                         {"editor": entry}, set(), set())), [])

    def test_rescale_on_rotated_monitor_preserves_margins_and_gap(self):
        _, monitors, windows = restore["valid_snapshot"](self.snap)
        current = [dict(name="DP-2", disabled=False, mirrorOf="none", width=1440, height=2560,
                        scale=2, transform=1, focused=True)]
        a, b = restore["remap_monitors"](windows, monitors, current)
        self.assertEqual((a.monitor, a.x, a.y, a.width, a.height), ("DP-2", 14, 48, 618, 664))
        self.assertEqual((b.x - a.x - a.width, b.x + b.width), (16, 1266))
        self.assertEqual(restore["split_plan"]([a, b]), [(1, 2, "r", 618)])

    def test_identical_displays_keep_the_surviving_connector(self):
        _, _, windows = restore["valid_snapshot"](self.snap)
        fingerprint = restore["title_hash"]("same display")
        windows = [restore["replace"](w, monitor=name, screen=(1920, 1080, fingerprint))
                   for w, name in zip(windows, ("DP-1", "DP-2"))]
        current = [dict(name="DP-2", description="same display", mirrorOf="none", disabled=False),
                   dict(name="DP-3", description="replacement", mirrorOf="none", disabled=False)]
        saved_monitors = [(w.monitor, "1", False, "") for w in windows]
        mapped = restore["remap_monitors"](windows, saved_monitors, current)
        self.assertEqual([w.monitor for w in mapped], ["DP-3", "DP-2"])

    def test_fragmented_events_and_titles(self):
        stream = MagicMock()
        with patch.dict(self.env, select=SimpleNamespace(select=lambda *_: ([stream], [], []))):
            stream.recv.side_effect = [b"windowtitle>>monitorremoved>>X\nopen", b"window>>A\n"]
            self.assertTrue(restore["wait"](stream, 0))
            stream.recv.side_effect = [b"monitorrem", b"oved>>DP-1\n"]
            with self.assertRaises(ValueError):
                restore["wait"](stream, 0)


class RestoreLoop(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.save(row.format("Alacritty", 0, 2) * 3)
        self.now = 0
        self.live = []
        self.locked = False
        self.focus_ready = True
        self.monitors = [dict(id=0, name="eDP-1", disabled=False, mirrorOf="none", focused=True,
                              activeWorkspace={"address": "1"}, specialWorkspace={"address": ""})]
        self.version = "0.57.2"
        self.units = {}
        self.apps = {"alacritty": terminal}
        self.automatic = set()
        self.launches = []
        self.actions = []
        self.layout_replies = []
        self.checks = []
        self.events = []
        self.on_launch = lambda pid: self.live.append(client(pid, pid))
        self.on_wait = lambda: None
        self.socket = MagicMock()
        self.socket.__enter__.return_value = self.socket
        self.socket.recv.side_effect = lambda _: self.events.pop(0)
        # run_path returns a copy. Replace the actual module globals at the IPC boundary.
        self.enterContext(patch.dict(restore["restore"].__globals__, {
            "command": self.command, "enabled": lambda: True,
            "desktop_apps": lambda needed: self.apps, "autostart": lambda: self.automatic,
            "time": SimpleNamespace(monotonic=lambda: self.now, sleep=self.advance),
            "select": SimpleNamespace(select=self.select),
            "socket": SimpleNamespace(AF_UNIX=1, socket=lambda _: self.socket),
        }))
        self.enterContext(patch("shutil.which", side_effect=lambda exe: "/usr/bin/" + exe))
        self.enterContext(patch("os.urandom", side_effect=lambda size: len(self.launches).to_bytes(size)))
        self.enterContext(patch("subprocess.Popen", side_effect=AssertionError("unexpected process")))

    def save(self, rows):
        (self.root / "latest.tsv").write_text(header + rows)

    def run_restore(self):
        restore["restore"](self.root, self.root, "current")

    def advance(self, seconds):
        self.now += seconds

    def select(self, readers, _writers, _errors, timeout):
        if timeout:
            self.on_wait()
        if self.events:
            return readers, [], []
        self.now += timeout
        return [], [], []

    def command(self, *args):
        if args[:2] == ("hyprctl", "-j"):
            if args[2] == "activewindow":
                if self.locked or not self.focus_ready:
                    return "{}"
                ws = self.monitors[0]["activeWorkspace"]["address"]
                return json.dumps(next((w for w in self.live if w["workspace"]["address"] == ws), {}))
            return json.dumps({"clients": self.live, "monitors": self.monitors,
                               "locked": {"locked": self.locked},
                               "version": {"version": self.version}}[args[2]])
        if args[0] == "uwsm":
            self.launches.append(args)
            self.pid = 400 + len(self.launches)
            if "-u" in args:
                self.units[args[args.index("-u") + 1]] = self.pid
            self.on_launch(self.pid)
            return ""
        if args[:3] == ("systemctl", "--user", "show"):
            self.assertIn(args[3], self.units)
            return str(self.units[args[3]])
        if args[:2] == ("hyprctl", "eval"):
            self.actions.append(args[2])
            return "ok"
        if args[:2] == ("hyprctl", "repl"):
            if "hl.dispatch" in args[2]:
                self.actions.append(args[2])
                default = "applied"
            else:
                self.checks.append(args[2])
                default = "matched"
            return self.layout_replies.pop(0) if self.layout_replies else default
        self.fail(args)

    def results(self):
        return (self.root / "rice-session-restore.lock").read_text().splitlines()

    def test_late_panel_retry_then_independent_read_only_check(self):
        self.save(tiled_rows(six_tiles, ["brave-origin"] + ["Alacritty"] * 5))
        self.apps["brave-origin"] = app("brave-origin.desktop", "brave-origin", "brave-origin", " %U")
        self.on_launch = lambda pid: self.live.append(client(pid, pid, "brave-origin" if pid == 401 else "Alacritty"))
        self.layout_replies = ["wait-area", "applied", "matched"]
        self.run_restore()
        self.run_restore()
        self.assertEqual(len(self.launches), 6)
        self.assertEqual(len(self.actions), 2)
        self.assertEqual(len(self.checks), 1)
        self.assertNotIn("hl.dsp", self.checks[0])
        self.assertEqual(self.checks[0].splitlines()[0], self.actions[0].splitlines()[0])
        self.assertEqual(self.results(), ["started", "wait-area", "verified"])

    def test_after_dispatch_never_retile_even_if_verification_reports_wait(self):
        self.save(tiled_rows(boxes))
        self.layout_replies = ["applied", "wait-area"]
        self.run_restore()
        self.assertEqual(len(self.actions), 1)
        self.assertEqual(len(self.checks), 1)
        self.assertEqual(self.results()[-1], "unverified")

    def test_mismatch_is_recorded_without_a_second_mutation(self):
        self.save(tiled_rows(boxes))
        self.layout_replies = ["applied", "mismatch"]
        self.run_restore()
        self.assertEqual(len(self.actions), 1)
        self.assertGreaterEqual(self.now, 1.25 + 0.3)
        self.assertEqual(self.results()[-1], "mismatch")

    def test_layout_command_failure_is_not_retried_or_logged_verbatim(self):
        self.save(tiled_rows(boxes))
        def fail(*args):
            if args[:2] == ("hyprctl", "repl"):
                self.actions.append(args[2])
                raise subprocess.CalledProcessError(7, args, output="private test value")
            return self.command(*args)

        with patch.dict(restore["restore"].__globals__, command=fail):
            with self.assertRaises(subprocess.CalledProcessError):
                self.run_restore()
        self.run_restore()
        self.assertEqual(len(self.actions), 1)
        self.assertEqual(self.results(), ["started", "aborted"])

    def test_ambiguous_ipc_reply_is_not_recorded_or_retried(self):
        self.save(tiled_rows(boxes))
        self.layout_replies = ["ok\nprivate title 0x123"]
        self.run_restore()
        self.assertEqual(len(self.actions), 1)
        self.assertEqual(self.results(), ["started", "unknown-reply"])

    def test_focus_not_ready_is_bounded_and_does_not_repeat_launches(self):
        self.save(tiled_rows(boxes))
        self.layout_replies = ["wait-focus"] * 100
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertLessEqual(self.now, 19.25)
        self.assertEqual(self.results(), ["started", "wait-focus", "expired"])

    def test_guard_refusal_is_not_a_retry_signal(self):
        self.save(tiled_rows(boxes))
        self.layout_replies = ["guard-window"]
        self.run_restore()
        self.assertEqual(len(self.actions), 1)
        self.assertEqual(self.results(), ["started", "guard-window"])

    def test_count_and_only_place_new_service_windows(self):
        for count, expected in [(0, 3), (1, 2), (2, 1), (3, 0), (5, 0)]:
            with self.subTest(live=count):
                self.live = [client(i) for i in range(1, 1 + count)]
                self.launches.clear()
                self.actions.clear()
                self.run_restore()
                self.assertEqual(len(self.launches), expected)
                self.assertEqual(len(self.actions), expected)
                self.assertEqual(len({cmd[cmd.index("-u") + 1] for cmd in self.launches}), expected)
                for i, code in enumerate(self.actions, 401):
                    self.assertIn('"address:' + hex(i) + '"', code)
                    self.assertIn(f'"{i:08x}"', code)
                    self.assertIn(f"w.pid == {i}", code)
                    self.assertNotIn("d.workspace.switch", code)
                    self.assertNotIn("d.focus", code)
                    self.assertEqual(code.count("address:"), 1)
                (self.root / "rice-session-restore.lock").unlink()

    def test_grace_and_late_autostart(self):
        self.on_wait = lambda: self.live.append(client(1))
        self.on_launch = lambda pid: (self.live.append(client(pid, pid)), self.automatic.add("alacritty"))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(len(self.actions), 1)

    def test_autostart_window_arrives_during_grace(self):
        self.on_wait = lambda: self.live.append(client(20))
        self.run_restore()
        self.assertEqual(len(self.launches), 2)
        self.assertEqual(len(self.actions), 2)

    def test_plugin_reload_during_login_preserves_five_terminals(self):
        self.save(tiled_rows([(14, 48, 938, 1024), (968, 568, 938, 504), (1442, 48, 464, 504),
                              (968, 48, 458, 247), (968, 311, 458, 241)], workspace=2))

        def load_plugin():
            self.on_wait = lambda: None
            self.now = 0.047
            self.events.append(b"configreloaded>>\n")

        self.on_wait = load_plugin
        self.run_restore()
        self.run_restore()
        self.assertEqual(self.now, 1.25)
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(len(self.actions), 5)
        for code in self.actions:
            self.assertIn('hl.get_workspace("2")', code)
            self.assertIn("follow=false", code)
            self.assertNotIn("d.workspace.switch", code)
            self.assertNotIn("d.focus", code)

    def test_startup_reload_rechecks_live_windows_before_launch(self):
        self.events.append(b"configreloaded>>\nopenwindow>>a\n")
        self.live = [client(1)]
        self.run_restore()
        self.assertEqual(len(self.launches), 2)
        self.assertNotIn('"address:0x1"', "".join(self.actions))

    def test_startup_reload_does_not_mask_monitor_removal(self):
        self.events.append(b"configreloaded>>\nmonitorremoved>>eDP-1\n")
        with self.assertRaises(ValueError):
            self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_target_not_ready_is_bounded(self):
        self.automatic = None
        self.run_restore()
        self.assertEqual(self.now, 1.25 + 8)
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_slow_readiness_launches_once_after_five_seconds(self):
        self.automatic = None
        def ready():
            if self.now >= 1.25 + 5:
                self.automatic = set()
            else:
                self.assertFalse(self.launches)
        self.on_wait = ready
        self.run_restore()
        self.run_restore()
        self.assertEqual(len(self.launches), 3)

    def test_only_readiness_failure_allows_one_checkpoint_retry(self):
        self.automatic = None
        self.run_restore()
        self.assertTrue((self.root / "rice-session.incomplete").read_text().startswith("readiness "))
        self.automatic = set()
        with patch.dict(restore["checkpoint"].__globals__, Activity=lambda: None):
            restore["checkpoint"](self.root, self.root, "current", "--checkpoint")
        self.run_restore()
        self.assertEqual(len(self.launches), 3)

    def test_expired_readiness_does_not_launch_into_a_later_work_session(self):
        self.automatic = None
        self.run_restore()
        self.automatic = set()
        self.advance(60)
        self.run_restore()
        self.assertFalse(self.launches)

    def test_count_only_cannot_confirm_a_window_on_wrong_monitor(self):
        self.save(row.format("Alacritty", 0, 1))
        self.monitors.append(dict(self.monitors[0], id=1, name="DP-2", focused=False))
        self.live = [dict(client(1), monitor=1)]
        self.run_restore()
        self.assertIn("wrong-destination", self.results())
        self.assertTrue((self.root / "rice-session.incomplete").exists())

    def test_conflicting_initial_and_current_class(self):
        self.live = [dict(client(1), initialClass="Other")]
        self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_changed_terminal_class_cannot_be_assumed_interchangeable(self):
        self.live = [dict(client(1, name="Other"), initialClass="Alacritty")]
        self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_disabling_mid_restore_prevents_placement_and_next_launch(self):
        with patch.dict(restore["restore"].__globals__, enabled=lambda: not self.launches):
            self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_native_browser_opens_once_and_owns_no_windows(self):
        self.apps = {"brave-origin": app("brave-origin.desktop", "Brave-Origin", "brave-origin", " %U")}
        self.save(row.format("Brave-Origin", 0, 2) * 3)
        self.on_launch = lambda pid: self.live.extend(client(n, pid, "Brave-Origin") for n in range(1, 5))
        self.run_restore()
        self.assertEqual(self.launches, [("uwsm", "app", "-t", "service", "--", "brave-origin",
                                         "--restore-last-session")])
        self.assertEqual(self.actions, [])

    def test_user_window_then_delayed_owned_window(self):
        def launch(pid):
            if len(self.launches) == 1:
                self.live.append(client(9))
                self.on_wait = lambda: (self.live.append(client(pid, pid)), self.events.append(b"openwindow>>a\n"))
            else:
                self.live.append(client(pid, pid))
        self.on_launch = launch
        self.run_restore()
        self.assertEqual(len(self.launches), 2)
        self.assertEqual(len(self.actions), 2)
        self.assertNotIn('"address:0x9"', "".join(self.actions))

    def test_native_units_share_timeout_and_do_not_block_ready_window(self):
        names = ("Slow", "Missing", "Editor")
        self.apps = {n.lower(): app(n + ".desktop", n, n.lower()) for n in names}
        self.save("".join(row.format(n, 0, 2) for n in names))
        self.on_launch = lambda pid: self.live.append(client(3, pid, "Editor")) if pid == 403 else None
        self.run_restore()
        self.assertEqual((len(self.launches), len(self.actions), self.now), (3, 1, 11.25))
        self.assertIn("w.pid == 403", self.actions[0])
        self.assertIn("partial", self.results())

    def test_native_siblings_share_unit_but_match_by_unique_title(self):
        self.apps = {"editor": app("Editor.desktop", "Editor", "editor")}
        self.save("".join(row.format("Editor", restore["title_hash"](s), i)
                          for i, s in [(2, "left"), (3, "right")]))
        self.on_launch = lambda pid: self.live.extend(
            dict(client(i, pid, "Editor"), initialTitle=s) for i, s in [(8, "right"), (9, "left")])
        self.run_restore()
        self.assertEqual((len(self.launches), len(self.actions)), (1, 2))
        for action, address, ws in zip(self.actions, ("0x9", "0x8"), ("2", "3"), strict=True):
            self.assertIn(f'hl.get_window("address:{address}")', action)
            self.assertIn(f'hl.get_workspace("{ws}")', action)

    def test_native_siblings_with_unrecognized_title_are_never_moved(self):
        self.apps = {"editor": app("Editor.desktop", "Editor", "editor")}
        self.save("".join(row.format("Editor", restore["title_hash"](s), 2) for s in ["one", "two"]))
        self.on_launch = lambda pid: self.live.extend(client(i, pid, "Editor") for i in (8, 9))
        self.run_restore()
        self.assertEqual((len(self.launches), self.actions), (1, []))

    def test_new_terminal_slots_override_enumeration_and_different_titles(self):
        _, saved = restore["snapshot"](header + tiled_rows(boxes[:1] + [(968, 48, 938, 1024)]), "")
        owned = [dict(client(i), initialTitle=str(i), _slot=slot) for i, slot in enumerate(saved, 1)]
        apply, _ = restore["layout_scripts"](saved, restore["split_plan"](saved), owned[::-1])
        self.assertLess(apply.index("address:0x1"), apply.index("address:0x2"))
        self.assertIsNone(restore["layout_scripts"](saved, [], [owned[0], dict(owned[1], _slot=None)]))

    def test_fullscreen_waits_for_unlock_and_only_focuses_on_clean_login(self):
        _, rows = restore["snapshot"](header + row.format("Alacritty", 0, 1), "")
        slot = restore["replace"](rows[0], fullscreen=2, fullscreen_client=2, active=True)
        self.locked = True
        def unlock():
            self.assertFalse(self.actions)
            self.locked = False
            self.events.append(b"activewindowv2>>1\n")
        self.on_wait = unlock
        self.layout_replies = ["view", "view"]
        for focus in (True, False):
            restore["restore_layouts"]([], [dict(client(1), _slot=slot)], self.socket, 18,
                                       lambda _: None, focus=focus)
            self.assertIn(f'2,2,{str(focus).lower()},"alacritty",false', self.actions[-1])
            self.assertIn("guard-view", self.actions[-1])
        self.assertEqual(len(self.actions), 2)

    def test_unowned_window_cannot_complete_a_pending_launch(self):
        self.on_launch = lambda pid: self.live.append(client(9))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])
        self.assertEqual(self.now, 1.25 + 4)

    def test_colliding_titles_and_distinct_destinations_are_count_only(self):
        hashed = restore["title_hash"]("Alacritty")
        self.save("".join(row.format("Alacritty", hashed, i) for i in (1, 2, 3)))
        self.live = [client(2)]
        self.run_restore()
        self.assertEqual(len(self.launches), 2)
        self.assertEqual(self.actions, [])

    def test_rebuild_only_the_complete_owned_workspace(self):
        self.save(tiled_rows(boxes))
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(len(self.actions), 1)
        self.assertIn("preselect", self.actions[0])
        for unsafe in ("d.workspace", "d.focus", "d.window.move("):
            self.assertNotIn(unsafe, self.actions[0])

    def test_existing_tile_vetoes_rebuild(self):
        self.save(tiled_rows(boxes))
        self.live = [client(1)]
        self.run_restore()
        self.assertEqual(len(self.launches), 4)
        self.assertEqual(self.actions, [])

    def test_locked_login_waits_for_focus_without_relaunching(self):
        self.save(tiled_rows(login_tiles, login_apps))
        self.apps["brave-origin"] = app("brave-origin.desktop", "brave-origin", "brave-origin", " %U")
        self.on_launch = lambda pid: self.live.append(client(pid, pid, login_apps[pid - 401]))
        self.locked, self.focus_ready = True, False

        def login():
            if not self.launches:
                return
            self.assertEqual(len(self.launches), 5)
            self.assertEqual(self.actions, [])
            if self.now >= 22:
                self.locked = False
            if self.now >= 23:
                self.focus_ready = True

        self.on_wait = login
        self.run_restore()
        self.run_restore()
        self.assertTrue(self.focus_ready)
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(len(self.actions), 1)
        self.assertIn('{5,2,"r",938},{2,4,"r",458},{2,1,"d",504},{4,3,"d",504}', self.actions[0])

    def test_late_window_during_lock_vetoes_layout(self):
        self.save(tiled_rows(boxes))
        self.locked = True

        def unlock():
            if self.launches and self.locked:
                self.live.append(client(9, name="Other"))
                self.locked = False
                self.events.append(b"activewindowv2>>9\n")

        self.on_wait = unlock
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(self.actions, [])

    def test_unknown_lock_state_is_not_unlocked(self):
        self.save(tiled_rows(boxes))
        self.locked = None
        self.run_restore()
        self.assertEqual(self.actions, [])

    def test_focus_must_belong_to_verified_window(self):
        self.save(tiled_rows(boxes))
        query = restore["query"]
        stale = dict(client(401, 401), stableId="abcd")
        with patch.dict(restore["restore_layouts"].__globals__,
                        query=lambda key: stale if key == "activewindow" else query(key)):
            self.run_restore()
        self.assertEqual(self.actions, [])

    def test_lock_timeout_never_applies_layout(self):
        self.save(tiled_rows(boxes))
        self.locked = True
        self.run_restore()
        self.assertEqual(self.now, 1.25 + 60)
        self.assertEqual(self.actions, [])

    def test_unlocked_without_focus_expires_at_original_deadline(self):
        self.save(tiled_rows(boxes))
        self.focus_ready = False
        self.run_restore()
        self.assertEqual(self.now, 1.25 + 18)
        self.assertEqual(self.actions, [])

    def test_reload_while_locked_cancels_layout(self):
        self.save(tiled_rows(boxes))
        self.locked = True
        self.on_wait = lambda: self.events.append(b"configreloaded>>\n") if self.launches else None
        with self.assertRaises(ValueError):
            self.run_restore()
        self.assertEqual(self.actions, [])

    def test_mixed_workspace_with_one_native_service_per_app(self):
        self.apps["editor"] = app("Editor.desktop", "Editor", "editor")
        self.save(tiled_rows(boxes, ["Editor"] + ["Alacritty"] * 4))
        self.on_launch = lambda pid: self.live.append(client(pid, pid, "Editor" if pid == 401 else "Alacritty"))
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(sum("preselect" in code for code in self.actions), 1)

    def test_nested_layout_ignores_other_workspaces_and_preserves_native_launch(self):
        self.apps.update({"editor": app("Editor.desktop", "Editor", "editor"),
                          "brave-origin": app("brave-origin.desktop", "brave-origin", "brave-origin", " %U")})
        self.live = [dict(client(i), workspace={"address": str(i)}) for i in (2, 3)]
        self.live.append(dict(client(4, name="Other"), workspace={"address": "4"}))
        other = row.format("Alacritty", 0, 2) + row.format("Alacritty", 0, 3) + row.format("Other", 0, 4)
        self.save(other + tiled_rows(boxes[1:] + boxes[:1], ["Editor"] + ["Alacritty"] * 3 + ["Brave-Origin"]))

        def open_app(pid):
            argv = self.launches[-1]
            name = "Editor" if "Editor.desktop" in argv else "Brave-Origin" if "brave-origin" in argv else "Alacritty"
            self.live.append(dict(client(pid, pid, name), xwayland=name == "Editor"))

        self.on_launch = open_app
        original = restore["read_text"]
        def read(path, limit):
            if path.name == "cgroup":
                return "0::/session/" + next(unit for unit, pid in self.units.items() if pid == int(path.parent.name))
            return original(path, limit)

        with patch.dict(restore["restore"].__globals__, read_text=read):
            self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(sum("--restore-last-session" in cmd for cmd in self.launches), 1)
        self.assertEqual(len(self.actions), 1)
        self.assertIn('{5,1,"r",938}', self.actions[0])
        for i in (2, 3, 4):
            self.assertNotIn(f'"address:{hex(i)}"', self.actions[0])

    def test_empty_login_binds_each_new_terminal_to_one_saved_slot(self):
        self.apps.update({"codeblocks": app("codeblocks.desktop", None, "env", " X=1 codeblocks %F"),
                          "brave-origin": app("brave-origin.desktop", "Brave-Origin", "brave-origin", " %U"),
                          "com.example.editor": app("com.example.Editor.desktop", None, "open-url", " %U")})
        full = "W\t{}\t0\t{}\teDP-1\t14\t48\t1892\t1024\t0\t0\t0\t0\n"
        rows = tiled_rows(saved_four, four_apps).splitlines(keepends=True)
        self.save(full.format("Alacritty", "special:tools") + full.format("Alacritty", 3) + rows[0]
                  + full.format("com.example.Editor", 2) + "".join(rows[1:]))
        original = restore["read_text"]

        def read(path, limit):
            if path.name == "stat":
                return "900 (browser) S 407 0 0"
            if path.name == "cgroup":
                return "0::/session/" + next(unit for unit, pid in self.units.items() if pid == 405)
            return original(path, limit)

        def launch(pid):
            name = {405: "Codeblocks", 406: "com.example.Editor", 407: "Brave-Origin"}.get(pid, "Alacritty")
            self.live.append(dict(client(pid, 900 if pid == 407 else pid, name), xwayland=pid == 405))

        def place(saved, owned):
            w = next(w for w in self.live if w["stableId"] == owned["stableId"])
            w["workspace"]["address"] = saved.workspace

        self.on_launch = launch
        with patch.dict(restore["restore"].__globals__, placement=place, read_text=read):
            self.run_restore()
        self.assertEqual(len(self.launches), 7)
        self.assertEqual([w["workspace"]["address"] for w in self.live],
                         ["special:tools", "3", "1", "1", "1", "2", "1"])
        self.assertEqual(len(self.actions), 1)
        self.assertIn('{2,1,"r",923},{1,4,"d",504},{4,3,"r",465}', self.actions[0])
        for i in (401, 402, 406):
            self.assertNotIn(f'"address:{hex(i)}"', self.actions[0])

    def test_native_handoff_does_not_grant_layout_ownership(self):
        self.apps["editor"] = app("Editor.desktop", "Editor", "editor")
        self.save(tiled_rows(boxes, ["Editor"] + ["Alacritty"] * 4))
        self.on_launch = lambda pid: self.live.append(client(1, 999, "Editor") if pid == 401 else client(pid, pid))
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(self.actions, [])

    def test_brave_wrapper_requires_a_unique_new_child_of_the_service(self):
        self.apps["brave-origin"] = app("brave-origin.desktop", "Brave-Origin", "brave-origin", " %U")
        self.save(tiled_rows(boxes, ["Brave-Origin"] + ["Alacritty"] * 4))
        original = restore["read_text"]
        for parent, count, expected in [(401, 1, 1), (77, 1, 0), (401, 2, 0)]:
            def read(path, limit):
                if path.name == "stat":
                    self.assertEqual(path.parent.parent, Path("/proc"))
                    return f"{path.parent.name} (browser (helper)) S {parent} 0 0"
                return original(path, limit)

            def launch(pid):
                if pid == 401:
                    self.live.extend(client(i, 600+i, "Brave-Origin") for i in range(1, count+1))
                else:
                    self.live.append(client(pid, pid))

            self.on_launch = launch
            with self.subTest(parent=parent, count=count):
                with patch.dict(restore["restore"].__globals__, read_text=read):
                    self.run_restore()
                self.assertEqual(len(self.launches), 5)
                self.assertEqual(len(self.actions), expected)
                for collection in (self.units, self.actions, self.launches, self.live):
                    collection.clear()
                (self.root / "rice-session-restore.lock").unlink()

    def test_x11_tile_needs_known_xres_backend_and_own_cgroup(self):
        self.apps["editor"] = app("Editor.desktop", "Editor", "editor")
        self.save(tiled_rows(boxes, ["Editor"] + ["Alacritty"] * 4))
        self.on_launch = lambda pid: self.live.append(dict(client(1, pid, "Editor"), xwayland=True)
                                                      if pid == 401 else client(pid, pid))
        original = restore["read_text"]
        for self.version, correct, expected in (("0.57.2", True, 1), ("0.57.2", False, 0), ("other", True, 0)):
            def read(path, limit):
                if path.name != "cgroup":
                    return original(path, limit)
                self.assertEqual(path, Path("/proc/401/cgroup"))
                return "0::/user.slice/" + (next(iter(self.units)) if correct else "another.service")

            with self.subTest(version=self.version, matches=correct):
                with patch.dict(restore["restore"].__globals__, read_text=read):
                    self.run_restore()
                self.assertEqual(len(self.launches), 5)
                self.assertEqual(len(self.actions), expected)
                for collection in (self.units, self.actions, self.launches, self.live):
                    collection.clear()
                (self.root / "rice-session-restore.lock").unlink()

    def test_inactive_workspace_is_not_forced(self):
        self.save(tiled_rows(boxes))
        self.monitors[0]["activeWorkspace"]["address"] = "2"
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(self.actions, [])
        self.assertLessEqual(self.now, 19.25)

    def test_final_membership_is_checked_after_the_last_native_launch(self):
        self.apps["editor"] = app("Editor.desktop", "Editor", "editor")
        self.save(tiled_rows(boxes, ["Alacritty"] * 4 + ["Editor"]))
        def close_first(pid):
            if pid == 405:
                self.live.pop(0)
            self.live.append(client(pid, pid, "Editor" if pid == 405 else "Alacritty"))
        self.on_launch = close_first
        self.run_restore()
        self.assertEqual(len(self.launches), 5)
        self.assertEqual(self.actions, [])

    def test_activate_during_restore(self):
        self.save(tiled_rows(boxes))
        self.monitors[0]["activeWorkspace"]["address"] = "2"
        def activate():
            if self.launches:
                self.monitors[0]["activeWorkspace"]["address"] = "1"
                self.events.append(b"workspace>>1\n")
        self.on_wait = activate
        self.run_restore()
        self.assertEqual(self.monitors[0]["activeWorkspace"]["address"], "1")
        self.assertEqual(len(self.actions), 1)

    def test_ambiguous_service_with_two_windows(self):
        self.on_launch = lambda pid: self.live.extend([client(7, pid), client(8, pid)])
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_xwayland_pid_is_not_ownership(self):
        self.on_launch = lambda pid: self.live.append(dict(client(pid, pid), xwayland=True))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_service_pid_changed_while_waiting(self):
        def change_pid():
            if self.launches:
                self.pid += 1
                self.units[next(iter(self.units))] = self.pid
                self.live.append(client(self.pid, self.pid))
                self.events.append(b"openwindow>>test\n")
        self.on_launch = lambda pid: None
        self.on_wait = change_pid
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_missing_workspace_cannot_be_placed(self):
        self.on_launch = lambda pid: self.live.append(dict(client(pid, pid), workspace={}))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_occupant_closed_by_user_stays_closed(self):
        self.live = [client(1)]
        self.on_launch = lambda pid: self.live.__setitem__(0, client(pid, pid))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)

    def test_in_flight_monitor_removal(self):
        def unplug(pid):
            self.live.append(client(pid, pid))
            self.monitors.clear()
            self.events.append(b"monitorremoved>>eDP-1\n")
        self.on_launch = unplug
        with self.assertRaises(ValueError):
            self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_reused_address_after_close_is_not_owned(self):
        self.live = [client(1)]
        self.on_launch = lambda pid: self.live.__setitem__(0, dict(client(pid, pid), address="0x1"))
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_reentrant_and_repeated_requests(self):
        def concurrent(pid):
            self.run_restore()
            self.live.append(client(pid, pid))
        self.on_launch = concurrent
        self.run_restore()
        self.run_restore()
        self.assertEqual(len(self.launches), 3)
        self.assertEqual(len(self.actions), 3)

    def test_partial_success_then_no_window_and_late_arrival(self):
        self.on_launch = lambda pid: self.live.append(client(pid, pid)) if pid == 401 else None
        self.run_restore()
        self.live.append(client(402, 402))
        self.run_restore()
        self.assertEqual(len(self.launches), 2)
        self.assertEqual(len(self.actions), 1)

    def test_launch_failure_does_not_retry(self):
        def fail(pid):
            raise subprocess.CalledProcessError(1, "uwsm")
        self.on_launch = fail
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_restore()
        self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_no_monitor(self):
        self.monitors = []
        self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_reload_while_waiting(self):
        self.on_launch = lambda pid: self.events.append(b"configreloaded>>\n")
        with self.assertRaises(ValueError):
            self.run_restore()
        self.assertEqual(len(self.launches), 1)
        self.assertEqual(self.actions, [])

    def test_ipc_disconnect_during_grace(self):
        self.events.append(b"")
        with self.assertRaises(ValueError):
            self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_global_deadline_prevents_more_dispatches(self):
        self.save(row.format("Alacritty", 0, 2) * 20)
        def slow_start(pid):
            self.now += 1.5
            self.live.append(client(pid, pid))
        self.on_launch = slow_start
        self.run_restore()
        self.assertEqual(self.now, 1.25 + 18)
        self.assertEqual(len(self.launches), 12)
        self.assertEqual(len(self.actions), 11)

    def test_failed_autostart_query_cannot_be_treated_as_empty(self):
        def timeout():
            raise subprocess.TimeoutExpired("systemctl", 2)
        with patch.dict(restore["restore"].__globals__, autostart=timeout):
            with self.assertRaises(subprocess.TimeoutExpired):
                self.run_restore()
        self.assertEqual((self.launches, self.actions), ([], []))

    def test_duplicate_or_incomplete_identity(self):
        for invalid in (dict(client(2), stableId="00000001"), dict(client(2), address="0x1"),
                        dict(client(2), pid=0), dict(client(2), stableId=""), dict(client(2), address="bad")):
            with self.subTest(invalid=invalid):
                self.live = [client(1), invalid]
                with self.assertRaises(ValueError):
                    self.run_restore()
                self.assertEqual((self.launches, self.actions), ([], []))
                (self.root / "rice-session-restore.lock").unlink()


if __name__ == "__main__":
    unittest.main()
