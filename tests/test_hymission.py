import shutil
import subprocess
import unittest
from pathlib import Path


@unittest.skipUnless(shutil.which("lua"), "Lua is unavailable")
class HyMissionTests(unittest.TestCase):
    def test_config_requires_the_running_commit_and_native_api(self):
        config = Path(__file__).resolve().parents[1] / "config/hypr/config/hymission.lua"
        program = r"""
local config = arg[1]
local signature, available, ready, legacy, riceBuild, motionBuild
local loads, binds, gestures, toggles = 0, 0, 0, 0
local bundle = "/test/data/hymission/abc123/"
os.getenv = function(key)
    if key == "HYPRLAND_INSTANCE_SIGNATURE" then return signature end
    if key == "XDG_DATA_HOME" then return "/test/data" end
end
io.lines = function(path)
    assert(path == "/proc/self/maps")
    return function() return nil end
end
io.open = function(path, mode)
    assert(mode == "rb")
    assert(path == bundle .. "libhymission-rice.so" or path == bundle .. "libhymission.so")
    if available and (riceBuild or path == bundle .. "libhymission.so") then
        return { close = function() end }
    end
end
package.preload["rice-theme"] = function()
    return { colors = { surface = "rgb(121318)", primary = "rgb(adc6ff)", on_surface = "rgb(e2e2e9)" } }
end
hl = {
    plugin = { load = function(path)
        assert(path == bundle .. (riceBuild and "libhymission-rice.so" or "libhymission.so"))
        loads = loads + 1
    end },
    get_loaded_plugins = function()
        return legacy and { { name = "cod29_top_edge_drag", version = "0.1.5" } } or {}
    end,
    get_config = function(key)
        assert(key == "plugin:hymission:search_enabled")
        if motionBuild then return 1 end
        error("unknown option")
    end,
    config = function(value)
        local mission = value.plugin.hymission
        assert(mission.backdrop_color == "rgba(121318d6)")
        assert(mission.show_focus_indicator == 1 and mission.focus_title_color == "rgba(00000000)")
        assert(mission.search_enabled == (motionBuild and 0 or nil))
        assert(mission.overview_live_focus == (motionBuild and 0 or nil))
        assert(mission.workspace_strip_anchor == "left")
        assert(mission.max_preview_scale == 1 and mission.workspace_overview_max_preview_scale == 1)
    end,
    bind = function(key, action)
        assert(key == "SUPER + O")
        binds = binds + 1
        action()
    end,
}
hl.plugin.hymission = {
    toggle = function() toggles = toggles + 1 end,
    gesture = function(options)
        assert(options.fingers == 4 and options.direction == "vertical" and options.action == "toggle")
        gestures = gestures + 1
    end,
}
dofile(config)
signature = "abc123_123_456"
dofile(config)
assert(loads == 0 and binds == 0 and gestures == 0)
available, legacy = true, true
dofile(config)
assert(loads == 0 and binds == 0 and gestures == 0)
ready, hl.plugin.hymission = hl.plugin.hymission, nil
legacy = false
dofile(config)
assert(loads == 1 and binds == 0 and gestures == 0)
hl.plugin.hymission = ready
dofile(config)
assert(loads == 2 and binds == 1 and gestures == 1 and toggles == 1)
riceBuild, motionBuild = true, true
dofile(config)
assert(loads == 3 and binds == 2 and gestures == 2 and toggles == 2)
"""
        result = subprocess.run(
            ["lua", "-", str(config)], input=program, text=True, capture_output=True, timeout=5
        )
        self.assertEqual(result.returncode, 0, result.stderr)
