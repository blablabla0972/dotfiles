# Launcher cân bằng tốc độ và độ rõ

## Phạm vi
Giữ kiến trúc Quickshell + Hyprland, palette, font, shortcut và các provider hiện có. Không thêm dependency.

## Hành vi
- Xếp hạng theo exact/prefix/fuzzy hiện có, cộng điểm nhẹ cho favorite, recency và frequency.
- Zero-state ưu tiên ứng dụng ghim và gần đây, sau đó mới đến alphabet.
- Giữ 6–8 hàng dễ quét, không đổi action semantics.

## Bề mặt
- Giữ visual world hiện tại.
- Làm hàng đang chọn và nhóm kết quả rõ hơn bằng token sẵn có.
- Giảm cạnh tranh giữa header, category và preview.

## Kiểm chứng
Chạy qmllint cho các tệp launcher, khởi động Quickshell foreground để bắt lỗi QML, và kiểm tra mở, nhập, điều hướng, chạy, đóng, favorite và recency.
