# Dynamic Island · 16/12/2026

Giữ dáng viên thuốc, cử chỉ, giao diện cổ điển và các dịch vụ của Rice. Khi ghim, mỗi thẻ vẫn nằm giữa màn hình với chiều rộng tối đa 420 px. Ẩn lịch bên cạnh và thanh lối tắt theo lựa chọn của người dùng. Người dùng chọn bổ sung màu theo bìa, xem trước thời điểm tua và phản hồi trên nút. Phương án chỉ đổi thao tác không làm rõ bản nhạc. Thay bố cục hoặc thêm thanh điều hướng thường trực sẽ chiếm thêm diện tích và đổi thói quen sử dụng.

Tham khảo [Quickintosh tại a815817](https://github.com/Quickintosh/quickintosh/tree/a815817fe46113c3d073506e9a836d97d86a9784/modules/quickintosh/island-shelf), cụ thể là ShelfMedia, ShelfArtworkTint, ShelfAudioMeter, MediaSeek và MediaTransport. Dùng lại các thành phần Qt Quick của Rice. Lấy màu từ bìa đã nạp, giữ độ tương phản chữ và trả về màu chủ đề khi không có bìa hợp lệ. Không thêm dịch vụ hoặc gửi dữ liệu ra ngoài.

Giữ thẻ mở trong lúc kéo qua mép. Chỉ đặt vị trí sau khi thả trên cùng bài và cùng trình phát. Xem trước và tên nút dùng vùng hiện có. Kiểm tra bằng Qt, Quickshell, chế độ sáng/tối, thu/phóng, màn hẹp, giảm chuyển động và đổi bài nhanh.
