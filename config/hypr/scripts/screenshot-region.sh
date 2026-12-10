#!/usr/bin/env bash
set -euo pipefail
exec 9>"${XDG_RUNTIME_DIR:?}/hypr-screenshot-region.lock"
flock -n 9 || exit 0
mode=${1:-region}
case "$mode" in
    region) tools=(grim wl-copy hyprpicker hyprctl jq slurp) ;;
    full) tools=(grim satty wl-copy) ;;
    *) exit 2 ;;
esac
for tool in "${tools[@]}"; do
    command -v "$tool" >/dev/null && continue
    notify-send "Ảnh chụp màn hình" "Thiếu lệnh $tool."
    exit 1
done
tmp=$(mktemp -d "$XDG_RUNTIME_DIR/hypr-screenshot.XXXXXX")
trap 'kill ${selector:+"$selector"} ${picker:+"$picker"} 2>/dev/null || true; wait; rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

preview() {
    local pictures
    pictures=$(xdg-user-dir PICTURES 2>/dev/null) || pictures="$HOME/Pictures"
    pictures=${pictures:-"$HOME/Pictures"}
    mkdir -p -- "$pictures"
    satty --filename "$tmp/capture.png" --copy-command wl-copy \
        --output-filename "$pictures/Screenshot-%Y%m%d-%H%M%S-%f.png" \
        --actions-on-enter save-to-clipboard 9>&-
}

if [[ $mode == full ]]; then
    grim -l 0 "$tmp/capture.png"
    preview
    exit
fi

hyprpicker -r -z -d >/dev/null 2>&1 & picker=$!
for ((attempt = 0; attempt < 40; attempt++)); do
    kill -0 "$picker" 2>/dev/null || exit 1
    hyprctl -j layers | jq -e --argjson pid "$picker" \
        'length > 0 and all(.[]; any(.levels[][]; .pid == $pid and .namespace == "hyprpicker" and .alpha >= 0.99))' >/dev/null && break
    sleep 0.025
done
(( attempt < 40 )) || exit 1
# A mapped freeze layer can precede its first image buffer.
sleep 0.08
slurp -b '#18161188' -s '#e6c57222' -c '#e6c572ff' -w 2 > "$tmp/geometry" & selector=$!
wait "$selector" && read -r geometry < "$tmp/geometry" && [[ -n $geometry ]] || exit 0
selector=
kill -0 "$picker" 2>/dev/null || exit 1
grim -l 0 -g "$geometry" "$tmp/capture.png"
kill "$picker" 2>/dev/null
wait "$picker" 2>/dev/null || true
picker=
pictures=$(xdg-user-dir PICTURES 2>/dev/null) || pictures="$HOME/Pictures"
pictures=${pictures:-"$HOME/Pictures"}
mkdir -p -- "$pictures"
output="$pictures/$(date +Screenshot-%Y%m%d-%H%M%S-%N).png"
mv -- "$tmp/capture.png" "$output"
wl-copy --type image/png < "$output" 9>&-
