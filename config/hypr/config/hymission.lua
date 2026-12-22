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
local palette = require("config.colors")
local function translucent(color, alpha)
    -- Rice supplies rgb(RRGGBB), Matugen supplies rgba(RRGGBBAA).
    return "rgba(" .. color:match("%x%x%x%x%x%x") .. alpha .. ")"
end

local function luma(color)
    local r, g, b = color:match("%((%x%x)(%x%x)(%x%x)")
    return 0.2126 * tonumber(r, 16) + 0.7152 * tonumber(g, 16) + 0.0722 * tonumber(b, 16)
end

-- The wallpaper stays dim in both themes. Use the lighter role for text.
local ink = luma(colors.on_surface) > luma(colors.surface) and colors.on_surface or colors.surface
local accent = palette.wallpaper_accent or colors.primary
if luma(accent) < 128 then accent = ink end

local options = {
    show_focus_indicator = 1,
    -- Keep the grid stable while giving the hovered preview a subtle lift.
    selected_expand_scale = 1.08,
    max_preview_scale = 0.98,
    workspace_overview_max_preview_scale = 0.98,
    outer_padding_top = 16,
    row_spacing = 32,
    workspace_strip_force_show = 1,
    workspace_strip_anchor = "top",
    workspace_strip_gap = 24,
    hide_bar_animation_blur = 0,
    backdrop_color = translucent(palette.shadow, "92"),
    focus_hover_color = translucent(ink, "aa"),
    focus_selected_thickness = 3.0,
    focus_selected_color = accent,
    focus_title_color = ink,
    workspace_strip_background_color = translucent(palette.shadow, "54"),
    workspace_strip_inactive_color = translucent(ink, "18"),
    workspace_strip_active_color = translucent(accent, "45"),
    workspace_strip_empty_color = translucent(ink, "14"),
    workspace_strip_new_color = translucent(ink, "24"),
    workspace_strip_hover_tint_color = translucent(ink, "22"),
    workspace_strip_active_tint_color = translucent(accent, "10"),
    workspace_strip_plus_color = ink,
}

-- The generic and older Rice builds expose different option sets.
local function optional(key, value)
    local ok, current = pcall(hl.get_config, "plugin:hymission:" .. key)
    if ok and current ~= nil then options[key] = value end
end
optional("layout_engine_all", "mission-control")
optional("layout_engine_onlycurrentworkspace", "natural")
optional("window_decoration_enabled", 0)
optional("backdrop_blur", 0)
optional("workspace_strip_inactive_tint_color", translucent(palette.shadow, "60"))
-- Pointer actions refresh immediately. Only periodic snapshots are throttled.
optional("workspace_strip_refresh_ms", 500)
optional("search_enabled", 0)
optional("overview_live_focus", 0)
optional("overview_focus_follows_mouse", 1)
optional("hover_relayout_animation", "")
optional("hover_relayout_duration", 140)
optional("hover_relayout_curve", "easeOutQuint")
optional("workspace_change_keeps_overview", 1)
optional("gesture_close_restores_focus", 1)
optional("hide_bar_when_strip", 1)
optional("hide_hyprglass_during_overview", 1)

-- HyMission has one set of dimensions for all outputs. Fit the shortest one.
local compact
local function applyLayout()
    local small = false
    for _, monitor in ipairs(hl.get_monitors()) do
        local height = math.floor(monitor.height / monitor.scale + 0.5)
        if height > 0 and height < 900 then
            small = true
            break
        end
    end
    if small == compact then return end
    compact = small
    options.workspace_strip_thickness = small and 94 or 108
    options.outer_padding_left = small and 22 or 36
    options.outer_padding_right = options.outer_padding_left
    options.outer_padding_bottom = small and 22 or 26
    options.column_spacing = small and 20 or 28
    hl.config({ plugin = { hymission = options } })
end
applyLayout()
hl.on("monitor.layout_changed", applyLayout)

hl.bind("SUPER + O", mission.toggle, { description = "Mission Control" })
hl.bind("SUPER + SHIFT + O", function()
    mission.toggle("onlycurrentworkspace")
end, { description = "Mission Control on current workspace" })
-- Horizontal four-finger swipes already switch workspaces.
mission.gesture({ fingers = 4, direction = "vertical", action = "toggle" })
