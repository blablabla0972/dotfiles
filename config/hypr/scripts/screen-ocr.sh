#!/usr/bin/env bash
set -euo pipefail
umask 077
case ${1:-ocr} in
    ocr) title="OCR · Việt / Anh"; reader=(tesseract stdin stdout -l vie+eng) ;;
    qr) title="QR"; reader=(zbarimg --quiet --raw --nodbus --set '*.disable' --set qrcode.enable -) ;;
    *) exit 2 ;;
esac
notify() { timeout 3 notify-send --app-name="Rice Shell" "$title" "$1" 9>&- || true; }
fail() { notify "$1"; exit 1; }

exec 9>"${XDG_RUNTIME_DIR:?}/hypr-screenshot-region.lock"
flock -n 9 || exit 0
for cmd in slurp grim "${reader[0]}" wl-copy; do
    command -v "$cmd" >/dev/null || fail "Thiếu lệnh $cmd."
done
rect=$(slurp) || { [[ $? == 1 ]] && exit 0; fail "Không chọn được vùng."; }
[[ $rect =~ ^-?[0-9]+,-?[0-9]+\ [1-9][0-9]*x[1-9][0-9]*$ ]] || fail "Vùng chọn không hợp lệ."
# Do not persist screenshots, expose private text in notifications or open URLs.
text=$(timeout 8 grim -g "$rect" - | timeout 25 "${reader[@]}" 2>/dev/null) ||
    fail "Không đọc được vùng chọn. Kiểm tra dữ liệu nhận dạng hoặc thử lại."
[[ $text == *[![:space:]]* ]] || fail "Không tìm thấy nội dung."
printf '%s' "$text" | timeout 5 wl-copy --type 'text/plain;charset=utf-8' 9>&- ||
    fail "Không ghi được vào bộ nhớ tạm."
notify "Đã sao chép ${#text} ký tự."
