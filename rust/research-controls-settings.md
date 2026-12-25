# Nghiên cứu port các helper control và settings

## Ưu tiên port

| Ưu tiên | Helper | Nhận định |
|---|---|---|
| 1 | `settings/displays.py` | Có thể port thành backend Rust khi giữ nguyên protocol JSON và giao dịch preview 15 giây. Đây là helper có nhiều trạng thái cần đồng bộ: topology, identity, revision, guard timer, xác nhận apply và rollback. Hyprland IPC nên được gọi trực tiếp hoặc bọc bằng crate đã có, không thay đổi thao tác compositor. |
| 2 | `hypr/scripts/session-restore.py` | Đáng port nếu muốn giảm phần Python chính, nhưng là port lớn. Helper có 1.3k dòng, khôi phục app/workspace/monitor/floating/tiled layout, đợi event socket và lưu snapshot an toàn. Không thay bằng một daemon session đơn giản vì sẽ mất logic về launch an toàn, app đã chạy, browser children, layout và rolling backup. |
| 3 | `services/media_queue.py` | Hợp với backend Rust desktop đang có zbus. Port phần TrackList với ownership pinning, MPRIS owner-change, giới hạn 200 bài, watcher coalesce 80 ms, JSON-lines stdin/stdout và mã lỗi hiện có. |
| 4 | `services/laptop_controls.py` | Nhỏ và khá độc lập. Giữ CLI `status`, `vpn-on`, `vpn-off`, `airplane-on`, `airplane-off`, lock không chờ, state file lưu tên radio để chịu hotplug và rollback cả lệnh rfkill nhiều thiết bị. Tailscale hiện được gọi bằng CLI, nên port không cần nhúng client VPN. |
| 5 | `settings/preferences.py`, `settings/window_layout.py` | Logic hiện tại tập trung vào file JSON/config, revision check, validation, backup, khóa file và rollback khi reload Hyprland thất bại. Rust có thể cải thiện kiểu dữ liệu, nhưng chỉ đáng làm như một phần backend settings chung sau khi các entry point QML được chuyển cùng lúc. |

## Hợp đồng hiện tại cần giữ

- `LaptopControls.qml` gọi Python với đúng một action, nhận JSON trên stdout và dùng exit code để báo lỗi. `status` trả `vpn` và `airplane`. Chỉ bật/tắt VPN sau khi kiểm tra trạng thái Tailscale; thao tác airplane lưu danh sách `type:device` trước khi block và xác nhận trạng thái sau đó. File nguồn là `config/quickshell/rice-shell/services/laptop_controls.py`.
- `session-restore.py` được gọi từ `rice-session-restore.lua` và PowerMenu. Snapshot nằm dưới `XDG_STATE_HOME/rice-session-restore`, có lock/symlink checks, checksum/signature, backup và không lưu command line thô. Hợp đồng event socket là Hyprland `.socket2.sock`; thay đổi phải tiếp tục khôi phục qua entrypoint hiện tại. File nguồn là `config/hypr/scripts/session-restore.py`.
- `SettingsPreferences.qml` gọi `preferences.py read|update|restore|inspect|export`, gửi một request JSON trên stdin và đọc một object JSON trên stdout. Revision là optimistic concurrency token. Giữ schema version 1, defaults, validation, conflict/error strings, giới hạn 64 KiB và import/export behavior.
- `WindowLayoutStore.qml` gọi `window_layout.py read|save|reset`, gửi request JSON một dòng. Helper chỉ lưu một profile, khóa `.layout.lock`, kiểm tra revision/current state, reload config, xác nhận kết quả và rollback nếu reload hoặc xác nhận lỗi.
- `DisplayPreview.qml` gọi `displays.py` qua JSON protocol, bao gồm begin/status/revert và watcher/guard. Preview có timeout 15 giây; persist/revert phải được xác nhận bằng dữ liệu monitor thực tế. Giữ lock ordering với layout helper và các revision checks để tránh ghi đè lẫn nhau.
- `Media.qml` chạy `media_queue.py probe <bus-name>` hoặc `watch <bus-name> <unique-owner>`. Giao tiếp watch là JSON-lines. Track IDs phải là object path hợp lệ, action chỉ áp dụng cho track đang hiển thị, và phải kiểm tra MPRIS owner trước khi gọi RemoveTrack/GoTo.

## Mẫu GitHub chính chủ

- `hypr-persist` là dự án Rust độc lập cho save/restore Hyprland, khôi phục `.desktop`/Flatpak/process launch, geometry và tile layout. README mô tả daemon và lệnh rõ ràng, nhưng Rice hiện có thêm identity/signature, safe snapshot, ownership và các nhánh tương thích riêng. Chỉ nên mượn mô hình domain/tests, không thay thế trực tiếp. [ngamber/hypr-persist README](https://github.com/ngamber/hypr-persist/blob/main/README.md)
- Encore cũng là session manager cho Hyprland, có event socket, backup, monitor topology và tái tạo layout. Đây là nguồn tham chiếu tốt cho topology/layout restore. Kiểm tra license và mã cụ thể trước khi tái sử dụng. [cgranier/encore](https://github.com/cgranier/encore)
- `hyprland-rs` cung cấp API Rust typed cho dispatchers, workspace và window operations. Nó có thể giảm chuỗi dispatch dựng tay, nhưng giao diện JSON/IPC của Rice vẫn cần hỗ trợ eval/repl và event socket. [hyprland-community/hyprland-rs](https://github.com/hyprland-community/hyprland-rs)
- `mpris2-zbus` tách MPRIS Root, Player, TrackList và xử lý `NotSupported` thành `None`; phù hợp với TrackList capability probing. Rice cần bổ sung thêm owner pinning, stale-selection rejection và protocol bridge hiện có. [pop-os/mpris2-zbus](https://github.com/pop-os/mpris2-zbus)
- `rfkill-rs` đọc/ghi `/dev/rfkill` event API. Rice hiện gọi `rfkill --json`, lưu tên radio qua hotplug và rollback khi multi-device change lỗi. Port đầu tiên nên giữ CLI để tương thích, rồi mới cân nhắc `/dev/rfkill` nếu tests chứng minh mapping index/type không làm mất behavior. [peng1999/rfkill-rs](https://github.com/peng1999/rfkill-rs)
- Tailscale CLI hiện được dùng làm giao diện điều khiển. Giữ `tailscale status --json --peers=false`, `up`, `down` làm boundary giúp không cần thêm client library Rust và không đưa peer/login data qua protocol UI. [Tailscale CLI source](https://github.com/tailscale/tailscale/tree/main/cmd/tailscale)

## Kiểm thử port

- Thêm test fixture JSON cho malformed/duplicate/oversized input, invalid enum/value, stale revision, conflict, symlink và file permission. So sánh output JSON/exit code với Python trước khi đổi QML entrypoint.
- Dùng fake executables cho `hyprctl`, `rfkill`, `tailscale`, kiểm tra timeout, command failure, partial multi-radio failure và rollback.
- Session restore cần fixture cho monitor identity thay đổi, app đã mở, executable thiếu, workspace renamed, snapshot hỏng, simultaneous save/restore và interrupted restore. Port từng unit dữ liệu/protocol trước rồi shadow-run trên snapshot fixture.
- MPRIS cần fake D-Bus service cho `HasTrackList=false` nhưng TrackList thực, owner đổi giữa probe/action, track biến mất, unsupported/read-only, metadata sai thứ tự và event storm.
- Live checks cuối cùng phải xác nhận QML gọi binary mới, status JSON đúng, layout/display rollback hoạt động, và session restore không phát sinh launch trùng. Chỉ chuyển service sau khi cùng protocol regression chạy qua.
