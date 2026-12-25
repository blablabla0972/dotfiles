#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 || $1 != --request-id || -z $2 || -z $3 ]]; then
    echo 'Usage: apply-wallpaper.sh --request-id <id> <wallpaper>' >&2
    exit 2
fi
request_id=$2
wallpaper=$3
script="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/generate-theme.py"
backend="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-theme"
if [[ "${RICE_RUST_BACKENDS:-1}" != 0 && -x "$backend" ]]; then
    runner=("$backend")
else
    runner=(python3 "$script")
fi

# Only the transaction owner emits stdout (one JSON result). Keep diagnostics separate.
errors=$(mktemp)
trap 'rm -f -- "$errors"' EXIT
status=0
timeout --kill-after=30s 150s "${runner[@]}" --apply-wallpaper --request-id "$request_id" --json "$wallpaper" 2>"$errors" || status=$?
cat -- "$errors" >&2
if (( status == 0 )); then
    desktop="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-desktop"
    if [[ "${RICE_DESKTOP_BACKEND:-1}" != 0 && "${RICE_RUST_BACKENDS:-1}" != 0 && -x "$desktop" ]]; then
        timeout 2s "$desktop" call wallpaper stop-video >/dev/null 2>&1 || true
    fi
fi
if (( status != 0 )); then
    if command -v notify-send >/dev/null 2>&1; then
        last_line=$(tail -n 1 -- "$errors")
        notify-send -u critical -a "Wallpaper Switcher" -- "Lỗi đổi hình nền" \
            "Không thể áp dụng: ${wallpaper##*/} — ${last_line:-Transaction exited with status $status}" >/dev/null 2>&1 || true
    fi
fi
exit "$status"
