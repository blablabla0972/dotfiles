local root = os.getenv("XDG_CONFIG_HOME")
if not root or root == "" then
    local home = os.getenv("HOME")
    if not home then return end
    root = home .. "/.config"
end
if root:sub(1, 1) ~= "/" then return end

local file = io.open(root .. "/rice-settings/hypr-overrides.lua", "rb")
if not file then return end
local data = file:read(65537) or ""
file:close()
if #data > 65536 then return end

-- Read the generated literal rules without evaluating arbitrary Lua from a file.
local pattern = '^hl%.monitor%(%{output="([%w_-]+)",mode="(%d+x%d+@[%d.]+Hz)",'
    .. 'position="(%-?%d+x%-?%d+)",scale=([%d.]+),transform=([0-7])%}%)$'
local rules, used = {}, {}
local safe_scales = {[0.75]=true, [1]=true, [1.25]=true, [1.5]=true, [1.75]=true,
    [2]=true, [2.25]=true, [2.5]=true, [3]=true}
for line in data:gmatch("[^\n]+") do
    local output, mode, position, scale, transform = line:match(pattern)
    scale = tonumber(scale)
    local width, height, rate = (mode or ""):match("^(%d+)x(%d+)@(%d+%.?%d*)Hz$")
    local x, y = (position or ""):match("^(%-?%d+)x(%-?%d+)$")
    if not output or #output > 64 or used[output] or not safe_scales[scale]
        or not width or #width < 2 or #width > 5 or #height < 2 or #height > 5
        or tonumber(width) == 0 or tonumber(height) == 0 or tonumber(rate) <= 0
        or not rate:match("^%d%d?%d?%d?$") and not rate:match("^%d%d?%d?%d?%.%d%d?%d?%d?%d?%d?$")
        or math.abs(width / scale - math.floor(width / scale + 0.5)) >= 0.001
        or math.abs(height / scale - math.floor(height / scale + 0.5)) >= 0.001
        or math.abs(tonumber(x)) > 999999 or math.abs(tonumber(y)) > 999999 then
        print("Ignoring invalid Rice Settings display overrides")
        return
    end
    used[output] = {width=tonumber(width), height=tonumber(height), rate=tonumber(rate)}
    rules[#rules + 1] = {
        output = output, mode = mode, position = position, scale = scale, transform = tonumber(transform),
    }
end
local function apply(outputs)
    local present = {}
    for _, monitor in ipairs(outputs) do
        local wanted = used[monitor.name]
        if wanted then
            local offered = false
            for _, mode in ipairs(monitor.available_modes or {}) do
                if mode.width == wanted.width and mode.height == wanted.height
                    and math.abs(mode.refresh_rate - wanted.rate) < 0.008 then offered = true; break end
            end
            if not offered then
                print("Ignoring unsupported Rice Settings display mode for " .. monitor.name)
                return
            end
            present[monitor.name] = true
        end
    end
    for _, rule in ipairs(rules) do
        if present[rule.output] and not pcall(hl.monitor, rule) then
            print("Rice Settings failed to apply a display mode; restoring automatic modes")
            for output in pairs(present) do
                pcall(hl.monitor, {output=output, mode="preferred", position="auto", scale="auto"})
            end
            return
        end
    end
end
local function refresh()
    local ready, outputs = pcall(hl.get_monitors)
    if ready then apply(outputs) end
end
refresh()
hl.on("monitor.added", refresh)
