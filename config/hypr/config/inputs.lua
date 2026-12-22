-- Input configuration

hl.config({
    input = {
        -- sensitivity = -0.25,
        accel_profile = "flat",
        kb_layout = "us",
        kb_options = "caps:nav",
        touchpad = {
            disable_while_typing = true,
            tap_to_click = true,
            natural_scroll = true,
            clickfinger_behavior = true,
        },
    },
    -- Uncomment the section below to enable software cursors; this can help with cursor display or behavior issues
    -- cursor = {
    --     no_hardware_cursors = 1,
    -- },
})

hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })
hl.gesture({ fingers = 3, direction = "down",       action = "close" })
hl.gesture({ fingers = 3, direction = "up",         action = "fullscreen" })
hl.gesture({ fingers = 3, direction = "left",       action = "float" })
hl.gesture({ fingers = 3, direction = "right", action = function()
    if hl.plugin.hymission then hl.plugin.hymission.toggle()
    else hl.dispatch(hl.dsp.focus({ workspace = "previous" })) end
end })
