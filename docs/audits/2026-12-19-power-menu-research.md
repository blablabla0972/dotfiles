# Menu nguồn Hyprland · Super + Alt + C

| Dự án | Cách triển khai |
|---|---|
| [wlogout](https://github.com/ArtsyMacaw/wlogout#readme) | [Tệp layout](https://github.com/ArtsyMacaw/wlogout/blob/master/layout) gán phím riêng cho sáu nút. Có thể đổi giao diện qua CSS. Esc đóng menu. |
| [Caelestia](https://github.com/caelestia-dots/shell/blob/main/modules/session/Content.qml#L20-L130) | Các nút xếp dọc, liên kết bằng phím ↑/↓. Nút đang chọn đổi màu nền, màu biểu tượng và độ bo góc. Mục đăng xuất nhận tiêu điểm đầu tiên. Esc đóng menu. |
| [Noctalia](https://github.com/noctalia-dev/noctalia-shell#readme) | Bảng phiên làm việc dùng chung hệ thống giao diện với thanh trạng thái, màn hình khóa và trung tâm điều khiển. |

## Đề xuất cho menu hiện tại

- Giữ nguyên các hành động và lệnh hiện có. Dùng một bảng ở giữa màn hình, căn đều biểu tượng và nhãn, lấy màu cùng độ bo góc từ giao diện máy.
- Đặt tiêu điểm ban đầu ở **Khóa** nếu có, nếu không thì ở **Hủy**. Dùng viền và nền để phân biệt mục đang chọn. Thứ tự di chuyển bằng phím phải khớp bố cục.
- Với **Đăng xuất**, **Khởi động lại** và **Tắt máy**, hiện tên hành động cần xác nhận, mặc định chọn **Hủy**. Bỏ qua sự kiện lặp khi giữ Enter. Esc hủy xác nhận, nhấn thêm lần nữa để đóng menu.
