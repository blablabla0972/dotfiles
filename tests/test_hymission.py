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
local palette = { shadow = "rgba(010203ff)", wallpaper_accent = "rgba(e4c36cff)" }
package.preload["config.colors"] = function() return palette end
local monitors = { { height = 1080, scale = 1 } }
local onLayout, mission, lastScope
local updates = 0
hl = {
    plugin = { load = function(path)
        assert(path == bundle .. (riceBuild and "libhymission-rice.so" or "libhymission.so"))
        loads = loads + 1
    end },
    get_loaded_plugins = function()
        return legacy and { { name = "cod29_top_edge_drag", version = "0.1.5" } } or {}
    end,
    get_monitors = function() return monitors end,
    on = function(event, callback)
        assert(event == "monitor.layout_changed")
        onLayout = callback
    end,
    get_config = function(key)
        if motionBuild then return 0 end
        if key == "plugin:hymission:search_enabled" then error("unknown option") end
        return nil
    end,
    config = function(value)
        mission = value.plugin.hymission
        updates = updates + 1
        assert(mission.backdrop_color == "rgba(01020392)")
        assert(mission.show_focus_indicator == 1 and mission.selected_expand_scale == 1.08)
        assert(mission.max_preview_scale == 0.98 and mission.workspace_overview_max_preview_scale == 0.98)
        assert(mission.workspace_strip_anchor == "top" and mission.workspace_strip_force_show == 1)
        assert(mission.outer_padding_left == mission.outer_padding_right)
        assert(mission.layout_engine_all == (motionBuild and "mission-control" or nil))
        assert(mission.layout_engine_onlycurrentworkspace == (motionBuild and "natural" or nil))
        assert(mission.window_decoration_enabled == (motionBuild and 0 or nil))
        assert(mission.backdrop_blur == (motionBuild and 0 or nil))
        assert(mission.search_enabled == (motionBuild and 0 or nil))
        assert(mission.overview_live_focus == (motionBuild and 0 or nil))
        assert(mission.overview_focus_follows_mouse == (motionBuild and 1 or nil))
        assert(mission.hover_relayout_animation == (motionBuild and "" or nil))
        assert(mission.hover_relayout_duration == (motionBuild and 140 or nil))
        assert(mission.hover_relayout_curve == (motionBuild and "easeOutQuint" or nil))
        assert(mission.workspace_change_keeps_overview == (motionBuild and 1 or nil))
        assert(mission.gesture_close_restores_focus == (motionBuild and 1 or nil))
        assert(mission.hide_bar_when_strip == (motionBuild and 1 or nil))
        assert(mission.hide_hyprglass_during_overview == (motionBuild and 1 or nil))
    end,
    bind = function(key, action)
        assert(key == "SUPER + O" or key == "SUPER + SHIFT + O")
        binds = binds + 1
        action()
        assert(lastScope == (key == "SUPER + SHIFT + O" and "onlycurrentworkspace" or nil))
    end,
}
hl.plugin.hymission = {
    toggle = function(scope)
        lastScope = scope
        toggles = toggles + 1
    end,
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
assert(loads == 2 and binds == 2 and gestures == 1 and toggles == 2)
assert(mission.focus_selected_color == "rgba(e4c36cff)")
assert(mission.focus_title_color == "rgb(e2e2e9)")
assert(mission.workspace_strip_active_color == "rgba(e4c36c45)")
assert(mission.workspace_strip_thickness == 108 and updates == 1)
onLayout()
assert(updates == 1)
monitors[2] = { height = 1080, scale = 1.25 }
onLayout()
assert(mission.workspace_strip_thickness == 94 and updates == 2)
monitors[2] = { height = 1440, scale = 1.600000023842 }
onLayout()
assert(mission.workspace_strip_thickness == 108 and updates == 3)
monitors[2] = nil
onLayout()
assert(updates == 3)
riceBuild, motionBuild = true, true
local theme = require("rice-theme").colors
theme.surface, theme.on_surface = "rgb(f8f8fc)", "rgb(191919)"
palette.wallpaper_accent = "rgba(242424ff)"
dofile(config)
assert(loads == 3 and binds == 4 and gestures == 2 and toggles == 4)
assert(mission.focus_title_color == theme.surface and mission.focus_selected_color == theme.surface)
assert(mission.workspace_strip_inactive_tint_color == "rgba(01020360)")
assert(mission.workspace_strip_refresh_ms > 0)
palette.wallpaper_accent = nil
dofile(config)
assert(mission.focus_selected_color == theme.primary)
"""
        result = subprocess.run(
            ["lua", "-", str(config)], input=program, text=True, capture_output=True, timeout=5
        )
        self.assertEqual(result.returncode, 0, result.stderr)
