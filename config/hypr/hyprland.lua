-- CachyOS Hyprland Configuration

-- Unload cached config modules on reload
for k, _ in pairs(package.loaded) do
    if k:sub(1, 7) == "config." or k == "rice-theme" then
        package.loaded[k] = nil
    end
end

require("config.animations")
require("config.autostart")
require("config.decorations")
require("config.variables")
require("config.inputs")
require("config.binds")
require("config.misc")
require("config.monitors")
require("config.windowrules")
require("config.workspaces")

-- Apply the active Rice theme and the maximized-window accent.
require("rice-theme").apply_theme()
require("config.hymission")

-- Rice Settings loads only explicitly kept display modes after the base rules.
require("config.rice-settings-outputs")
require("config.rice-settings-window-layout")
require("config.rice-session-restore")
