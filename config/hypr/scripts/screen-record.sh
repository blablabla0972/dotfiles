#!/usr/bin/env bash
set -euo pipefail
umask 077

record() {
    local output videos recorder
    recorder="$HOME/.local/lib/rice-shell/wf-recorder"
    if [[ ! -x $recorder ]]; then recorder=$(command -v wf-recorder) || return 1; fi
    output=$(hyprctl -j monitors | jq -er '.[] | select(.focused) | .name') || return 1
    videos=$(xdg-user-dir VIDEOS 2>/dev/null) || videos="$HOME/Videos"
    videos=${videos:-"$HOME/Videos"}
    mkdir -p -- "$videos" || return 1
    exec "$recorder" -o "$output" -D -r 30 -c libx264 -p preset=ultrafast \
        -f "$videos/Recording-$(date +%Y%m%d-%H%M%S-%N).mkv"
}

record || {
    notify-send "Rice Shell" "Không thể bắt đầu quay màn hình."
    exit 1
}
