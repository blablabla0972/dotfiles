#!/usr/bin/env bash
# Run once per UWSM session, also safe to re-run after installing packages.
set -eu
start() {
    local unit="rice-$1.service"
    shift
    command -v "$1" >/dev/null || return 0
    systemctl --user is-active --quiet "$unit" && return 0
    systemd-run --user --quiet --collect --unit="$unit" --slice=session.slice \
        --property=PartOf=graphical-session.target --property=Restart=on-failure \
        --property=RestartSec=3s --setenv=WAYLAND_DISPLAY --setenv=HYPRLAND_INSTANCE_SIGNATURE \
        -- "$@" || printf 'Could not start %s\n' "$unit" >&2
}

# Claim lid events only while this session is alive. Other sessions retain
# logind's normal suspend policy.
start lid systemd-inhibit --what=handle-lid-switch --mode=block --who=Rice \
    --why="Hyprland handles the laptop lid" sleep infinity
start clipboard-persist wl-clip-persist --clipboard regular --ignore-event-on-error \
    --selection-size-limit 5000000 \
    --all-mime-type-regex '(?i)^(?!(?:x-kde-passwordmanagerhint|application/x-kde-passwordmanagerhint|application/x-keepassxc-password|application/x-kde-onlyreplaceempty)$).+'
start udiskie udiskie --automount --smart-tray
config="${XDG_CONFIG_HOME:-$HOME/.config}/kanshi/config"
if [[ -r $config ]]; then start kanshi kanshi -c "$config"; fi
