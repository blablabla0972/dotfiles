import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
SETTINGS = ROOT / "config/quickshell/rice-shell/settings"
sys.path.insert(0, str(SETTINGS))
import displays
import window_layout
sys.path.pop(0)


class DisplayRecovery(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.config = Path(temp.name)
        self.enterContext(patch.dict(os.environ, XDG_CONFIG_HOME=temp.name, HYPRLAND_INSTANCE_SIGNATURE="test"))
        self.output = dict(name="DP-1", width=1920, height=1080, refreshRate=60, scale=1,
                           dpmsStatus=True, x=0, y=0, transform=0,
                           availableModes=["1920x1080@60Hz", "1280x720@60Hz"])
        self.request = dict(name="DP-1", mode="1280x720@60Hz", scale=1)
        self.enterContext(patch.multiple(displays, hook_exists=lambda: True, config_errors=lambda: "",
                                        arm_guard=lambda _: None, inventory=lambda: [self.output]))
        self.pending = self.config / "rice-settings" / displays.PENDING
        self.queue = []

    def render(self):
        width, height, rate = displays.parse_mode(self.queue[-1]["mode"])
        self.output.update(width=width, height=height, refreshRate=rate)

    def test_delayed_preview_superseded_before_journal_removed(self):
        def verify(rule, identity, **kwargs):
            self.assertTrue(self.pending.exists())
            if rule["mode"] == self.request["mode"]:
                return False
            self.render()
            return displays.matches(self.output, rule)
        with patch.multiple(displays, apply_rule=self.queue.append, verify_rule=verify):
            with self.assertRaisesRegex(displays.Invalid, "mode_unconfirmed"):
                displays.execute("preview", self.request)
        self.assertEqual([r["mode"] for r in self.queue], ["1280x720@60Hz", "1920x1080@60Hz"])
        self.assertFalse(self.pending.exists())
        self.render()
        self.assertEqual(self.output["width"], 1920)

    def test_watcher_supersedes_orphaned_preview_before_forgetting_it(self):
        # The client died after dispatch, before the next render pre-check.
        with patch.multiple(displays, apply_rule=self.queue.append,
                            verify_rule=Mock(side_effect=SystemExit)):
            with self.assertRaises(SystemExit):
                displays.execute("preview", self.request)
        self.assertTrue(self.pending.exists())
        with patch.object(displays, "apply_rule", self.queue.append):
            self.assertEqual(displays.execute("status", {})["status"], "reverted")
        self.assertFalse(self.pending.exists())
        self.render()
        self.assertEqual(self.output["width"], 1920)

    def test_unconfirmed_rollback_keeps_journal_and_recover_can_retry(self):
        with patch.multiple(displays, apply_rule=self.queue.append, verify_rule=lambda *a, **k: False):
            with self.assertRaisesRegex(displays.Invalid, "recovery_unconfirmed"):
                displays.execute("preview", self.request)
        self.assertTrue(self.pending.exists())
        def apply(rule):
            self.queue.append(rule)
            self.render()
        with patch.object(displays, "apply_rule", apply):
            self.output.update(width=1600, height=900)
            with self.assertRaisesRegex(displays.Invalid, "external_display_change"):
                displays.execute("status", {})
            self.assertEqual(displays.execute("recover", {})["status"], "reverted")
            self.assertFalse(self.pending.exists())
            self.assertEqual(displays.execute("preview", self.request)["status"], "preview")


@unittest.skipUnless(shutil.which("lua"), "requires Lua")
class StartupOutputs(unittest.TestCase):
    def test_loader_validates_complete_batches_and_uses_automatic_on_renamed_connector(self):
        loader = ROOT / "config/hypr/config/rice-settings-outputs.lua"
        base = ROOT / "config/hypr/config/monitors.lua"
        harness = """
local loader, base = arg[1], arg[2]
local function rule(output, mode)
    return 'hl.monitor({output="'..output..'",mode="'..mode..'",position="0x0",scale=1.000000,transform=0})'
end
local function run(lines, outputs, expected, rejected)
    local calls={}
    local added
    hl={get_monitors=function() return outputs end, on=function(_,fn) added=fn end,
        monitor=function(r)
            table.insert(calls, r.mode)
            if r.output=="DP-2" and r.mode~="preferred" and rejected then error("rejected") end
        end}
    io.open=function() return {read=function() return lines end, close=function() end} end
    dofile(base)
    dofile(loader)
    assert(table.concat(calls, ",")==expected, table.concat(calls, ","))
end
local function mon(name,w,h) return {name=name,available_modes={{width=w,height=h,refresh_rate=60}}} end
local a, b = mon("DP-1",1920,1080), mon("DP-2",1280,720)
local good=rule("DP-1","1920x1080@60Hz")
run(good,{a},"preferred,1920x1080@60Hz")
run(good,{mon("eDP-2",1600,900)},"preferred")
for _,mode in ipairs({"1920x1080@..Hz","00x1080@60Hz","1920x1080@0Hz","1920x1080@30Hz"}) do
    run(good.."\\n"..rule("DP-2",mode),{a,b},"preferred")
end
run(good.."\\n"..rule("DP-2","1280x720@60Hz"),{a,b},
    "preferred,1920x1080@60Hz,1280x720@60Hz,preferred,preferred",true)
"""
        subprocess.run(["lua", "-E", "-", loader, base], input=harness, text=True, check=True,
                       capture_output=True, timeout=2, env={"XDG_CONFIG_HOME":"/unused"})

class WindowLayoutRecovery(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.enterContext(patch.dict(os.environ, XDG_CONFIG_HOME=temp.name))
        self.store = Path(temp.name) / "rice-settings"
        self.store.mkdir(mode=0o700)
        self.file = self.store / window_layout.FILENAME
        self.old = dict(inner=[6] * 4, outer=[6] * 4, border=1)
        self.new = dict(self.old, inner=[10] * 4)
        self.original = window_layout.encode(self.old)
        self.file.write_bytes(self.original)
        self.file.chmod(0o600)
        self.active = self.old
        self.enterContext(patch.multiple(window_layout, supported=lambda: True,
                                        config_errors=lambda: "", current=lambda: self.active))

    def save(self):
        return window_layout.execute("save", dict(layout=self.new, active=self.active,
                                                  revision=window_layout.revision(self.original)))

    def test_divergent_saved_and_active_are_preserved(self):
        self.active = dict(self.old, inner=[8] * 4)
        with self.assertRaises(window_layout.Conflict):
            self.save()
        self.assertEqual(self.active["inner"], [8] * 4)
        self.assertEqual(self.file.read_bytes(), self.original)

    def test_post_replace_error_restores_bytes_and_observed_layout(self):
        write = window_layout.write_member
        def write_then_fail(*args, **kwargs):
            write(*args, **kwargs)
            if args[2] == window_layout.encode(self.new):
                raise OSError("fsync")
        with patch.multiple(window_layout, write_member=write_then_fail,
                            reload=lambda value: setattr(self, "active", value)):
            with self.assertRaisesRegex(window_layout.Invalid, "layout_reverted"):
                self.save()
        self.assertEqual(self.file.read_bytes(), self.original)
        self.assertEqual(self.active, self.old)

    def test_session_only_layout_restored_without_creating_persistent_override(self):
        self.file.unlink()
        runtime = dict(self.old, inner=[8] * 4)
        self.active = runtime
        def reload(profile):
            if profile is not None:
                raise window_layout.Invalid("reload_failed")
            self.active = self.old
        def apply(*args):
            self.assertIn("top=8,right=8,bottom=8,left=8", args[-1])
            self.active = runtime
            return "ok"
        with patch.multiple(window_layout, reload=reload, command=apply):
            with self.assertRaisesRegex(window_layout.Invalid, "layout_reverted"):
                window_layout.execute("save", dict(layout=self.new, active=runtime,
                                                  revision=window_layout.revision(None)))
        self.assertFalse(self.file.exists())
        self.assertEqual(self.active, runtime)
