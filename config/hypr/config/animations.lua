-- Default curves and animations, see https://wiki.hypr.land/Configuring/Advanced-and-Cool/Animations/

-- Default beziers
hl.curve("easeOutQuint",   { type = "bezier", points = { {0.23, 1},    {0.32, 1}    } })
hl.curve("quick",          { type = "bezier", points = { {0.15, 0},    {0.1, 1}     } })

-- Shared pacing with Rice's entrances, short releases and full-screen travel.
hl.curve("release", { type = "bezier", points = { {0.28, 0}, {0.66, 0.62} } })
hl.curve("travel",  { type = "bezier", points = { {0.22, 0.70}, {0.22, 1} } })

-- Animations
hl.animation({ leaf = "global",              enabled = true, speed = 3, bezier = "quick"                 })
hl.animation({ leaf = "windows",             enabled = true, speed = 3, bezier = "easeOutQuint", style = "popin 96%" })
hl.animation({ leaf = "workspaces",          enabled = true, speed = 3.4, bezier = "travel", style = "slide" })
hl.animation({ leaf = "specialWorkspaceIn",  enabled = true, speed = 2.6, bezier = "travel", style = "slide top"})
hl.animation({ leaf = "specialWorkspaceOut", enabled = true, speed = 2, bezier = "quick", style = "slide top"})
hl.animation({ leaf = "windowsMove", enabled = true, speed = 2.2, bezier = "travel" })
hl.animation({ leaf = "windowsOut",  enabled = true, speed = 1.8, bezier = "release", style = "popin 97%" })
hl.animation({ leaf = "fadeIn",      enabled = true, speed = 1.6, bezier = "quick" })
hl.animation({ leaf = "fadeOut",     enabled = true, speed = 1.8, bezier = "release" })
hl.animation({ leaf = "fadePopups",  enabled = true, speed = 1.2, bezier = "quick" })
