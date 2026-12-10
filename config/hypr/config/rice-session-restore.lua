local function xdg(var, fallback)
    local path = os.getenv(var)
    return path and path:sub(1, 1) == "/" and path or os.getenv("HOME") .. fallback
end

local function quote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

local config = xdg("XDG_CONFIG_HOME", "/.config")
local state = xdg("XDG_STATE_HOME", "/.local/state") .. "/rice-session-restore"
local preferences = config .. "/rice-settings/preferences.json"
local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
local saved = false

local function output(command)
    local pipe = io.popen(command)
    if not pipe then return "" end
    local text = pipe:read("*a")
    -- Hyprland reaps children itself, so pclose does not reliably report exit status.
    pipe:close()
    return text or ""
end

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

local function capture()
    if saved or not signature or not signature:match("^[%w_%-]+$") or not opted_in() then return end
    local dir = quote(state)
    if output([[jq -e '.version == 1 and .ui.automaticSessionRestore == true' ]]
        .. quote(preferences) .. " >/dev/null && mkdir -p -m 700 -- " .. dir .. " && test -O " .. dir
        .. " && test ! -L " .. dir .. " && chmod 700 -- " .. dir .. " && printf ok") ~= "ok" then return end

    local rows = { "rice-session-v1\t" .. signature }
    for _, monitor in ipairs(hl.get_monitors()) do
        local workspace = monitor.active_workspace
        if workspace and not monitor.is_mirror then
            local special = monitor.active_special_workspace
            rows[#rows + 1] = table.concat({ "M", field(monitor.name), workspace_selector(workspace),
                monitor.focused and 1 or 0, special and workspace_selector(special) or "" }, "\t")
        end
    end

    for _, w in ipairs(hl.get_windows()) do
        local app = w.initial_class ~= "" and w.initial_class or w.class
        if w.mapped and app ~= "" and app ~= "hyprland-donate-screen" and w.workspace and w.monitor
            and not app:lower():find("quickshell", 1, true) then
            rows[#rows + 1] = table.concat({
                "W", field(app), title_hash(w.initial_title), workspace_selector(w.workspace),
                field(w.monitor.name), w.at.x - w.monitor.x, w.at.y - w.monitor.y,
                w.size.x, w.size.y, w.floating and 1 or 0, w.pinned and 1 or 0,
                w.fullscreen, w.fullscreen_client,
            }, "\t")
        end
    end

    local temp = state .. "/." .. signature
    local file = io.open(temp, "wb")
    if not file then return end
    local written = file:write(table.concat(rows, "\n"), "\n")
    local closed = file:close()
    saved = written and closed and os.rename(temp, state .. "/latest.tsv") or false
    if not saved then os.remove(temp) end
end

hl.on("hyprland.start", function()
    if opted_in() then
        hl.exec_cmd("python3 " .. quote(config .. "/hypr/scripts/session-restore.py"))
    end
end)

-- logind can stop apps before UWSM queues its logout. Capture on the first
-- unmap, while Hyprland still has that window and its layout.
hl.on("window.close", function()
    if saved or not opted_in() then return end
    local pending = output([[timeout 0.15s sh -c '
        busctl --system get-property org.freedesktop.login1 /org/freedesktop/login1 \
            org.freedesktop.login1.Manager PreparingForShutdown
        systemctl --user list-jobs --no-legend --plain \
            graphical-session.target wayland-session-shutdown.target
    ' 2>/dev/null]])
    if pending:find("b true\n", 1, true)
        or pending:find("graphical%-session%.target%s+stop")
        or pending:find("wayland%-session%-shutdown%.target%s+start") then capture() end
end)

hl.on("hyprland.shutdown", capture)

return { capture = capture }
