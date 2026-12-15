# Quickshell idle performance

**Ngày 9 tháng 12 năm 2026, giờ Việt Nam.** Đo trực tiếp trên CachyOS, Hyprland 0.57.2, Quickshell 0.3.2 và Qt 6.12.1. Máy dùng i5-11400H, Intel UHD Tiger Lake-H, 8 GB RAM và eDP-1 1920 × 1080 ở 144,005 Hz. Cấu hình được nạp từ `~/Projects/dotfiles-live`, nhánh `local/rice-live`.

## Kết quả

Tiến trình telemetry trước đây gọi `ps` mỗi 5 giây để xếp hạng tiến trình, kể cả khi tab System đã đóng. Bản sửa giữ chuỗi CPU/RAM, thông tin ổ đĩa và mẫu gần nhất cho Dashboard Home. Phần **Top processes** được lấy ngay khi System mở và cập nhật theo nhịp 5 giây trong lúc có người xem. Các System view dùng chung kết quả và một tiến trình đọc đang chạy nếu hai màn hình cùng cần dữ liệu.

Với ứng dụng mở như bình thường, CPU của unit Quickshell và các tiến trình con giảm từ **0,302% xuống 0,160%** của một lõi trong cửa sổ 120 giây. Riêng PID Quickshell thay đổi từ 0,108% lên 0,125%. Trong workspace trống, CPU của unit giảm từ **0,274% xuống 0,080%**. Mức nền vốn thấp, nên tiết kiệm chính là loại bỏ khoảng **12 lượt `ps` mỗi phút** khỏi đường telemetry nghỉ. PSS tại các điểm cuối cao hơn trong lượt sau, với số liệu cụ thể ở bảng dưới.

## Cách đo

- Xác nhận PID và cgroup từ `rice-shell.service`, đường chạy thực tế bằng `/proc/PID/exe` và đích symlink của cấu hình. Đo trước chỉnh sửa bằng phiên đang chạy. Đọc hai báo cáo Dynamic Island đã có trên máy và đối chiếu mã hiện tại.
- Lấy chênh lệch CPU ticks của PID chính, `cpu.stat` của cgroup và `status` từng thread. Bảng dùng số lần chuyển ngữ cảnh trên giây của các thread xuất hiện ở hai đầu cửa sổ. Đây là chỉ dấu gián tiếp cho hoạt động của thread.
- Đọc `smaps_rollup` cho RSS, PSS, private clean + dirty và SwapPSS. Lấy chênh lệch page faults từ `stat`, swap hệ thống từ `vmstat` và memory pressure từ PSI. Lấy render-engine time từ i915 `fdinfo`, gộp theo DRM client ID để tránh đếm trùng descriptor.
- Lấy mẫu cgroup mỗi 100 ms để phát hiện tiến trình con sống đủ lâu. Đếm `ps` chính xác trong fixture Qt Quick bằng một wrapper gọi tiếp `/usr/bin/ps`. Fixture mở System, thêm một view thứ hai, đóng view thứ hai, rồi đóng view cuối.
- Đo 120 giây trên desktop có ứng dụng và tách hai đoạn 60 giây. Đo 60 giây cho từng kịch bản còn lại. Workspace trống giữ ứng dụng người dùng chạy nền. Media dùng MPRIS thử nghiệm và mpv phát mẫu qua PipeWire với âm lượng riêng của mpv bằng 0. Để đo Paused, dừng mpv và giữ phiên MPRIS ở trạng thái Paused. Workspace ban đầu được khôi phục.
- Quan sát mapping từ IPC đến lúc Hyprland báo layer, bảy lần cho mỗi giao diện. Lần đầu sau reload QML được gọi là lạnh ở cấp cây giao diện. PID và bộ đệm của tiến trình còn sống. Native Qt Quick fixture đo riêng từ lúc bật System loader đến lúc tạo xong view và có danh sách process.

## Kiểm kê vòng đời

| Thành phần | Vòng đời quan sát được |
| --- | --- |
| Top Bar và Dynamic Island | Một bản theo màn hình. Bar dùng đồng hồ theo độ chính xác người dùng chọn. Driver spring chỉ chạy khi hình đang chuyển, màn hình giữ nguyên bề ngang Island trong toàn bộ quá trình thu. |
| Dashboard và Control Center | Các tab dùng loader. Home nạp theo hai lần swap, nhánh motion-reduced nạp ngay. Tab và Home được giải phóng sau khi đóng, theo trạng thái của Dashboard. |
| Wi-Fi, Bluetooth, Audio, Hotspot | Drawer và tab được nạp theo trạng thái mở. Wi-Fi scan và vòng đọc VPN phụ thuộc drawer. Bluetooth dùng scan theo thời hạn và timeout thao tác. Audio theo dõi PwNode và chạy công việc phụ thuộc view. |
| Launcher, power menu, window switcher | Vỏ per-screen giữ sẵn cho dispatch. Search nguồn phụ, calculator và preview dựa vào chế độ và khả năng hiển thị. Power menu đếm ngược khi có xác nhận. |
| Notifications và clipboard | Notification server nhận D-Bus, coalescing và expiration theo thông báo. Clipboard giữ state nhẹ, tải danh sách/ảnh khi mở hoặc khi có yêu cầu liên quan. |
| Settings | LazyLoader giữ state sở thích và layout. Cửa sổ được tạo bất đồng bộ, bỏ khi đóng. Theo dõi preferences phụ thuộc cửa sổ, phần kiểm tra display phụ thuộc thao tác. |
| Workspace preview | IPC socket và debounce hình học. Nội dung preview dựa vào trạng thái kéo/capture, retry dùng khi socket chưa sẵn sàng. Backend và lịch sử dùng chung trong shell theo mô hình hiện có. |

## Kiểm kê timer và dịch vụ

| Dịch vụ hoặc nhóm timer | Hoạt động và quyết định |
| --- | --- |
| `SystemTelemetry.qml` và `dashboard/telemetry.py` | Giữ khoảng lấy mẫu 5 giây, cửa sổ CPU 200 ms, lịch sử CPU/RAM 30 điểm, watchdog 12 giây và khởi động lại sau 1,5 giây. Tách lệnh `ps` ra khỏi luồng nền. Home tiếp tục có số liệu ổ đĩa hiện hành từ `statvfs`. |
| Audio | PipeWire cung cấp node và mute/volume. Giữ monitor metadata `pw-dump` và snapshot có debounce 60 ms vì đường native hiện tại có lưu ý về metadata mặc định lúc bắt đầu hoặc bị xoá. |
| Media | MPRIS nhận sự kiện. Vị trí cập nhật khi player đang chạy và UI liên quan hiển thị. Peak monitor được chia sẻ và bật khi waveform cần. |
| Hotspot | Worker NetworkManager dùng D-Bus/GLib, gộp sự kiện 150 ms. Vòng chờ 200 ms thuộc thao tác xác nhận start/stop, với deadline. |
| DesktopControls, battery, brightness | Brightness đọc khi làm mới hoặc khi Quick Settings hiển thị. Debounce ghi 70 ms. Giữ đồng hồ phút, DND một lần, thông báo pin và thay đổi profile theo cơ chế hiện tại. |
| ScreenRecorder và capture | Status timer 1 giây trong lúc đang bắt đầu hoặc đang quay. Các cảnh báo và chỉ báo dựa vào trạng thái dịch vụ. |
| Notification, clipboard và launcher | Expiration/debounce của notification, bộ hẹn clipboard có dừng khi đã lấy được lượt tải, deadline của tìm kiếm và preview theo yêu cầu. Desktop entries và các file có watcher. |
| Theme, wallpaper, agenda và workspace | Change watcher, lệnh theo yêu cầu và timer khi dashboard/preview mở. Calendar làm mới theo phút khi khả kiến, đồng bộ bounds theo sự kiện, giữ recovery timers. |

## Thay đổi đã áp dụng

| Tệp | Thay đổi |
| --- | --- |
| `config/quickshell/rice-shell/dashboard/telemetry.py` | Thêm `--watch-summary` và `--processes`. Giữ chế độ snapshot đầy đủ và `--watch` cũ. |
| `config/quickshell/rice-shell/services/SystemTelemetry.qml` | Dùng summary watcher và một reader riêng cho danh sách process. Reader chạy khi có System view, giữ kết quả gần nhất cho lần mở lại, và phản ứng với mẫu mới. |
| `config/quickshell/rice-shell/dashboard/System.qml` | Đăng ký nhu cầu theo vòng đời view và hiển thị model chung. |
| `tests/test_idle_telemetry.py` | Kiểm tra summary giữ số liệu mà không gọi `ps`, và snapshot đầy đủ vẫn có danh sách process. |

Ảnh chụp riêng của các file làm nguồn kiểm thử trước khi áp dụng. Kiểm tra byte với phiên bản đã đọc trước khi ghi vào repo có chỉnh sửa sẵn. Quickshell tự nạp khi phát hiện file thay đổi. IPC từng báo đang reload, sau đó phục vụ bình thường với cùng PID 1150, watcher `--watch-summary` và `NRestarts=0`.

## Kết quả đo trước và sau

### CPU và render GPU

| Kịch bản | Giây | CPU PID chính, % một lõi | CPU cả unit, % một lõi | Context switches/giây | Intel render engine, ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Ứng dụng mở, giao diện đóng | 120,0 → 120,0 | 0,108 → 0,125 | 0,302 → 0,160 | 16,14 → 7,63 | 4,986 → 1,465 |
| Sau khi đóng Dashboard và Launcher | 60,1 → 60,1 | 0,033 → 0,116 | 0,269 → 0,165 | 1,78 → 7,46 | 0,071 → 0,751 |
| Workspace trống, ứng dụng chạy nền | 60,0 → 60,0 | 0,033 → 0,050 | 0,274 → 0,080 | 7,13 → 6,60 | 1,504 → 1,304 |
| Media đang phát | 60,0 → 60,1 | 1,916 → 1,831 | 2,160 → 1,863 | 104,21 → 107,24 | 0,316 → 0,529 |
| Media tạm dừng | 60,1 → 60,0 | 0,133 → 0,133 | 0,375 → 0,164 | 8,40 → 11,08 | 0,360 → 1,108 |

Hai nửa 60 giây trong cửa sổ thông thường cho PID chính 0,166% và 0,050% trước, 0,100% và 0,150% sau. Các lượt đo có dao động từ ứng dụng nền. Trong workspace trống, Brave tương đối ổn định ở 5,715% và 5,833% của một lõi. Hyprland ở 0,133% và 0,267% trong hai lượt đó. Với ứng dụng mở thông thường, Brave lần lượt ở 14,786% và 41,594%, Hyprland ở 0,991% và 2,599%. Chỉ số cgroup chỉ tính tiến trình thuộc Quickshell. Hoạt động GPU của Quickshell trong những cửa sổ đo đều dưới 5 ms cho toàn cửa sổ.

Đường đang phát media tiêu thụ khoảng 1,8–1,9% của một lõi cho PID Quickshell trong fixture. Đường tạm dừng trở lại khoảng 0,13%. Peak monitor và animation hiện có được giữ vì chúng phục vụ trạng thái có media.

### Bộ nhớ và tiến trình

| Kịch bản | RSS, MiB | PSS, MiB | Private, MiB | Minor faults trong cửa sổ |
| --- | ---: | ---: | ---: | ---: |
| Ứng dụng mở, giao diện đóng | 375,7 → 391,6 | 258,6 → 286,3 | 226,9 → 267,1 | 106 → 97 |
| Sau khi đóng Dashboard và Launcher | 378,5 → 390,9 | 277,3 → 285,2 | 258,5 → 266,0 | 0 → 65 |
| Workspace trống, ứng dụng chạy nền | 379,9 → 390,6 | 277,9 → 285,0 | 259,1 → 265,8 | 3 → 66 |
| Media đang phát | 382,0 → 391,1 | 278,8 → 284,4 | 259,5 → 264,7 | 42 → 72 |
| Media tạm dừng | 380,6 → 389,9 | 278,9 → 284,6 | 260,1 → 265,5 | 200 → 74 |

PSS trong lượt 120 giây sau chỉnh sửa đi từ 295,1 xuống 286,3 MiB. Cửa sổ sau khi đóng Dashboard và Launcher đi từ 288,2 xuống 285,2 MiB. Tất cả lượt thu được có SwapPSS 0, zero major faults của Quickshell và zero swap page-in/page-out cấp hệ thống. PSI thông thường hiển thị 0,00% ở cửa sổ 10, 60 và 300 giây. PSS, vùng private và hoạt động nền khác nhau giữa các lượt. Kết quả giữ lại một số cache QML/GPU sau tương tác và không đủ để quy riêng chênh lệch PSS cho thay đổi này.

Fixture Qt Quick 18 giây nhận 4 mẫu ở cả hai phiên bản và có đủ 3 dòng process khi mở System. Số lần `ps` trong toàn fixture là **4 → 2**. Phiên bản trước có 3 lượt ngoài khoảng System mở, phiên bản sau có 0 lượt. View thứ hai dùng chung kết quả. Phép thử loop trực tiếp với 30 mẫu đo 36,04 ms CPU của Python cộng 204,97 ms CPU tiến trình con cho snapshot đầy đủ, so với 16,42 ms CPU của Python và 0 ms CPU tiến trình con cho summary. Khoảng cách 5 giây trong phiên live tương ứng xấp xỉ 12 lượt gọi được bỏ mỗi phút khi System đóng. Ngoài telemetry, cây tiến trình giữ hai Python worker và một monitor `pw-dump` khi nghỉ.

## Độ trễ mở giao diện

| Giao diện | Lần đầu sau reload QML, ms | Median 6 lần tiếp theo, ms |
| --- | ---: | ---: |
| Dashboard Home | 40,92 → 40,95 | 32,11 → 40,50 |
| Dashboard System | 64,98 → 64,51 | 32,41 → 40,77 |
| Launcher | 80,93 → 48,88 | 48,45 → 56,75 |
| Power Menu | 60,39 → 73,24 | 32,06 → 64,46 |

Phép đo mapping bao gồm thời gian mở tiến trình IPC, lịch CPU và khoảng thăm dò compositor. Có bước nhảy của bộ đợi subprocess, rõ nhất ở Power Menu. Đây là số liệu mapping gần đúng, khác với thời điểm pixel xuất hiện. Load phía Brave thay đổi giữa lượt trước và sau.

Trong fixture Qt Quick riêng, lần tạo System đầu tiên mất 54 → 65 ms và Top processes có mặt ở 54 → 93 ms tính từ lúc bật loader. Danh sách mới có mặt 28 ms sau khi view được tạo. Bảy lần mở lại có median tạo view và có danh sách đều 7 → 6 ms nhờ dữ liệu giữ lại. Việc đọc nhanh thông tin tổng quan và lịch sử CPU/RAM tiếp tục chạy theo cùng nhịp.

## Kiểm thử chức năng

- **13 bài kiểm tra tập trung qua**. Gồm telemetry, layer height, input mask, click ngoài vùng Dashboard, spring trên các frame liên tiếp 144 Hz, đảo chiều khi đang chuyển, track, reduced motion và staging Home.
- Trên eDP-1, năm vòng đóng rồi mở lại Dashboard trong lúc co giữ Island ở `x=248` và rộng `1622 px`. Chiều cao trở về `46 px` sau khi settle. Modal fullscreen rời đi khi đóng. Kiểm tra được thực hiện trên geometry do compositor báo. Kiểm thử màu pixel của đợt tối ưu trước là phép đo riêng.
- Thử qua IPC và compositor với Top Bar, các tab Dashboard, yêu cầu mở bốn drawer, Power Menu, Launcher, Clipboard History, Window Switcher, Settings, volume OSD và brightness OSD. Điều hướng workspace trống có khôi phục workspace ban đầu. D-Bus notification thử nghiệm đến shell và xuất hiện trong trạng thái alert; đóng đúng ID thử nghiệm. Kịch bản media xác nhận trạng thái Playing rồi Paused qua MPRIS.
- Dừng riêng watcher telemetry để kiểm thử dịch vụ khôi phục. Watcher đổi từ PID 14081 sang 18461; Quickshell giữ PID 1150. IPC health trả lời sau reload và sau khi watcher được khởi động lại. `hyprctl configerrors` trả ra rỗng.
- Bộ test toàn repo chạy **396 → 398 bài**, với cùng **58 failure và 7 error** ở hai lượt. So sánh theo tên bài trên hai log cho tập lỗi trùng khớp. `git diff --check` cho các tệp tracked đã sửa qua. Repo validator vẫn báo template `config/matugen/templates/alacritty.toml` có giá trị TOML không hợp lệ. Đường dẫn `tests/check_palette_matrix.py` được nêu trong tài liệu hiện thiếu trên checkout.

- Output ảo `HEADLESS-1` chỉ nhận modal System trên màn hình đang được focus. eDP-1 có 0 modal, output ảo có 1. Wayland trace của fixture Island cho **0 `wl_surface.commit` và 0 `attach`** trong cả cửa sổ nghỉ ban đầu và cửa sổ nghỉ sau các vòng đóng/mở, khoảng 12 giây mỗi cửa sổ, ở cả hai phiên bản. Qua bốn chu kỳ kèm đảo chiều, layer fixture giữ chiều rộng 958 px và yêu cầu hai chiều cao 46/540 px. Output ảo đã được tháo và eDP-1 trở lại là output duy nhất.
- Sau bài kiểm tra hai output, hai nhóm bổ sung gồm 56 lượt mở tổng cộng đo PSS tại cùng PID lần lượt **302,5 → 307,3 → 307,5 MiB**, mỗi nhóm cách điểm đo ba giây sau khi settle. Đây là quan sát được sau một soak ngắn. Nhật ký của phiên live trong khoảng kiểm tra không có binding loop, lỗi tải QML, `ReferenceError` hay `TypeError` mới.

## Phương án đã cân nhắc và giới hạn

- Dừng toàn bộ telemetry khi Dashboard đóng sẽ bỏ thêm wakeup nhưng làm mất lịch sử liên tục và mẫu cache để hiển thị ngay trên Home. Giữ luồng summary 5 giây.
- Bỏ monitor metadata của Audio hoặc giảm polling liên quan đến media cần thêm bằng chứng về phục hồi default device và hiệu ứng waveform. Hai đường đó được giữ theo yêu cầu chức năng hiện tại. Có CPU cao hơn khi media đang phát, kể cả với stream thử nghiệm ở âm lượng 0.
- Khởi tạo thường trú toàn bộ Dashboard hoặc Launcher để ép giảm độ trễ mở có chi phí bộ nhớ. Báo cáo Dynamic Island trước đã đo các thử nghiệm giữ nóng của Home và backdrop. Đợt này giữ loader và geometry của Island theo bản triển khai đã xác minh.
- PSS cao hơn trong lượt sau và có biến động do trạng thái tiến trình, các lớp đang dùng, vùng chia sẻ và tải nền. Cần một workload dài cố định để quy kết tăng bộ nhớ hoặc kết luận về rò rỉ. Không dùng GC cưỡng bức, drop cache hay thay đổi swap.
- Smoke test mở drawer và kiểm tra đường hiển thị, không ngắt mạng, ghép lại thiết bị, đổi thiết bị âm thanh mặc định hay đổi profile nguồn. Đổi theme thật, suspend/resume hệ thống, cắm thêm màn hình vật lý và mixed-DPI còn ngoài các ca đã xác minh. Số context switches là chỉ dấu, số wakeup phần cứng và full-shell Wayland commit trace của phiên production chưa được thu trực tiếp.

## Lặp lại trên máy

Bản gốc của ba tệp thay đổi, log thô và chương trình đo được giữ ở `${RICE_IDLE_DIR:?Set RICE_IDLE_DIR to the local benchmark directory}`. Có thể chạy lại báo cáo số liệu và xác nhận PID sau khi đóng các panel.

```bash
run="${RICE_IDLE_DIR:?Set RICE_IDLE_DIR to the local benchmark directory}"
cd "$HOME/Projects/dotfiles-live"
python3 "$run/summary.py"
python3 "$run/bench.py" 120 > "$run/recheck-ordinary.jsonl"
python3 "$run/interact2.py" > "$run/recheck-interact.log"
PYTHONPATH=tests python3 -m unittest -v \
  test_idle_telemetry test_island_layer_height test_island_mask_regression \
  test_island_track_transition test_dashboard_home_loading
hyprctl configerrors
systemctl --user show rice-shell.service -p MainPID -p NRestarts
```

Các bài Qt Quick gốc nằm trong `fixtures/`. Chạy fixture từ bản sao cây `config/quickshell/rice-shell`, chép lại ba bản gốc vào cây so sánh tương ứng. Fixture offscreen dùng `QT_QPA_PLATFORM=offscreen` và `QT_QUICK_BACKEND=software`. Fixture Wayland dùng biến `RICE_BENCH_OUTPUT` trỏ tới output ảo, `QT_QPA_PLATFORM=wayland` và `WAYLAND_DEBUG=client`. Dùng `python3 "$run/parse-wayland.py"` để đọc trace đã lọc. Không dùng `git reset` để quay lui. Bản gốc trong `before/` giữ các chỉnh sửa đã có trên máy trước đợt này.

## Tài liệu Dynamic Island đã đối chiếu

- `~/Downloads/dynamic-island-performance.md`
- `~/Downloads/dynamic-island-dashboard-followup.md`
