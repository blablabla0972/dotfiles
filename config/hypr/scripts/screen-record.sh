#!/usr/bin/env bash
set -euo pipefail
umask 077
note() {
    printf '%s\n' "$1" >&2
    timeout -k 1 3 notify-send --app-name="Rice Shell" --urgency=critical --expire-time=0 \
        "Quay màn hình" "$1" || true
}

# The transient unit keeps wf-recorder as MainPID for Island readback. Only
# unload modules still owned by this invocation, even after a PipeWire restart.
mix="rice_record_$$"
cleanup_mix() {
    local id kind args
    while IFS=$'\t' read -r id kind args; do
        case "$kind $args" in
            "module-loopback sink=$mix "*|"module-null-sink sink_name=$mix "*)
                timeout 2 pactl unload-module "$id" >/dev/null 2>&1 || true ;;
        esac
    done < <(timeout 2 pactl list short modules 2>/dev/null | tac)
}
metadata=
# Terminals also inherit INVOCATION_ID. Only the recorder unit installs
# ExecStopPost and sets RICE_RECORD_SCRIPT for the matching finalizer.
if [[ -n ${RICE_RECORD_SCRIPT:-} && ${INVOCATION_ID:-} =~ ^[0-9a-f]{32}$ && -n ${XDG_RUNTIME_DIR:-} ]]; then
    mix="rice_record_$INVOCATION_ID"
    metadata="$XDG_RUNTIME_DIR/rice-recording-$INVOCATION_ID.path"
fi
if [[ ${1:-} == finished ]]; then
    if [[ -n $metadata && -f $metadata.mix ]]; then
        cleanup_mix
        rm -f -- "$metadata.mix"
    fi
    if [[ -f $metadata && ! -L $metadata ]]; then
        file= output=
        { IFS= read -r file && IFS= read -r output; } < "$metadata" || true
        status=failed
        if [[ ! -f $file || -L $file || ! -s $file ]]; then
            note "Bản ghi không có dữ liệu. Kiểm tra bộ mã hóa và dung lượng đĩa: $file"
        elif [[ ${SERVICE_RESULT:-} != success ]]; then
            note "Bộ mã hóa gặp lỗi. Bản ghi có thể chưa hoàn chỉnh: $file"
        else
            status=success
        fi
        backend="${RICE_BACKEND_DIR:-$HOME/.local/lib/rice-shell/rust-backends}/rice-desktop"
        if [[ "${RICE_DESKTOP_BACKEND:-1}" != 0 && "${RICE_RUST_BACKENDS:-1}" != 0 && -x "$backend" ]] &&
            "$backend" --help 2>/dev/null | grep -Fq 'capture-result'; then
            "$backend" capture-result emit recording "$file" "$INVOCATION_ID" "$output" "$status" >/dev/null 2>&1 || true
        else
            script=$(readlink -f -- "${BASH_SOURCE[0]}" || true)
            python3 -B "${script%/*}/../../quickshell/rice-shell/services/capture_result.py" \
                emit recording "$file" "$INVOCATION_ID" "$output" "$status" >/dev/null 2>&1 || true
        fi
        rm -f -- "$metadata"
    fi
    exit 0
fi

record() {
    local monitor output size videos recorder file node device low_power geometry= audio=none region=false source sink mic
    local -a extra=()
    while (($#)); do
        case $1 in
            --region) region=true ;;
            --audio|--audio=system) audio=system ;;
            --mic|--audio=mic) audio=mic ;;
            --audio=both) audio=both ;;
            *) printf 'Usage: %s [--region] [--audio=system|mic|both]\n' "$0" >&2; exit 2 ;;
        esac
        shift
    done
    local -a encoder=(-r 30 -c libx264 -p preset=ultrafast)
    recorder="$HOME/.local/lib/rice-shell/wf-recorder"
    if [[ ! -x $recorder ]]; then recorder=$(command -v wf-recorder) || return 1; fi
    if "$region"; then
        geometry=$(slurp) || { [[ $? == 1 ]] && exit 0; return 1; }
        [[ $geometry =~ ^-?[0-9]+,-?[0-9]+\ [1-9][0-9]*x[1-9][0-9]*$ ]] || return 1
        extra+=(-g "$geometry")
    fi
    # wf-recorder can fall back to a full frame for an out-of-bounds
    # rectangle. Resolve the containing logical output before passing -o.
    monitor=$(timeout -k 1 3 hyprctl -j monitors | jq -er --arg rect "$geometry" '
        ($rect | split(" ") | map(split(",")[]) | map(split("x")[]) | map(tonumber)) as $r |
        first(.[] | select(.disabled != true) |
            if $rect == "" then select(.focused)
            else ((.transform // 0) % 2 == 1) as $rotated |
                (if $rotated then [.height,.width] else [.width,.height] end) as $dim |
                select($r[0] >= .x and $r[1] >= .y and
                    $r[0] + $r[2] <= .x + ($dim[0] / .scale | floor) and
                    $r[1] + $r[3] <= .y + ($dim[1] / .scale | floor))
            end) | [.name, "\(.width)x\(.height)"] | @tsv') || return 1
    IFS=$'\t' read -r output size <<< "$monitor"
    videos=$(timeout -k 1 3 xdg-user-dir VIDEOS 2>/dev/null) || videos="$HOME/Videos"
    videos=${videos:-"$HOME/Videos"}
    [[ $videos == /* && $videos != *[[:cntrl:]]* ]] || return 1
    timeout -k 1 3 mkdir -p -- "$videos" || return 1

    # Use the display GPU for DMA-BUF. Probe a synthetic frame before creating the recording.
    for node in /sys/class/drm/card*-"$output"/device/device/drm/renderD*; do
        device=/dev/dri/${node##*/}
        [[ -c $device && -r $device && -w $device ]] || continue
        for low_power in 1 0; do
            if timeout -k 1 2 ffmpeg -nostdin -v error -vaapi_device "$device" \
                -f lavfi -i "color=size=$size:rate=60,format=bgr0" \
                -vf hwupload,scale_vaapi=format=nv12:out_range=full -frames:v 1 \
                -c:v h264_vaapi -low_power "$low_power" -qp 20 -f null - 2>/dev/null; then
                # Drop extra frames before color conversion on high-refresh displays.
                encoder=(-c h264_vaapi -d "$device" -p low_power="$low_power" -p qp=20
                    -F fps=60,scale_vaapi=format=nv12:out_range=full)
                break 2
            fi
        done
    done
    if [[ $audio != none ]]; then
        if [[ $audio != mic ]]; then
            sink=$(timeout 3 pactl get-default-sink) || return 1
            [[ -n $sink ]] || return 1
            source=$sink.monitor
        fi
        if [[ $audio != system ]]; then
            mic=$(timeout 3 pactl get-default-source) || return 1
            [[ -n $mic && $mic != *.monitor ]] || return 1
            source=$mic
        fi
        if [[ $audio == both ]]; then
            # Snapshot the devices before adding our own virtual sink.
            trap cleanup_mix EXIT
            if [[ -n $metadata ]]; then : > "$metadata.mix" || return 1; fi
            timeout 3 pactl load-module module-null-sink "sink_name=$mix" \
                sink_properties=device.description=RiceRecording >/dev/null || return 1
            for source in "$sink.monitor" "$mic"; do
                timeout 3 pactl load-module module-loopback "sink=$mix" "source=$source" \
                    latency_msec=30 >/dev/null || return 1
            done
            source=$mix.monitor
        fi
        extra+=("--audio=$source")
    fi
    file="$videos/Recording-$(date +%Y%m%d-%H%M%S-%N).mkv"
    if [[ -n $metadata ]]; then printf '%s\n' "$file" "$output" > "$metadata" || return 1; fi
    local -a command=("$recorder" -o "$output" -D "${encoder[@]}" "${extra[@]}" -f "$file")
    if [[ $audio == both && -z $metadata ]]; then
        "${command[@]}" # Keep the EXIT trap for an interactive recording.
    else
        exec "${command[@]}"
    fi
}

record "$@" || {
    note "Không thể bắt đầu quay. Chọn vùng trong một màn hình và kiểm tra âm thanh, bộ mã hóa, thư mục Videos."
    exit 1
}
