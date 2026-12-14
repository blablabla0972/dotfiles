#!/usr/bin/env bash
set -euo pipefail

# Mission Control is a compositor-level overview, so global Hyprland binds
# remain active while it is visible. Do not mutate the underlying window
# layout when Super+D is pressed over an overview preview.
if state="$(hyprctl -j hymission-overview-state 2>/dev/null)"; then
    if jq -e '.active == true or (.phase? != null and .phase != "inactive")' \
        >/dev/null 2>&1 <<<"$state"; then
        # Let HyMission commit the selected preview, then apply the same
        # maximize mode as the normal Super+D binding. "set" is deliberate:
        # a window already maximized in its workspace must stay maximized.
        exec hyprctl dispatch 'function() hl.plugin.hymission.fullscreen({ mode = "maximized", action = "set" }) end'
    fi
fi

# Outside overview, preserve the original Super+D toggle behavior.
exec hyprctl dispatch 'hl.dsp.window.fullscreen({mode=1})'
