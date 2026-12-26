#!/usr/bin/env bash
set -euo pipefail

config_home=${XDG_CONFIG_HOME:-"$HOME/.config"}
rice_config="$config_home/quickshell/rice-shell"
repo="$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../../.."
backend_dir="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}"

case "${1:-start}" in
    session)
        # Existing linked checkouts can pick up this script before the new target link.
        # The activation environment import in autostart.lua runs asynchronously.
        if [[ ! -e "$config_home/systemd/user/graphical-session.target.wants/hypridle.service" ]]; then
            systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE &&
                systemctl --user start hypridle.service ||
                printf 'Check idle locking with systemctl --user status hypridle.service.\n' >&2
        fi
        # The compositor plugin and thumbnail cache are independent of shell restarts.
        if ! hyprctl plugin list | grep -q 'Plugin cod29_top_edge_drag '; then
            version=$(hyprctl -j version) || version='{}'
            commit=$(jq -r '.commit // ""' <<<"$version") || commit=""
            hg=$(jq -r '.buildHyprgraphics // ""' <<<"$version") || hg=""
            candidates=("$repo/build/libcod29_top_edge_drag.so")
            if [[ $hg =~ ^([0-9]+\.[0-9]+)\. ]]; then
                candidates+=("$repo/build/libcod29_top_edge_drag-hg${BASH_REMATCH[1]}.so")
            fi
            loaded=false
            for plugin in "${candidates[@]}"; do
                [[ $commit =~ ^[0-9a-f]{40}$ && -r $plugin ]] || continue
                # The plugin's own exact API-hash check runs before its hooks.
                LC_ALL=C grep -aFq "$commit" "$plugin" || continue
                if hyprctl plugin load "$(realpath "$plugin")" >&2 &&
                    hyprctl plugin list | grep -q 'Plugin cod29_top_edge_drag '; then loaded=true; break; fi
            done
            "$loaded" || printf 'COD-29 unavailable for Hyprland %s. See docs/RESTORE.md (native runtime).\n' "${commit:-unknown}" >&2
        fi
        thumbnails="$config_home/quickshell/wallpaper-switcher/generate-thumbs.sh"
        if [[ -r "$thumbnails" ]]; then
            bash "$thumbnails" >/dev/null 2>&1 &
        fi
        ;;
    run)
        # Only Rice uses the optional notification-revision build. A Qt upgrade
        # must still allow the normal compatible runtime to start without Reply.
        runtime="$HOME/.local/lib/rice-shell/quickshell-reply-0.3.2"
        if [[ ! -x $runtime ]] || ! "$runtime" --private-check-compat >/dev/null 2>&1; then
            runtime=quickshell
            quickshell --private-check-compat
        fi
        # systemd owns the entire process group and is responsible for recovery.
        export QS_DISABLE_CRASH_HANDLER=1
        export RICE_PROFILE_SCRIPT="${RICE_PROFILE_SCRIPT:-$repo/config/hypr/scripts/rice-profile.sh}"
        # Share allocator pages across Qt's render and worker threads.
        export MALLOC_CONF="${MALLOC_CONF-narenas:8}"
        # Only the managed shell defaults to native backends; fixtures stay on Python.
        if [[ -x "$backend_dir/rice-telemetry" && -x "$backend_dir/rice-clipboard" &&
              -x "$backend_dir/rice-launcher" && -x "$backend_dir/rice-hotspot" ]]; then
            export RICE_RUST_BACKENDS="${RICE_RUST_BACKENDS:-1}"
        else
            export RICE_RUST_BACKENDS=0
        fi
        if [[ "${RICE_DESKTOP_BACKEND:-1}" != 0 && "$RICE_RUST_BACKENDS" != 0 && -x "$backend_dir/rice-desktop" ]]; then
            export RICE_DESKTOP_BACKEND=1
        else
            export RICE_DESKTOP_BACKEND=0
        fi
        unset RICE_HELPERS_BINARY RICE_PREFERENCES_BINARY RICE_WINDOW_LAYOUT_BINARY RICE_DISPLAYS_BINARY RICE_CALENDAR_BINARY RICE_SESSION_POWER_BINARY
        if [[ "$RICE_DESKTOP_BACKEND" == 1 ]] &&
            desktop_help=$("$backend_dir/rice-desktop" --help 2>/dev/null); then
            if [[ $desktop_help == *"file-tray "* && $desktop_help == *"laptop-controls "* &&
                  $desktop_help == *"capture-result "* && $desktop_help == *"media-queue "* ]]; then
                export RICE_HELPERS_BINARY="$backend_dir/rice-desktop"
            fi
            if [[ $desktop_help == *"preferences OP"* ]]; then
                export RICE_PREFERENCES_BINARY="$backend_dir/rice-desktop"
            fi
            if [[ $desktop_help == *"window-layout OP"* ]]; then
                export RICE_WINDOW_LAYOUT_BINARY="$backend_dir/rice-desktop"
            fi
            if [[ $desktop_help == *"displays OP"* ]]; then
                export RICE_DISPLAYS_BINARY="$backend_dir/rice-desktop"
            fi
            if [[ $desktop_help == *" | calendar | "* ]]; then
                export RICE_CALENDAR_BINARY="$backend_dir/rice-desktop"
            fi
            if [[ $(timeout 0.5s "$backend_dir/rice-desktop" session-restore --protocol 2>/dev/null) == rice-session-restore-v1 ]]; then
                export RICE_SESSION_POWER_BINARY="$backend_dir/rice-desktop"
            fi
        fi
        exec "$runtime" --no-duplicate --no-color --path "$rice_config"
        ;;
    wallpaper)
        export RICE_WALLPAPER_OUTPUT="${2:-}"
        if [[ "${RICE_RUST_BACKENDS:-1}" != 0 && -x "$backend_dir/rice-theme.bin" ]] &&
            "$backend_dir/rice-theme.bin" --help 2>/dev/null | grep -Fq 'rice-theme preview'; then
            export RICE_THEME_PREVIEW_BINARY="$backend_dir/rice-theme.bin"
        else
            unset RICE_THEME_PREVIEW_BINARY
        fi
        # Serialize concurrent launch requests from keyboard and shell actions.
        exec flock --nonblock --conflict-exit-code 0 --close "${XDG_RUNTIME_DIR:?}/rice-wallpaper-picker.lock" \
            quickshell --no-duplicate --path "$config_home/quickshell/wallpaper-switcher"
        ;;
    ready)
        pid=${2:?Missing Quickshell PID}
        # Query the exact executable systemd started. The PATH wrapper may
        # select a different Qt build and can report readiness for the wrong PID.
        runtime=$(readlink -e "/proc/$pid/exe" 2>/dev/null) || exit 1
        # Test doubles and older service wrappers expose their interpreter as
        # /proc/$pid/exe. Keep the generic wrapper for those, while managed
        # Quickshell processes always use their exact executable.
        [[ ${runtime##*/} == quickshell* ]] || runtime=$(command -v quickshell) || exit 1
        [[ -x $runtime ]] || exit 1
        while kill -0 "$pid" 2>/dev/null; do
            if status=$(timeout 1s "$runtime" ipc --pid "$pid" prop get rice status 2>/dev/null) && [[ $status == ok ]]; then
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
        if systemctl --user --quiet is-active rice-shell-safe.service; then
            exec hyprctl notify -1 12000 "rgb(e9a253)" "Rice Safe Mode | Super+Enter for terminal | Super+Ctrl+Shift+R to restart Rice"
        fi
        exec systemctl --user start rice-shell-safe.service
        ;;
    lock)
        exec 9>"${XDG_RUNTIME_DIR:?}/rice-lock-request.lock"
        flock -n 9 || exit 0
        if timeout 1 hyprctl -j locked | jq -e '.locked == true' >/dev/null; then exit 0; fi
        timeout 1 fcitx5-remote -c 9>&- 2>/dev/null || true
        if hyprlock 9>&-; then exit 0; fi
        msg="Couldn't lock this session. Try again or check journalctl --user -b -u hypridle.service."
        printf '%s\n' "$msg" >&2
        timeout 2 hyprctl notify -1 8000 "rgb(e9a253)" "$msg" 9>&- || true
        exit 1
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
        version=$(timeout 2 hyprctl -j version 2>/dev/null) || version='{}'
        plugins=$(timeout 2 hyprctl -j plugin list 2>/dev/null) || plugins='[]'
        commit=$(jq -r '.commit // empty' <<<"$version") || commit=""
        hg=$(jq -r '.buildHyprgraphics // empty' <<<"$version") || hg=""
        printf 'Hyprland commit: %s\nHyprgraphics (build): %s\n' "${commit:-unknown}" "${hg:-unknown}"
        for name in hymission cod29_top_edge_drag; do
            release=$(jq -er --arg name "$name" '.[] | select(.name == $name) | .version' <<<"$plugins") || release=""
            if [[ -n $release ]]; then
                printf '%s: %s\n' "$name" "$release"
                if [[ $name == cod29_top_edge_drag && $release == 0.1.5 ]]; then
                    printf 'COD-29 0.1.5 blocks Mission Control setup. Rebuild before the next login. See docs/RESTORE.md.\n'
                fi
            else
                printf '%s: unavailable; see docs/RESTORE.md (native runtime)\n' "$name"
                if [[ $name == cod29_top_edge_drag ]]; then
                    printf '  Build: %s/build/libcod29_top_edge_drag.so\n' "$(realpath "$repo")"
                elif [[ $commit =~ ^[0-9a-f]{40}$ && $hg =~ ^([0-9]+\.[0-9]+)\. ]]; then
                    printf '  Bundle: %s/hymission/%s/libhymission-rice26-hg%s.so\n' \
                        "${XDG_DATA_HOME:-$HOME/.local/share}" "$commit" "${BASH_REMATCH[1]}"
                fi
            fi
        done
        exec systemctl --user --no-pager show rice-shell.service rice-shell-safe.service hypridle.service hyprpolkitagent.service \
            -p Id -p ActiveState -p SubState -p Result -p MainPID
        ;;
    *)
        printf 'Usage: %s [start|wallpaper|safe|resume|restart|status]\n' "$0" >&2
        exit 2
        ;;
esac
