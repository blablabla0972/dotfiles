#!/usr/bin/env bash
set -euo pipefail
umask 077
note() {
    printf '%s\n' "$1" >&2
    timeout -k 1 3 notify-send --app-name="Rice Shell" --urgency=critical --expire-time=0 \
        "Quay màn hình" "$1" || true
}

metadata=
if [[ ${INVOCATION_ID:-} =~ ^[0-9a-f]{32}$ && -n ${XDG_RUNTIME_DIR:-} ]]; then
    metadata="$XDG_RUNTIME_DIR/rice-recording-$INVOCATION_ID.path"
fi
if [[ ${1:-} == finished ]]; then
    if [[ -f $metadata ]]; then
        IFS= read -r file < "$metadata"
        if [[ ! -s $file ]]; then
            note "Bản ghi không có dữ liệu. Kiểm tra bộ mã hóa và dung lượng đĩa: $file"
        elif [[ ${SERVICE_RESULT:-} != success ]]; then
            note "Bộ mã hóa gặp lỗi. Bản ghi có thể chưa hoàn chỉnh: $file"
        fi
        rm -f -- "$metadata"
    fi
    exit 0
fi

record() {
    local output videos recorder file
    recorder="$HOME/.local/lib/rice-shell/wf-recorder"
    if [[ ! -x $recorder ]]; then recorder=$(command -v wf-recorder) || return 1; fi
    output=$(timeout -k 1 3 hyprctl -j monitors | jq -er '.[] | select(.focused) | .name') || return 1
    videos=$(timeout -k 1 3 xdg-user-dir VIDEOS 2>/dev/null) || videos="$HOME/Videos"
    videos=${videos:-"$HOME/Videos"}
    [[ $videos == /* && $videos != *[[:cntrl:]]* ]] || return 1
    timeout -k 1 3 mkdir -p -- "$videos" || return 1
    file="$videos/Recording-$(date +%Y%m%d-%H%M%S-%N).mkv"
    if [[ -n $metadata ]]; then printf '%s\n' "$file" > "$metadata" || return 1; fi
    exec "$recorder" -o "$output" -D -r 30 -c libx264 -p preset=ultrafast \
        -f "$file"
}

record || {
    note "Không thể bắt đầu quay. Kiểm tra bộ mã hóa, màn hình đang chọn và thư mục Videos."
    exit 1
}
