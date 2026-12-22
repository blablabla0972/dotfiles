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

## Kết quả triển khai ngày 22/12/2026

- Bốn bộ kiểm tra native chạy được từ clone mới. [Bản đồ Rust](../../rust/MAP.md#strict-verification) ghi rõ bản CLI, số ca và giới hạn của từng gate.
- Script `ready` chỉ chấp nhận IPC trả về `ok` với mã thoát 0. Bộ test mô phỏng IPC treo, IPC báo lỗi sau khi in `ok`, tiến trình đã thoát và Quickshell không tương thích.
- Đo 10 cặp khởi động trên Sway headless bằng Quickshell 0.3.2, Qt 6.12.1 và bốn binary Rust release. Từ lúc systemd chạy script đến khi IPC sẵn sàng, trung vị và P95 lần lượt là 931,3 và 1.024,3 ms với cache XDG mới, 783,7 và 809,0 ms khi dùng lại cache. Cả 20 lượt thành công. Không xóa cache kernel hay thay đổi thứ tự dịch vụ.
- Shell vẫn nhận IPC khi thiếu PipeWire và NetworkManager. Sau hai lần reload còn một worker telemetry, đã đối chiếu đường dẫn thực thi với bản release. Dừng unit không để lại tiến trình. Số màn hình ảo lần lượt là 2, 2, 1, 2 khi thêm, đổi scale, tắt và bật lại. Scale 1 và 1,5 được giữ nguyên sau khi bật lại.
- Bài đo Media và Audio chạy 1.800 giây trên PipeWire, WirePlumber và MPRIS riêng. 180 chu kỳ đổi sink và gửi sự kiện tạo 181 mẫu, 181 lượt đọc tính cả lần mở, 38–40 FD và một worker metadata xuyên suốt. Sau khi đóng hàng đợi, sự kiện mới không gây thêm lượt đọc.
- Launcher, Dashboard, Power Menu, Settings và Clipboard có kiểm tra nhãn, focus, Escape và giảm chuyển động. Settings giữ tên mục khi thu gọn và bỏ qua mục đã vô hiệu hóa khi trả focus. Clipboard thông báo mục đang chọn.
- Máy thật có một màn hình eDP-1 1920×1080, scale 1, không có lỗi cấu hình Hyprland. Chưa thử cắm rút màn hình vật lý, suspend/resume hoặc đo FPS trên GPU.

### Kết quả kiểm thử

- Cargo fmt, clippy với `-D warnings`, 17 test Rust và build release với lockfile chung đều đạt. Replay qua `rice-backends` đạt 319/319, không có fallback. NetworkManager giả đạt 46/46 kịch bản. Obligations không có mục chặn mới.
- Smoke chạy 60 test, bỏ qua 1. Full kiểm tra cú pháp, 24 bảng màu và 905 test, bỏ qua 3. Cả 228 test tập trung đều đạt. Hai test systemd bị bỏ qua trong phiên cô lập đã đạt khi chạy riêng. Sway giữ phím Escape trong lúc kéo nên chưa xác nhận được ca kéo thả đó.
- Qt 6 qmllint trả mã 0 trên bốn tệp QML đã đổi. Cả trước và sau đều có cùng 40 cảnh báo.

### Chạy lại

Đặt `RICE_TEST_QUICKSHELL` tới binary tương thích Qt và đưa Sway cùng `swaymsg` vào PATH. Bài đo khởi động cần systemd user manager. Bài đo media dùng thiết bị âm thanh ảo. Lệnh kiểm tra phần cứng chỉ đọc trạng thái phiên hiện tại.

```sh
cargo build --locked --release --workspace --manifest-path rust/Cargo.toml
bash tests/run_headless.sh startup --runs 10
python3 -B tests/media_endurance.py --cycles 180
python3 -B tests/check_hardware.py --watch-seconds 5
python3 tests/run_tests.py smoke
bash tests/run_headless.sh full
bash tests/run_headless.sh focused test_idle_telemetry test_clipboard_history test_launcher_clipboard test_launcher_files test_quicklook_jobs test_quicklook_media test_session_privacy test_hotspot_backend test_autostart_ownership test_media_queue test_media_queue_qml test_audio_pipewire test_rice_shell_lifecycle test_rice_accessibility_contract test_settings_window test_launcher_input test_dashboard_motion
```
