-- Window rules wiki https://wiki.hypr.land/Configuring/Basics/Window-Rules/
local colors = require("config.colors")

-- Generic floating position
local persistentFloatApps = "^(org\\.kde\\.dolphin|org\\.kde\\.ark|org\\.pulseaudio\\.pavucontrol)$"
hl.window_rule({ match = { class = persistentFloatApps }, float = true, persistent_size = true })

-- Fast-path for modal dialogs
hl.window_rule({ match = { modal = true }, float = true, center = true })

-- Picture-in-Picture
hl.window_rule({
    match             = { title = "^([Pp]icture[-\\s]?[Ii]n[-\\s]?[Pp]icture)(.*)$" },
    float             = true,
    keep_aspect_ratio = true,
    size              = { "max(monitor_w, monitor_h)*0.25", "min(monitor_w, monitor_h)*0.25" },
    pin               = true,
})

-- Gaming
local gamingApps = "^(steam_app.*|gamescope)$"
local gamingWorkspace = "name:gaming"

-- Tag before applying static float rules. A missing XDG tag also fails a
-- negative xdg_tag match, and the title can still be empty at map time.
hl.window_rule({ match = { content = "game", modal = false }, tag = "+rice-game", workspace = gamingWorkspace })
hl.window_rule({ match = { xdg_tag = "^(.*game.*)$", modal = false }, tag = "+rice-game", workspace = gamingWorkspace, fullscreen_state = "2 2", content = "game", sync_fullscreen = true })
hl.window_rule({ match = { class = gamingApps }, workspace = gamingWorkspace })
hl.window_rule({ match = { class = "^(steam)$", title = "^(Friends List)$" }, float = true })
hl.window_rule({ match = { class = "^(steam)$", title = "^(Launching\\.{3})$" }, float = true, center = true, workspace = gamingWorkspace })
hl.window_rule({
    match = {
        class         = "^(steam_app_[0-9]+|gamescope)$",
        modal         = false,
        initial_title = "negative:^(.*\\\\home\\\\.*)$",
    },
    tag              = "+rice-game",
    content          = "game",
    decorate         = false,
    fullscreen_state = "2 2",
    size             = { "monitor_w", "monitor_h" },
    sync_fullscreen  = true,
})
-- Apps
hl.window_rule({ match = { class = "^(.*\\.exe)$", tag = "negative:rice-game" }, float = true, monitor = PRIMARY_MONITOR, center = true })
hl.window_rule({ match = { class = "^(.*[Ll]auncher.*)$", tag = "negative:rice-game" }, float = true, monitor = PRIMARY_MONITOR })
hl.window_rule({ match = { class = "^(vesktop|discord)$" }, monitor = PRIMARY_MONITOR })
hl.window_rule({ match = { class = "^(.*[Cc]alc.*)$" }, float = true, size = { "max(monitor_w, monitor_h)*0.17", "min(monitor_w, monitor_h)*0.43" } })
hl.window_rule({ match = { class = "^(org\\.kde\\.keditfiletype)$" }, float = true })
hl.window_rule({ match = { class = "^(org\\.kde\\.ark)$" }, size = { "max(monitor_w, monitor_h)*0.40", "min(monitor_w, monitor_h)*0.40" } })
hl.window_rule({ match = { class = "^(.*swash)$", title = "^(Swash)$" }, min_size = { "max(monitor_w, monitor_h)*0.35", "min(monitor_w, monitor_h)*0.35" }, float = true })
hl.window_rule({ name = "rice-settings", match = { class = "^org\\.quickshell$", title = "^Rice Settings$" }, float = true, center = true })
hl.window_rule({
    match = {
        class = "^(org\\.kde\\.dolphin)$",
        title = "negative:^(Moving.*|Create New.*|Extract.*|Compress.*|Copying.*|Progress.*|Configure.*|Properties.*|Choose\\sApplication.*)$",
    },
    float = true,
    size = { "min(monitor_w-40, max(monitor_w, monitor_h)*0.50)", "min(monitor_w, monitor_h)*0.55" },
    move = {
        "max(20, min(cursor_x - (window_w*0.50), monitor_w - window_w - 20))", -- X axis clamping
        "max(20, min(cursor_y - 50, monitor_h - window_h - 20))" -- Y axis clamping
    },
})

hl.window_rule({ match = { class = "negative:^Alacritty$" }, no_blur = true })

-- Opacity Overrides
local terminals = "^(kitty|ghostty|[Kk]onsole|gnome-terminal|xfce[0-9]?-terminal)$"

hl.window_rule({ match = { class = "^(firefox|zen|Brave-origin|brave|chromium|chrome)$" }, opacity = "1.0 override" })
hl.window_rule({
    name = "velvet-alacritty-glass",
    match = { class = "^Alacritty$" },
    opacity = "1.0 override",
    animation = "popin 98%",
    rounding = 20,
    rounding_power = 2.2,
    border_size = 3,
})
hl.window_rule({
    match = { class = "^Alacritty$", focus = true },
    border_color = { colors = { colors.wallpaper_accent or colors.primary, colors.primary }, angle = 90 },
})
hl.window_rule({
    match = { class = "^Alacritty$", focus = false },
    border_color = "rgba(00000000)",
})
hl.window_rule({ match = { class = terminals }, opacity = "1.0 override" }) -- Override opacity in favor of terminal settings for opacity. If your terminal doesn't support transparency, you can remove this rule.
hl.window_rule({ match = { class = "^(mpv|org.kde.haruna|.*plex.*|org\\.kde\\.gwenview|.*vlc.*)$" }, opacity = "1.0 override" })

-- Keep code and study surfaces readable when focus changes.
hl.window_rule({
    name = "readable-code-and-study",
    match = { class = "^(Code|code|code-oss|VSCodium|codium|codeblocks|codex-desktop|org\\.gnome\\.TextEditor|gnome-text-editor|com\\.github\\.flxzt\\.rnote)$" },
    opacity = "1.0 override 1.0 override",
})

-- Float Utility Windows
local floatApps = {
    { class = "^(kvantummanager|qt[56]ct|nwg-look)$" },
    { class = "^(org.pulseaudio.pavucontrol|blueman-manager|nm-applet|nm-connection-editor)$" },
    { title = "^(Winetricks.*|Protontricks.*)$" },
    { class = "^([Xx][Tt]erm|cb_console)$" },
}
for _, m in ipairs(floatApps) do hl.window_rule({ match = m, float = true }) end

hl.window_rule({
    match = { class = "^([Xx][Tt]erm|cb_console)$" },
    center = true,
    size = { "min(800, monitor_w-40)", "min(500, monitor_h-80)" },
})




-- Float Common Modals
local modalMatches = {
    { title = "^(Open|Authentication Required|Add Folder to Workspace|Choose Files|Save As|Confirm to replace files|File Operation Progress)$" },
    { initial_title = "^(Open File)$" },
    { class = "^([Xx]dg-desktop-portal-gtk)$" },
    { title = "^(File Upload|Choose wallpaper|Library)(.*)$" },
    { class = "^(.*dialog.*)$" },
    { title = "^(.*dialog.*)$" },
    { class = "^(hyprland-share-picker)$"},
}
for _, m in ipairs(modalMatches) do hl.window_rule({ match = m, float = true }) end

-- Ignore maximize requests from all apps. You'll probably like this.
hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

-- Fix some dragging issues with XWayland
hl.window_rule({
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },
    no_focus = true,
})

-- Fix translucent halo around XWayland popup menus (Brave/Chrome menu ...).
-- Anonymous XWayland popups get Hyprland blur+shadow on Chromium's
-- transparent shadow padding, showing wallpaper through. Make them opaque.
hl.window_rule({
    name  = "fix-xwayland-menu-halo",
    match = {
        class    = "^$",
        title    = "^$",
        xwayland = true,
        float    = true,
    },
    opacity   = "1.0 override",
    no_blur   = true,
    no_shadow = true,
    rounding  = 0,
})

-- Screenshot overlays must appear and disappear without compositor animations.
hl.layer_rule({
    name = "screenshot-overlays",
    match = { namespace = "^(hyprpicker|selection)$" },
    no_anim = true,
})

hl.layer_rule({
    name = "rice-glass",
    match = { namespace = "^(rice-(island|connectivity-menu|power-menu|window-switcher)|clipboard-history)$" },
    blur = true,
    ignore_alpha = 0.50,
})

-- These transient surfaces own their reveal and dismissal in QML.
hl.layer_rule({
    name = "rice-shell-motion",
    match = { namespace = "^(rice-(connectivity-menu|notifications|power-menu|wallpaper-switcher|window-switcher)|clipboard-history)$" },
    no_anim = true,
})

-- Animate the palette in QML and keep blur off the transparent backdrop.
hl.layer_rule({
    name = "rice-launcher",
    match = { namespace = "^rice-launcher$" },
    no_anim = true,
})

-- Reuse the wallpaper blur across frames of the animated Island.
hl.layer_rule({ match = { namespace = "^rice-island$" }, xray = true })
-- The transparent click catcher has no pixels to animate.
hl.layer_rule({ match = { namespace = "^rice-island-dismiss$" }, no_anim = true })

hl.layer_rule({
    name = "rice-tray-popups",
    match = { namespace = "^rice-bar$" },
    blur_popups = true,
})

-- Launcher results can also contain clipboard history.
hl.layer_rule({
    name = "rice-private-surfaces",
    match = { namespace = "^(rice-launcher|clipboard-history|rice-notifications)$" },
    no_screen_share = true,
})

-- Exclude the workspace selector itself from its capture.
hl.layer_rule({
    name = "cod29-workspace-capture",
    match = { namespace = "^cod29-workspace-strip$" },
    no_screen_share = true,
})
