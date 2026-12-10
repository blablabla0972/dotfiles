#!/usr/bin/env bash
set -euo pipefail

config_home=${XDG_CONFIG_HOME:-"$HOME/.config"}
rice_config="$config_home/quickshell/rice-shell"

case "${1:-start}" in
    session)
        # The compositor plugin and thumbnail cache are independent of shell restarts.
        repo="$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../../.."
        plugin="$repo/build/libcod29_top_edge_drag.so"
        if ! hyprctl plugin list | grep -q 'Plugin cod29_top_edge_drag '; then
            hg_version=$(hyprctl -j version | jq -er '.buildHyprgraphics' 2>/dev/null) || hg_version=""
            if [[ $hg_version =~ ^([0-9]+\.[0-9]+)\. ]] &&
                [[ -r "$repo/build/libcod29_top_edge_drag-hg${BASH_REMATCH[1]}.so" ]]; then
                plugin="$repo/build/libcod29_top_edge_drag-hg${BASH_REMATCH[1]}.so"
            fi
            if [[ -r "$plugin" ]]; then
                hyprctl plugin load "$(realpath "$plugin")" >&2 || :
            fi
        fi
        thumbnails="$config_home/quickshell/wallpaper-switcher/generate-thumbs.sh"
        if [[ -r "$thumbnails" ]]; then
            bash "$thumbnails" >/dev/null 2>&1 &
        fi
        ;;
    run)
        quickshell --private-check-compat
        # systemd owns the entire process group and is responsible for recovery.
        export QS_DISABLE_CRASH_HANDLER=1
        # Share allocator pages across Qt's render and worker threads.
        export MALLOC_CONF="${MALLOC_CONF-narenas:8}"
        exec quickshell --no-duplicate --no-color --path "$rice_config"
        ;;
    wallpaper)
        # Serialize concurrent launch requests from keyboard and shell actions.
        exec flock --nonblock --conflict-exit-code 0 --close "${XDG_RUNTIME_DIR:?}/rice-wallpaper-picker.lock" \
            quickshell --no-duplicate --path "$config_home/quickshell/wallpaper-switcher"
        ;;
    ready)
        pid=${2:?Missing Quickshell PID}
        while kill -0 "$pid" 2>/dev/null; do
            if [[ $(timeout 1s quickshell ipc --pid "$pid" prop get rice status 2>/dev/null) == ok ]]; then
                exit 0
            fi
            sleep 0.2
        done
        exit 1
        ;;
    start)
        if ! systemctl --user --quiet is-active rice-shell-safe.service; then
            systemctl --user start rice-shell.service
        fi
        ;;
    safe)
        exec systemctl --user start rice-shell-safe.service
        ;;
    restart|resume)
        systemctl --user reset-failed rice-shell.service
        exec systemctl --user restart rice-shell.service
        ;;
    status)
        printf 'Hyprland: %s\nRice Shell: %s\n' \
            "$(realpath "$config_home/hypr/hyprland.lua")" "$(realpath "$rice_config/shell.qml")"
        quickshell --version || :
        quickshell --private-check-compat || :
        exec systemctl --user --no-pager show rice-shell.service rice-shell-safe.service hyprpolkitagent.service \
            -p Id -p ActiveState -p SubState -p Result -p MainPID
        ;;
    *)
        printf 'Usage: %s [start|wallpaper|safe|resume|restart|status]\n' "$0" >&2
        exit 2
        ;;
esac
