#!/usr/bin/env bash
set -euo pipefail

backend="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-desktop"
if [[ "${RICE_DESKTOP_BACKEND:-1}" != 0 && "${RICE_RUST_BACKENDS:-1}" != 0 && -x "$backend" ]]; then
    exec "$backend" capture "$@"
fi
fail() {
    timeout -k 0.2 1 notify-send "Ảnh chụp màn hình" "$1" 9>&- 2>/dev/null || printf '%s\n' "$1" >&2
    exit 1
}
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
    fail "Thiếu lệnh $tool."
done
tmp=$(mktemp -d "$XDG_RUNTIME_DIR/hypr-screenshot.XXXXXX")
picker= selector= pending=
stop_child() {
    local pid=$1 i
    [[ -n $pid ]] || return 0
    if kill "$pid" 2>/dev/null; then
        for ((i = 0; i < 10; i++)); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.025
        done
        if (( i == 10 )); then kill -KILL "$pid" 2>/dev/null || true; fi
    fi
    wait "$pid" 2>/dev/null || true
}
cleanup() {
    trap '' INT TERM HUP
    stop_child "$selector"
    stop_child "$picker"
    [[ -z $pending ]] || rm -f -- "$pending"
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

pictures_dir() {
    pictures=$(xdg-user-dir PICTURES 2>/dev/null) || pictures="$HOME/Pictures"
    pictures=${pictures:-"$HOME/Pictures"}
    mkdir -p -- "$pictures" || fail "Không tạo được thư mục lưu ảnh."
}

save_original() {
    output="$pictures/$(date +Screenshot-%Y%m%d-%H%M%S-%N).png"
    pending=$(mktemp -- "$pictures/.Screenshot-XXXXXXXX") || fail "Không tạo được tệp ảnh."
    mv -- "$tmp/capture.png" "$pending" || fail "Không ghi được ảnh chụp."
    # Publish on the destination filesystem only after the complete image is present.
    mv -nT -- "$pending" "$output" && [[ ! -e $pending ]] || fail "Không lưu được ảnh vào $output."
    pending=
}

if [[ $mode == full ]]; then
    timeout -k 1 8 grim -l 0 "$tmp/capture.png" 9>&- || fail "Không chụp được màn hình."
    pictures_dir
    satty --filename "$tmp/capture.png" --copy-command wl-copy \
        --output-filename "$pictures/Screenshot-%Y%m%d-%H%M%S-%f.png" \
        --actions-on-enter save-to-clipboard 9>&- || {
            save_original
            fail "Trình chỉnh sửa ảnh gặp lỗi. Đã lưu ảnh gốc tại $output."
        }
    exit
fi

hyprpicker -r -z -d 9>&- >/dev/null 2>&1 & picker=$!
for ((attempt = 0; attempt < 40; attempt++)); do
    kill -0 "$picker" 2>/dev/null || fail "Không thể đóng băng màn hình."
    layers=$(timeout -k 0.2 1 hyprctl -j layers 9>&-) || fail "Hyprland không trả lời."
    jq -e --argjson pid "$picker" \
        'length > 0 and all(.[]; any(.levels[][]; .pid == $pid and .namespace == "hyprpicker" and .alpha >= 0.99))' <<< "$layers" >/dev/null && break
    sleep 0.025
done
(( attempt < 40 )) || fail "Hết thời gian chờ đóng băng màn hình."
# A mapped freeze layer can precede its first image buffer.
sleep 0.08
slurp -b '#18161188' -s '#e6c57222' -c '#e6c572ff' -w 2 9>&- > "$tmp/geometry" & selector=$!
status=0
wait "$selector" || status=$?
selector=
(( status == 1 )) && exit 0
(( status == 0 )) || fail "Trình chọn vùng gặp lỗi."
IFS= read -r geometry < "$tmp/geometry" && [[ -n $geometry ]] || exit 0
kill -0 "$picker" 2>/dev/null || fail "Lớp đóng băng màn hình đã đóng."
timeout -k 1 8 grim -l 0 -g "$geometry" "$tmp/capture.png" 9>&- || fail "Không chụp được vùng đã chọn."
stop_child "$picker"
picker=
pictures_dir
save_original
copy_status=0
timeout -k 1 5 wl-copy --type image/png < "$output" 9>&- || copy_status=$?
if script=$(readlink -f -- "${BASH_SOURCE[0]}"); then
    python3 -B "${script%/*}/../../quickshell/rice-shell/services/capture_result.py" \
        emit screenshot "$output" 9>&- >/dev/null 2>&1 || true
fi
(( copy_status == 0 )) || fail "Đã lưu $output nhưng không sao chép được vào clipboard."
