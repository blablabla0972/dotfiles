local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or ""
local commit = signature:match("^(%x+)_")
if not commit then return end

local dataHome = os.getenv("XDG_DATA_HOME")
if not dataHome or dataHome == "" then
    dataHome = os.getenv("HOME") .. "/.local/share"
end
local bundle = dataHome .. "/hymission/" .. commit
local path = bundle .. "/libhymission-rice.so"
local artifact
-- The running compositor can retain an older library after a package upgrade.
for line in io.lines("/proc/self/maps") do
    local abi = line:match("/libhyprgraphics%.so%.(%d+%.%d+)%.%d+")
    if abi then
        local abiPath = bundle .. "/libhymission-rice26-hg" .. abi .. ".so"
        artifact = io.open(abiPath, "rb")
        if not artifact then
            abiPath = bundle .. "/libhymission-rice-hg" .. abi .. ".so"
            artifact = io.open(abiPath, "rb")
        end
        if artifact then path = abiPath end
        break
    end
end
if not artifact then artifact = io.open(path, "rb") end
if not artifact then
    path = bundle .. "/libhymission.so"
    artifact = io.open(path, "rb")
end
if not artifact then return end
artifact:close()

-- COD-29 0.1.5 holds the render hooks until logout.
for _, plugin in ipairs(hl.get_loaded_plugins()) do
    if plugin.name == "cod29_top_edge_drag" and plugin.version == "0.1.5" then return end
end

hl.plugin.load(path)
local mission = hl.plugin.hymission
if not mission then return end

local colors = require("rice-theme").colors
local function translucent(color, alpha)
    return "rgba(" .. color:sub(5, -2) .. alpha .. ")"
end

local options = {
    show_focus_indicator = 1,
    selected_expand_scale = 1.0,
    -- Keep 1:1 live previews when there is room.
    max_preview_scale = 1.0,
    workspace_overview_max_preview_scale = 1.0,
    outer_padding_top = 10,
    outer_padding_right = 16,
    outer_padding_bottom = 14,
    outer_padding_left = 16,
    row_spacing = 14,
    column_spacing = 14,
    workspace_strip_force_show = 1,
    workspace_strip_anchor = "left",
    workspace_strip_thickness = 152,
    workspace_strip_gap = 8,
    hide_bar_animation_blur = 0,
    backdrop_color = translucent(colors.surface, "d6"),
    focus_hover_color = translucent(colors.on_surface, "75"),
    focus_selected_thickness = 2.0,
    focus_selected_color = colors.primary,
    focus_title_color = "rgba(00000000)",
    workspace_strip_background_color = translucent(colors.surface, "f2"),
    workspace_strip_inactive_color = translucent(colors.on_surface, "18"),
    workspace_strip_active_color = translucent(colors.primary, "40"),
    workspace_strip_empty_color = translucent(colors.on_surface, "18"),
    workspace_strip_new_color = translucent(colors.on_surface, "28"),
    workspace_strip_hover_tint_color = translucent(colors.on_surface, "18"),
    workspace_strip_active_tint_color = translucent(colors.primary, "22"),
    workspace_strip_plus_color = colors.on_surface,
}
local hasSearchOption, currentSearchOption = pcall(hl.get_config, "plugin:hymission:search_enabled")
if hasSearchOption and currentSearchOption ~= nil then
    options.search_enabled = 0
    options.overview_live_focus = 0
end
hl.config({ plugin = { hymission = options } })

hl.bind("SUPER + O", mission.toggle, { description = "Mission Control" })
-- Horizontal four-finger swipes already switch workspaces.
mission.gesture({ fingers = 4, direction = "vertical", action = "toggle" })
