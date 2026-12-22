# Chuyển động desktop ngoài Dynamic Island

Kiểm tra tĩnh ngày 14/12/2026. Ba liên kết `~/.config/{hypr,quickshell,rice}` trỏ tới `/home/admin/Projects/dotfiles-live/config/` theo đúng tên. Các đường dẫn QML dưới đây tính từ `config/quickshell/rice-shell/`. Ghi chú ở đây phản ánh thời điểm trước triển khai. [Báo cáo sau tích hợp](2026-12-14-apple-motion.md) ghi các phép đo, thay đổi và giới hạn đã kiểm chứng.

## Phạm vi thực tế

| Bề mặt | Bằng chứng và giới hạn |
|---|---|
| Cửa sổ và workspace | `config/hypr/config/animations.lua:4–14` dùng hai đường Bézier. Cửa sổ dùng `popin 96%` với `easeOutQuint`, tốc độ 3. Workspace trượt với `quick`, tốc độ 3. Workspace đặc biệt vào từ trên, ra phía dưới, tốc độ 2. `inputs.lua:16` dành thao tác ngang bốn ngón cho workspace. Giữ `no_anim` của lớp chụp màn hình, launcher và các lớp QML tự chuyển động trong `windowrules.lua:171–201` để tránh hai hiệu ứng chồng nhau. |
| Dock và thanh trên | Không thấy dock độc lập trong các điểm vào đã kiểm tra. `shell.qml:80–88,867–900` tạo thanh trên và dải workspace COD-29. `bar/BarButton.qml:32`, `StatusTray.qml:34` và `Workspaces.qml:141` đổi màu khi tương tác. `TrayContextMenu.qml` chưa có chuyển động mở riêng. |
| Tổng quan | `config/hypr/config/hymission.lua:1–41,48–89` nạp HyMission theo bản dựng, bỏ qua khi thiếu thư viện hoặc xung đột COD-29 0.1.5. Super+O và vuốt dọc bốn ngón phụ thuộc plugin. Lua chưa đặt thời lượng hay đường cong riêng cho tổng quan. `modules/cod29/TopEdgeWorkspaceStrip.qml:112–115,234–240` gửi `STRIP_MOTION` và đổi màu. Super+Tab dùng `overlays/WindowSwitcher.qml`, độc lập với cả hai. |
| Màn hình khóa | `config/hypr/config/autostart.lua:10` và `binds.lua:146` gọi Hyprlock. `config/hypr/hyprlock.conf:4–25,83` có `immediate_render`, nền mờ và `fade_on_empty = false` cho ô nhập. Không có khối hoạt ảnh tùy chỉnh. Giữ bố cục đồng hồ và kiểm tra riêng khả năng của phiên bản Hyprlock trước khi chỉnh. |
| Thông báo | `overlays/Notifications.qml` quản lý vòng đời thông báo. `shell.qml:1090–1099` chuyển sự kiện tới Island. Không tìm thấy lớp banner thứ hai cần thêm chuyển động. |

## Điểm nên chỉnh trước

1. **Thống nhất thời lượng theo thao tác.** `theme/Tokens.qml:99–104` đặt nhấn 70 ms, nhanh 120 ms, mở/đóng menu 165/120 ms, bề mặt 200 ms. `dashboard/material/Tokens.qml:72–76` chỉ chuyển tiếp một phần. `shell.qml:690–694` nhận Giảm chuyển động từ Settings. `theme/MotionPreference.qml:8–25` đọc và theo dõi tệp cho lớp độc lập. `settings/SettingsPage.qml:565–590` chỉ hiển thị trạng thái hiệu ứng Hyprland. Chưa thấy cầu nối tự động từ tùy chọn này tới Hyprland, HyMission hay Hyprlock.
2. **Launcher.** `launcher/Launcher.qml:25–45,125–143,325–345,778–823,1094–1118` dùng mở 180 ms, đóng 120 ms, đổi chiều cao 225 ms với OutBack, di chuyển vùng chọn 100 ms. Khi gõ nhanh, chiều cao đổi liên tục kéo theo bố cục danh sách và bóng đổ. Ưu tiên giảm độ nảy ở đây. Đồng bộ bộ hẹn giờ ẩn cửa sổ với thời lượng đóng, hiện là `fastMotion + 12`. Giữ ảnh chụp danh sách khi đóng, khả năng mở lại, trả bàn phím và chuột ngay khi đóng.
3. **Control Center.** `dashboard/Dashboard.qml:38–75,105–115,263–302` trì hoãn Home hai khung hình, có thể hoàn tất tải đồng bộ ở tiến độ 0,07 trước khi thân bảng hiện từ 0,24. Đây là điểm cần đo khi mở lần đầu. Ngăn bên và `dashboard/material/SegmentedTabs.qml:30–41` dùng chung `IslandSpring`. Thay đổi hệ số chung ảnh hưởng cả hai. Nên hiệu chỉnh theo từng nơi gọi. Giữ lực kéo trực tiếp cho thanh trượt và tua nhạc, chỉ làm mượt cập nhật bên ngoài.
4. **Menu và lớp phủ.** `dashboard/PowerMenu.qml:74–100` đổi đích từ vị trí hiện tại. `ConnectivityMenu.qml:16–27,113–120` dùng tốc độ 7/11 và co hai trục khác nhau. `overlays/ClipboardHistory.qml:103–127,304–307` dịch 14 px, thu về 98%, đợi đóng xong mới khôi phục tiêu điểm để dán. `WindowSwitcher.qml:35–89,255–260` mở 200 ms và ẩn ngay để trả bàn phím trước khi chuyển cửa sổ. Giữ việc ngắt thu hình khi ẩn. Kiểm tra chuyển sang Giảm chuyển động giữa lúc `settings/SettingsWindow.qml:422–426` đang hiện trang.
5. **Hình nền và kính.** `../wallpaper-switcher/shell.qml:32–46,451–463,513–541,746–783` mở 180/200 ms, thu phóng từ 95% với OutBack, đóng 150 ms, di chuyển lựa chọn 240 ms. Nên giảm độ nảy và thử đóng ngay khi đang mở. Giữ giới hạn bảy thẻ trên đường trượt và chỉ bật lớp ảnh cho thẻ đang hiện. `theme/GlassSurface.qml:36–67` lấy vùng ảnh theo hình học. Đo chi phí trước khi thêm hiệu ứng mờ hoặc thay đổi kích thước theo từng khung hình.

## Ràng buộc kiểm thử

Các tệp sau nằm trong `tests/`. Một số tệp kiểm thử và QML đang nằm ngoài Git, cần giữ chúng khi tạo bản sao cô lập.

| Kiểm thử | Điều kiện cần giữ |
|---|---|
| `test_launcher_input.py:93–104,539–562` | Bộ giả lập chỉ khai báo hai thời lượng `fastMotion` và `surfaceMotion`. Khi bật Giảm chuyển động, cập nhật kế tiếp phải đạt đích chiều cao và vùng chọn với sai số 0,01. Mở đạt 1, đóng đạt 0, cửa sổ ẩn và bộ hẹn giờ dừng. |
| `test_dashboard_home_loading.py:64–104` | Chỉ tải Home sau hai lần đổi khung khi mở. Không đếm khung đóng, giữ Home đến cuối lúc đóng, tải ngay khi giảm chuyển động. |
| `test_dashboard_motion.py:985–1007,1220–1258,1305–1358,1425–1431` | Ngăn Wi-Fi, Bluetooth, hotspot có đỉnh trong khoảng mở (1,005–1,08), độ mờ trong [0,1], trả quyền nhập khi đóng và giải phóng nội dung khi kết thúc. Nội dung chuẩn 1040 × 552, có kiểm tra đến màn hình 640 × 360. Tab cần ít nhất ba mẫu tăng không giảm từ 0,84 đến 1, có mẫu trung gian, độ lệch bằng `4 × (1 − opacity)` với sai số 0,01, nhận nhập khi độ mờ ≥ 0,8. |
| `test_action_menu_motion.py:241–310` | Đỉnh tỉ lệ lớn hơn 1,001 và nhỏ hơn 1,02. Mở lại khi đang đóng có bước nhảy dưới 0,001. Giữ kích thước và tiêu điểm đúng vòng đời. Khi giảm chuyển động trong lúc chờ đóng, tỉ lệ 0,94, độ mờ 0 và mất tiêu điểm. |
| `test_dashboard_control_motion.py:99–134,225–231,278–296` | Tua nhạc và thanh trượt phải có mẫu giữa 0,24 và 0,76 trong 140 ms. Biểu tượng quét Wi-Fi dừng khi ẩn, trong menu gọn, trang cài đặt hoặc khi giảm chuyển động. |
| `test_shell_motion_preference.py`, `test_standalone_motion_preference.py`, `test_qml_input.py:122–123` | Nhận thay đổi tùy chọn khi Settings đóng và khi thay tệp nguyên tử. Thời lượng di chuyển lựa chọn hình nền về 0 khi giảm chuyển động. |
| `test_hymission.py:42–66` | Giữ hai giới hạn xem trước ở 1, dải workspace bên trái, phím và cử chỉ. Chỉ đặt `search_enabled` và `overview_live_focus` khi bản dựng có tùy chọn tương ứng. |

Theo `docs/DEVELOPMENT.md:100–138` và `tests/run_tests.py:51–61`, thứ tự xác minh là `smoke` → `performance` → `full` hai lần. `performance` đo thời gian chạy kiểm thử Dashboard ngoài màn hình. Độ mượt GPU và trạng thái plugin trên máy vẫn cần xác minh riêng. Chỉ chạy `compositor` khi được phép thao tác trực tiếp.

## Danh sách chuyển động QML trước và sau

Theo các thư mục nhập từ hai tệp shell chạy thật dưới `config/quickshell`. Có 30 → 33 tệp khai báo chuyển động. Số trong ngoặc đếm các khối Behavior, Animation, Animator, Transition và IslandSpring, kể cả khối lồng nhau. Không thể suy ra số hoạt ảnh đồng thời hay chi phí GPU từ số khai báo.

| Vị trí | Tệp và số khối trước → sau |
|---|---|
| `rice-shell/bar` | `BarButton.qml` (2→4), `StatusTray.qml` (2→2), `TrayContextMenu.qml` (0→1), `Workspaces.qml` (2→4) |
| `rice-shell/dashboard` | `ActionMenu.qml` (6→6), `AlertButton.qml` (2→2), `BluetoothDrawer.qml` (7→7), `Config.qml` (4→4), `ConnectivityMenu.qml` (2→2), `Dashboard.qml` (2→2), `HotspotDrawer.qml` (4→4), `NotificationCenter.qml` (8→8), `PlayerCard.qml` (2→2), `PowerMenu.qml` (3→3), `QuickSettingAction.qml` (2→2), `QuickSettingSlider.qml` (6→6), `RoundedButton.qml` (2→2), `WifiDrawer.qml` (16→16) |
| `rice-shell/dashboard/material` | `SegmentedTabs.qml` (3→3) |
| `rice-shell/island` | `ActivityContent.qml` (0→2), `Island.qml` (11→12), `IslandButton.qml` (6→6), `IslandContentMotion.qml` (4→4), `IslandSatellite.qml` (0→1), `IslandShape.qml` (3→3), `IslandSpring.qml` (1→1), `NotificationBanners.qml` (2→2) |
| `rice-shell/launcher` | `Launcher.qml` (15→15) |
| `rice-shell/modules/cod29` | `TopEdgeWorkspaceStrip.qml` (3→3) |
| `rice-shell/overlays` | `ClipboardHistory.qml` (2→2), `WindowSwitcher.qml` (3→3) |
| `rice-shell/settings` | `SettingsWindow.qml` (4→4) |
| `wallpaper-switcher` | `shell.qml` (7→7) |
