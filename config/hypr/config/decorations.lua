-- Look and feel configuration
local colors = require("config.colors")

hl.config({
    general = {
        gaps_in = 6,
        gaps_out = { top = 6, right = 12, bottom = 6, left = 12 },
        border_size = 2,
        extend_border_grab_area = 10,
        resize_on_border = true,
    },
    render = { use_shader_blur_blend = true, new_render_scheduling = true },
    decoration = {
        dim_special = 0.3,
        rounding = 16,
        active_opacity = 1,
        inactive_opacity = 1,
        fullscreen_opacity = 1,
        blur = {
            enabled = true,
            size = 5,
            passes = 3,
            new_optimizations = true,
            ignore_opacity = true,
            xray = false,
            noise = 0.012,
            contrast = 1.096,
            brightness = 1.0,
            vibrancy = 0.2,
            vibrancy_darkness = 0.2,
            special = false,
        },
        shadow = {
            enabled = true,
            range = 24,
            render_power = 3,
            color = colors.shadow:gsub("ff%)$", "38)"),
        },
    },
})
