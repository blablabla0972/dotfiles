local function xdg(var, fallback)
    local path = os.getenv(var)
    return path and path:sub(1, 1) == "/" and path or os.getenv("HOME") .. fallback
end

local function quote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

local config = xdg("XDG_CONFIG_HOME", "/.config")
local helper = "/usr/bin/python3 " .. quote(config .. "/hypr/scripts/session-restore.py")
local backend = quote((os.getenv("RICE_BACKEND_DIR") or
    (os.getenv("HOME") .. "/.local/lib/rice-shell/rust-backends")) .. "/rice-desktop")
local native = os.getenv("RICE_RUST_BACKENDS") ~= "0" and os.getenv("RICE_DESKTOP_BACKEND") ~= "0"
    and os.execute('test "$(timeout 0.5s ' .. backend
        .. ' session-restore --protocol 2>/dev/null)" = rice-session-restore-v1') == true
local function session_command(args)
    if not native then return helper .. args end
    -- Retry only before the selected helper can mutate session state.
    return backend .. " session-restore" .. args
        .. '; rc=$?; case $rc in 2|126|127) exec ' .. helper .. args .. ';; *) exit "$rc";; esac'
end
local preferences = config .. "/rice-settings/preferences.json"
local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
local closing, stopping

local function opted_in()
    local file = io.open(preferences, "rb")
    if not file then return false end
    local raw = file:read(65537)
    file:close()
    return raw and #raw <= 65536 and raw:find('"automaticSessionRestore"%s*:%s*true')
end

local function field(s)
    return (s:gsub("[%%\t\r\n]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function workspace_selector(workspace)
    local prefix = (workspace.id or workspace.special) and "" or "name:"
    return field(prefix .. workspace.addressable_name)
end

local function title_hash(title)
    local hash = 2166136261
    for i = 1, #title do hash = ((hash ~ title:byte(i)) * 16777619) & 0xffffffff end
    return hash
end

local function pixel(value)
    return math.floor(value + 0.5)
end

-- One coherent view, including the PID for transient CWD resolution.
local function dump()
    local rows = { "rice-capture-v2\t" .. signature }
    for _, monitor in ipairs(hl.get_monitors()) do
        local workspace = monitor.active_workspace
        if workspace and monitor.enabled and not monitor.is_mirror then
            local width, height = monitor.width, monitor.height
            if monitor.transform % 2 == 1 then width, height = height, width end
            local special = monitor.active_special_workspace
            rows[#rows + 1] = table.concat({ "M", field(monitor.name), workspace_selector(workspace),
                monitor.focused and 1 or 0, special and workspace_selector(special) or "",
                pixel(width / monitor.scale), pixel(height / monitor.scale),
                title_hash(monitor.description or "") }, "\t")
        end
    end

    for _, w in ipairs(hl.get_windows()) do
        local app = w.initial_class ~= "" and w.initial_class or w.class
        if w.mapped and app ~= "" and app ~= "hyprland-donate-screen" and w.workspace and w.monitor
            and not app:lower():find("quickshell", 1, true) then
            rows[#rows + 1] = table.concat({
                "W", field(app), title_hash(w.initial_title), workspace_selector(w.workspace),
                field(w.monitor.name), pixel(w.at.x - w.monitor.x), pixel(w.at.y - w.monitor.y),
                pixel(w.size.x), pixel(w.size.y), w.floating and 1 or 0, w.pinned and 1 or 0,
                w.fullscreen, w.fullscreen_client, w.active and 1 or 0, w.pid,
            }, "\t")
        end
    end

    rows[#rows + 1] = "end\t" .. (#rows - 1)
    return table.concat(rows, "\n")
end

local function capture()
    if stopping or not signature or not opted_in() then return end
    stopping = true
    -- No IPC back to Hyprland while its shutdown callback is running.
    local raw = closing or dump()
    local function send(command)
        local pipe = io.popen("timeout 0.8s " .. command, "w")
        if not pipe then return end
        pipe:write(raw, "\n")
        local _, _, code = pipe:close()
        return code
    end
    if native then
        local code = send(backend .. " session-restore --capture")
        if code ~= 2 and code ~= 126 and code ~= 127 then return end
    end
    send(helper .. " --capture")
end

hl.on("hyprland.start", function()
    if opted_in() then hl.exec_cmd(session_command("")) end
end)

-- Save after quiet periods, at most 20s into a continuous burst.
local pending, burst
local function schedule()
    if stopping or not signature then return end
    if pending then
        if os.time() - burst < 15 then pending:set_timeout(5000) end
        return
    end
    burst = os.time()
    pending = hl.timer(function()
        pending, closing = nil, nil
        if not stopping and opted_in() then hl.exec_cmd(session_command(" --checkpoint")) end
    end, { timeout = 5000, type = "oneshot" })
end
hl.on("window.open", function()
    closing = nil
    schedule()
end)
for _, event in ipairs({ "window.move_to_workspace", "window.fullscreen", "window.pin",
        "window.update_state", "monitor.layout_changed", "workspace.move_to_monitor",
        "workspace.active", "workspace.special_active" }) do
    hl.on(event, schedule)
end
hl.on("window.title", function(w)
    local app = w.initial_class:lower()
    if app == "alacritty" or app == "foot" then schedule() end
end)
hl.on("window.close", function()
    -- logind may unmap clients before UWSM invokes ExecStop. No synchronous bus calls here.
    if not stopping and not closing and signature and opted_in() then closing = dump() end
    schedule()
end)
hl.on("hyprland.shutdown", capture)
return { capture = capture, dump = dump }
