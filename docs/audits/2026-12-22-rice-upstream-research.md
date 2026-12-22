# Nghiên cứu upstream cho Rice Shell

Phạm vi đối chiếu là các dự án Hyprland/Quickshell công khai, tập trung vào cách tổ chức shell, khởi động, hiệu năng, khả năng tiếp cận và kiểm thử. Các liên kết trỏ tới mã nguồn upstream để có thể kiểm tra lại khi nâng cấp.

| Dự án | Bằng chứng nguồn sơ cấp | Điểm đáng học | Trade-off |
|---|---|---|---|
| [Caelestia shell](https://github.com/caelestia-dots/shell) | [modules/session/Content.qml](https://github.com/caelestia-dots/shell/blob/main/modules/session/Content.qml), [shell.qml](https://github.com/caelestia-dots/shell/blob/main/shell.qml) | Tách module theo chức năng, session UI dùng cùng token và điều hướng bàn phím. Đây là mẫu tốt cho accessibility và ownership rõ ràng. | Phụ thuộc nhiều module và dịch vụ riêng, việc sao chép nguyên cấu trúc làm tăng chi phí tích hợp.
| [Noctalia shell](https://github.com/noctalia-dev/noctalia-shell) | [README](https://github.com/noctalia-dev/noctalia-shell#readme), [configuration schema](https://github.com/noctalia-dev/noctalia-shell/tree/main/src/config/schema), [session panel](https://github.com/noctalia-dev/noctalia-shell/tree/main/src/shell/session) | Shell có schema cấu hình và module hóa rộng, với owner rõ cho panel, session và settings. Thích hợp tham khảo lifecycle và giảm coupling giữa màn hình. | Phạm vi sản phẩm lớn hơn Rice Shell hiện tại. Chọn từng pattern nhỏ, không kéo cả framework.
| [end-4/dots-hyprland](https://github.com/end-4/dots-hyprland) | [project overview](https://github.com/end-4/dots-hyprland/blob/main/.github/README.md), [Quickshell entry point](https://github.com/end-4/dots-hyprland/blob/main/dots/.config/quickshell/ii/shell.qml), [global state](https://github.com/end-4/dots-hyprland/blob/main/dots/.config/quickshell/ii/GlobalStates.qml) | Tổ chức dotfiles đầy đủ quanh Hyprland và Quickshell, dùng panel-family loader và singleton state để cô lập lifecycle. Thuận tiện đối chiếu startup/session và fallback trên máy khác. | Nhiều script host-specific và thay đổi nhanh, nên dùng làm tham khảo vận hành hơn là API ổn định.

## Findings đối chiếu với repo này

- `docs/DEVELOPMENT.md` đã xác định `config/quickshell/rice-shell/shell.qml` là owner IPC, `services/` là owner trạng thái dùng chung và `tests/` là cổng kiểm tra. Giữ các ownership này khi tối ưu.
- Strict gate hiện tại còn ghi absolute proof roots cho clipboard, launcher và hotspot trong `rust-anything.json`. Đây là nợ portability cần xử lý trước khi coi native verification tái lập được trên clone mới.
- Ưu tiên 1 là **đo và làm gọn startup**. Bổ sung một phép đo cold-start offline cho `start-rice-shell.sh`/Quickshell, ghi thời gian tới IPC-ready và lỗi stderr. Không thay đổi thứ tự dịch vụ nếu chưa có số đo.
- Ưu tiên 2 là **reliability của lifecycle**. Mỗi service cần đường thoát rõ khi dependency thiếu, tránh tạo timer/process lặp sau reload. Thêm test cho reload hai lần và dependency vắng mặt trong harness hiện có.
- Ưu tiên 3 là **accessibility nhất quán**. Các modal nên có focus ban đầu, thứ tự phím và trạng thái reduced-motion tương tự session UI của Caelestia. Kiểm tra bằng property/QML test, không dùng screenshot làm tiêu chí duy nhất.
- Ưu tiên 4 là **testability**. Giữ logic trạng thái trong JS/service thuần để test không cần compositor. Preview Quickshell vẫn là kiểm tra tích hợp riêng theo hướng dẫn repo.

## Quyết định đề xuất

1. Loại bỏ absolute proof roots bằng fixture path repo-local hoặc tham số hóa root, rồi chạy lại cả bốn native gates trên clone sạch.
2. Tạo benchmark startup tối thiểu và ghi baseline trước mọi tối ưu.
3. Bổ sung test lifecycle cho reload, timeout và dependency unavailable.
4. Audit focus/keyboard/reduced-motion ở launcher, dashboard và session menu, tái sử dụng token hiện có.
5. Chưa nhập framework hay dependency từ upstream. Các dự án trên dùng để so sánh pattern, vì kiến trúc và phạm vi khác nhau.

## Giới hạn

Nghiên cứu dùng README và tệp nguồn public ở các URL trên. Tại thời điểm nghiên cứu, các nguồn được kiểm tra ở Caelestia `392906cbcc7a6c8397f81af1140fb23020f964d7`, Noctalia `454e206ebf0303e69e9ad491cd95cf00dbd01055` và end-4 `cbd6bd02f80547431d0e68b095f1d3ae4aeab201`. Không chạy compositor trực tiếp, không kết luận về FPS hoặc input đa màn hình. Commit upstream thay đổi theo thời gian, vì vậy cần ghim commit khi một pattern được chọn để triển khai.
