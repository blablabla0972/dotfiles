-- Workspace rules wiki https://wiki.hypr.land/Configuring/Basics/Workspace-Rules/
-- Add your workspace rules here. Increment the workspace number as you go. Do not have duplicate workspaces.
hl.workspace_rule({ workspace = "name:gaming", monitor = PRIMARY_MONITOR })
for index, monitor in ipairs({ MONITOR1, MONITOR2, MONITOR3 }) do
    if monitor ~= "" then
        for slot = 1, NUM_WPM do
            hl.workspace_rule({
                workspace = tostring((index - 1) * NUM_WPM + slot),
                monitor = monitor, default = slot == 1, persistent = true,
                layout = (index == 1 and slot == 5) and "scrolling" or nil,
            })
        end
    end
end
