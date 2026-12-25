local mainMod = "SUPER"
local launchPrefix = "uwsm app -- " -- if you are not using UWSM, make this empty (e.g. "")

-- AZERTY fix: the number-row keys emit symbols (& é " ' ...) without Shift, so
-- binding to the digit characters fails. Bind by physical keycode instead.
-- Digit d -> evdev keycode: 1..9 => 10..18, 0 => 19
local function digitCode(d)
    return "code:" .. (d == 0 and 19 or (9 + d))
end

hl.config({
    binds = {
        drag_threshold = 10,
    },
})

---------------------------
---- WINDOW MANAGEMENT ----
---------------------------

-- Window manipulation
hl.bind(mainMod .. " + Q", function()
    if not hl.plugin.hymission then
        hl.dispatch(hl.dsp.window.close())
        return
    end

    -- Hovering a preview does not change focus. Snapshot both before spawning.
    local cursor = hl.get_cursor_pos()
    local focused = hl.get_active_window()
    hl.exec_cmd(('"${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/close-window-at-preview.sh" %.6f %.6f %s')
        :format(cursor.x, cursor.y, focused and focused.address or "none"))
end)
-- Toggle float window, resize to 70% and center
hl.bind(mainMod .. " + ALT + Space", function()
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))

    local w = hl.get_active_window()
    if w ~= nil and w.floating then
        local mon = hl.get_active_monitor()
        if mon ~= nil then
            local monitor_width = mon.width
            local monitor_height = mon.height
            local scale = mon.scale or 1
            local transform = mon.transform or 0

            if transform % 2 == 1 then
                monitor_width, monitor_height = monitor_height, monitor_width
            end

            local logical_width = math.floor(monitor_width / scale + 0.5)
            local logical_height = math.floor(monitor_height / scale + 0.5)
            local target_w = math.floor(logical_width * 0.7)
            local target_h = math.floor(logical_height * 0.7)

            hl.dispatch(hl.dsp.window.resize({ x = target_w, y = target_h, relative = false }))
        end
        hl.dispatch(hl.dsp.window.center())
    end
end)
hl.bind(mainMod .. " + SHIFT + Space", hl.dsp.window.center())
hl.bind(mainMod .. " + SHIFT + F",   hl.dsp.window.fullscreen({ mode = 1 }))
hl.bind(mainMod .. " + F",           hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + J",           hl.dsp.layout("togglesplit"))
for key, step in pairs({ bracketleft = "-conf", bracketright = "+conf" }) do
    hl.bind(mainMod .. " + " .. key, function()
        local workspace = hl.get_active_workspace()
        if workspace and workspace.id == 5 and not hl.get_active_special_workspace() then
            hl.dispatch(hl.dsp.layout("colresize " .. step))
        end
    end, { description = step == "+conf" and "Next column width (workspace 5)" or "Previous column width (workspace 5)" })
end
-- Show Desktop: hide all windows on the current workspace (jump to an empty workspace)
hl.bind(mainMod .. " + M",           hl.dsp.exec_cmd("~/.local/bin/toggle-desktop"))

-- Change focus
hl.bind(mainMod .. " + Left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + Right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + Up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + Down",  hl.dsp.focus({ direction = "down" }))
hl.bind("ALT + Tab",           hl.dsp.window.cycle_next())

-- Move active window around workspaces & monitors
hl.bind(mainMod .. " + SHIFT + Up",                   hl.dsp.window.move({ direction = "u" }))
hl.bind(mainMod .. " + SHIFT + Right",                hl.dsp.window.move({ direction = "r" }))
hl.bind(mainMod .. " + SHIFT + Left",                 hl.dsp.window.move({ direction = "l" }))
hl.bind(mainMod .. " + SHIFT + Down",                 hl.dsp.window.move({ direction = "d" }))
-- Move active window to workspace number (1..NUM_WPM)
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + SHIFT + " .. digitCode(key),           hl.dsp.window.move({ workspace = i }))
    hl.bind(mainMod .. " + SHIFT + CONTROL + " .. digitCode(key), hl.dsp.window.move({ workspace = "m~" .. i }))
    hl.bind(mainMod .. " + SHIFT + ALT + " .. digitCode(key),     hl.dsp.window.move({ workspace = "m~" .. i, follow = false }))
end

-- Move to monitors (when multi-monitor is present)
local monitors = { MONITOR1, MONITOR2, MONITOR3 }
for index, monitor in ipairs(monitors) do
    if monitor ~= nil and monitor ~= "" and index > 1 then
        hl.bind(mainMod .. " + CONTROL + ALT + " .. digitCode(index), hl.dsp.window.move({ monitor = monitor }))
    end
end
hl.bind(mainMod .. " + SHIFT + mouse_up",             hl.dsp.window.move({ monitor   = "-1" }))
hl.bind(mainMod .. " + SHIFT + mouse_down",           hl.dsp.window.move({ monitor   = "+1" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + Right",      hl.dsp.window.move({ workspace = "m+1" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + Left",       hl.dsp.window.move({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + mouse_up",   hl.dsp.window.move({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + mouse_down", hl.dsp.window.move({ workspace = "m+1" }))

-- Move & Resize with mouse
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Zoom
local function zoomfunction(value)
    local zoomvalue = hl.get_config("cursor:zoom_factor")
    local new_zoom = math.max(1.0, math.min(1.5, zoomvalue + value))
    if new_zoom ~= zoomvalue then
        hl.config({ cursor = { zoom_factor = new_zoom } })
    end
end
hl.bind(mainMod .. " + Minus", function() zoomfunction(-0.3) end, { repeating = true})
hl.bind(mainMod .. " + Plus", function() zoomfunction(0.3) end, { repeating = true })

--# Zoom with keypad
hl.bind(mainMod .. " + code:82", function() zoomfunction(-0.3) end, { repeating = true })
hl.bind(mainMod .. " + code:86", function() zoomfunction(0.3) end, { repeating = true })


------------------
---- LAUNCHER ----
------------------

local configHome = '"${XDG_CONFIG_HOME:-$HOME/.config}'
local qsIpc = "qs ipc -p " .. configHome .. '/quickshell/rice-shell" '
local qsRice = qsIpc .. "call rice "
local rustDesktop = '"${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-desktop" '
local riceControl = "bash " .. configHome .. '/hypr/scripts/start-rice-shell.sh" '
hl.bind(mainMod .. " + CONTROL + SHIFT + F12", hl.dsp.exec_cmd(riceControl .. "safe"), { description = "Start Rice Safe Mode" })
hl.bind(mainMod .. " + CONTROL + SHIFT + R", hl.dsp.exec_cmd(riceControl .. "restart"), { description = "Restart Rice Shell" })
hl.bind(mainMod .. " + Escape", hl.dsp.exec_cmd(
    'test "$(' .. qsRice .. 'cancelWindowSwitcher 2>/dev/null)" = true || hyprctl kill'), { description = "Cancel switcher or enter window kill mode" })
local function switchWindow(shortcut)
    return function()
        hl.dispatch(hl.dsp.global("rice:" .. shortcut))
    end
end
hl.bind(mainMod .. " + Tab",         switchWindow("window-switcher-next"), { description = "Switch to next window" })
hl.bind(mainMod .. " + SHIFT + Tab", switchWindow("window-switcher-prev"), { description = "Switch to previous window" })
-- XKB codes for both Super keys. Keep modifier events available to other shortcuts.
hl.bind("code:133", hl.dsp.global("rice:window-switcher-super-left"), { ignore_mods = true, non_consuming = true })
hl.bind("code:134", hl.dsp.global("rice:window-switcher-super-right"), { ignore_mods = true, non_consuming = true })

hl.bind(mainMod .. " + Return",     hl.dsp.exec_cmd(launchPrefix .. TERMINAL), { description = "Open terminal" })
hl.bind(mainMod .. " + E",          hl.dsp.exec_cmd(launchPrefix .. FILE_MANAGER), { description = "Open file manager" })
hl.bind(mainMod .. " + T",          hl.dsp.exec_cmd(launchPrefix .. TERMINAL), { description = "Open terminal" })
hl.bind(mainMod .. " + C",          hl.dsp.exec_cmd(launchPrefix .. CALCULATOR), { description = "Open calculator" })
hl.bind(mainMod .. " + B",          hl.dsp.exec_cmd(launchPrefix .. BROWSER), { description = "Open browser" })
hl.bind(mainMod .. " + W",          hl.dsp.exec_cmd(riceControl .. "wallpaper"), { description = "Choose wallpaper" })
hl.bind("CONTROL + SHIFT + Escape", hl.dsp.exec_cmd(launchPrefix .. TERMINAL .. " -e btop"))
hl.bind(mainMod .. " + Z",          hl.dsp.exec_cmd('test "$(' .. qsRice .. 'openSettings appearance 2>/dev/null)" = true || ' .. qsRice .. "toggleDashboard Config 2>/dev/null"))
hl.bind(mainMod .. " + F10",        hl.dsp.global("rice:tray"), { description = "Focus system tray" })
hl.bind(mainMod .. " + X",          hl.dsp.global("rice:control-center"), { description = "Control Center" })
hl.bind(mainMod .. " + D",          hl.dsp.exec_cmd("~/.config/hypr/scripts/toggle-fullscreen-unless-overview.sh"))
hl.bind(mainMod .. " + Space",      hl.dsp.exec_cmd(rustDesktop .. "call ui launcher 2>/dev/null || " .. qsRice .. "toggleLauncher 2>/dev/null"), { description = "Open launcher" })
hl.bind(mainMod .. " + period",     hl.dsp.exec_cmd(qsRice .. "toggleEmoji"), { description = "Emoji and symbols" })
hl.bind(mainMod .. " + SHIFT + slash", hl.dsp.exec_cmd(qsRice .. "openSettings keyboard#shortcuts 2>/dev/null"), {
    description = "Open keyboard shortcuts",
})
hl.bind(mainMod .. " + L",          hl.dsp.exec_cmd(riceControl .. "lock"), { description = "Lock screen" })
hl.bind(mainMod .. " + ALT + C",    hl.dsp.exec_cmd(qsRice .. "togglePowerMenu 2>/dev/null"), { description = "Power menu" })


---------------------------
---- HARDWARE CONTROLS ----
---------------------------

hl.bind("XF86Display", hl.dsp.exec_cmd(qsRice .. "openSettings display"), { description = "Open display settings" })

-- Match only active physical outputs. A headless or disabled connector must
-- never make us turn off the last usable screen.
local function external(mon)
    return mon.name:match("^DP%-") or mon.name:match("^HDMI%-") or mon.name:match("^DVI%-")
        or mon.name:match("^VGA%-")
end
local function hasExternal()
    for _, mon in ipairs(hl.get_monitors()) do
        if mon.enabled and external(mon) then return true end
    end
    return false
end
local lidClosed = false
local function panel(disabled)
    -- Merge just this flag with the existing Rice Settings mode and scale.
    hl.monitor({ output = "eDP-1", disabled = disabled })
end
local function closeLid()
    lidClosed = true
    local docked = hasExternal()
    panel(docked)
    if not docked then
        hl.exec_cmd("bash " .. configHome .. '/hypr/scripts/laptop-sleep.sh" lid')
    end
end
hl.bind("switch:on:Lid Switch", closeLid, { locked = true })
hl.bind("switch:off:Lid Switch", function()
    lidClosed = false
    panel(false)
end, { locked = true })
-- Ignore events caused by disabling the panel itself.
hl.on("monitor.added", function(mon)
    if lidClosed and mon.enabled and external(mon) then panel(true) end
end)
hl.on("monitor.removed", function(mon)
    if lidClosed and external(mon) and not hasExternal() then closeLid() end
end)
hl.on("config.reloaded", function()
    local lid = io.open("/proc/acpi/button/lid/LID0/state", "r")
    if not lid then return end
    lidClosed = (lid:read("l") or ""):match("closed") ~= nil
    lid:close()
    if lidClosed and hasExternal() then panel(true) end
end)

-- Audio (low-overhead native wpctl with reactive Quickshell OSD)
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+"),   { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%-"),   { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),         { locked = true })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),       { locked = true })

-- Media
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause 2>/dev/null"),   { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause 2>/dev/null"),   { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next 2>/dev/null"),           { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous 2>/dev/null"),   { locked = true })

-- Brightness
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl set +5% && " .. qsRice .. "brightnessChanged 2>/dev/null || true"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%- && " .. qsRice .. "brightnessChanged 2>/dev/null || true"),   { locked = true, repeating = true })

-------------------
---- UTILITIES ----
-------------------

-- Screen Capture
hl.bind(mainMod .. " + P",     hl.dsp.exec_cmd("hyprpicker -a -n"))
hl.bind("Print",               hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh"))
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh full"))
hl.bind(mainMod .. " + R", hl.dsp.exec_cmd(qsRice .. "toggleRecording full none"), { description = "Toggle recording" })
hl.bind(mainMod .. " + SHIFT + R", hl.dsp.exec_cmd(qsRice .. "toggleRecording region none"), { description = "Record a region" })
hl.bind(mainMod .. " + ALT + R", hl.dsp.exec_cmd(qsRice .. "toggleRecording full system"), { description = "Record with desktop audio" })
hl.bind(mainMod .. " + CONTROL + R", hl.dsp.exec_cmd(qsRice .. "toggleRecording full both"), { description = "Record desktop audio and microphone" })
hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd(configHome .. '/hypr/scripts/screen-ocr.sh" ocr'), { description = "Copy text from screen" })
hl.bind(mainMod .. " + SHIFT + Q", hl.dsp.exec_cmd(configHome .. '/hypr/scripts/screen-ocr.sh" qr'), { description = "Copy QR code from screen" })

-- Theming and Wallpaper
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd(riceControl .. "wallpaper"), { description = "Choose wallpaper" })

-- Clipboard
local clipboardFallback = hl.dsp.exec_cmd(
    qsIpc .. "prop get rice clipboardShortcut >/dev/null 2>&1 || (" ..
    "addr=$(hyprctl activewindow -j | jq -r .address); CLIPBOARD_FOCUS_ADDRESS=$addr qs ipc -c clipboard-history call clipboard close 2>/dev/null || CLIPBOARD_FOCUS_ADDRESS=$addr qs -c clipboard-history -n)")
hl.bind(mainMod .. " + V", function()
    hl.dispatch(hl.dsp.global("rice:clipboard"))
    hl.dispatch(clipboardFallback)
end, { description = "Clipboard history" })


-- Notifications
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd(qsRice .. "toggleNotifications 2>/dev/null"), { description = "Notifications" })

-------------------------------
---- WORKSPACES & MONITORS ----
-------------------------------

-- Focus on workspace number (1..NUM_WPM)
-- Direct (SUPER + 1, 2, 3...)
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + " .. digitCode(key),           hl.dsp.focus({ workspace = i }), { description = "Focus workspace " .. i })
    hl.bind(mainMod .. " + ALT + " .. digitCode(key),     hl.dsp.focus({ workspace = i }), { description = "Focus workspace " .. i })
    hl.bind(mainMod .. " + CONTROL + " .. digitCode(key), hl.dsp.focus({ workspace = "m~" .. i }), { description = "Focus monitor workspace " .. i })
end

-- Focus on monitors (when multi-monitor is present)
local monitors_focus = { MONITOR1, MONITOR2, MONITOR3 }
for index, monitor in ipairs(monitors_focus) do
    if monitor ~= nil and monitor ~= "" and index > 1 then
        hl.bind(mainMod .. " + CONTROL + ALT + SHIFT + " .. digitCode(index), hl.dsp.focus({ monitor = monitor }))
    end
end

-- Move to adjacent workspaces and next empty on a given monitor
hl.bind(mainMod .. " + CONTROL + Right",       hl.dsp.focus({ workspace = "m+1" }))
hl.bind(mainMod .. " + CONTROL + Left",        hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + Down",        hl.dsp.focus({ workspace = "emptym" }))

-- Scroll through existing workspaces & monitors
hl.bind(mainMod .. " + mouse_down",           hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + mouse_up",             hl.dsp.focus({ workspace = "m+1" }))
hl.bind(mainMod .. " + CONTROL + mouse_up",   hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + mouse_down", hl.dsp.focus({ workspace = "m+1" }))

-- Special workspace (scratchpad)
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special" }))
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special())

---------------------------
---- CAPS NAV (X11 fix) ----
---------------------------
-- `caps:nav` maps CapsLock to ISO_Level3_Shift, but Xwayland never binds the
-- LevelThree vmod, so X11 apps (Code::Blocks) get a plain letter + Mod5 instead
-- of an arrow. Send a real arrow key from the compositor so it works everywhere.
for key, arrow in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
    hl.bind("MOD5 + " .. key, hl.dsp.send_shortcut({ mods = "", key = arrow }), { repeating = true })
end
