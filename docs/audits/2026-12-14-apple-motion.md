# Chuyển động desktop và Dynamic Island · 14/12/2026

Bản mới đã nạp vào Rice Shell trên Hyprland. Island dùng chung một đường bao khi đổi trạng thái, cho phép kéo thu gọn, chọn hoạt động phụ và điều khiển đồng hồ bấm giờ. Mở chậm hơn để thấy rõ hướng chuyển động. Đóng giữ nhịp cũ.

[So sánh ở từng mốc](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/comparison.html) · [Video trước và sau, 6,73 giây](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/motion-final.mp4) · [Nguồn và số đo tham chiếu](2026-12-14-apple-motion-research.md) · [Kiểm toán và danh mục QML](2026-12-14-desktop-audit.md)

## Sử dụng

- Rê chuột lên Island trong 100 ms để xem trước. Cuộn hoặc nhấn Tab và Shift+Tab để chuyển thẻ. Bấm để ghim hoạt động, Esc để thoát. Rời con trỏ có khoảng đệm 220 ms. Bấm phải mở Control Center.
- Kéo ngang hơn 36 px logic từ trạng thái gọn để thu về biểu tượng 42 px. Kéo lần nữa để mở lại hoặc bấm biểu tượng để mở chi tiết. Khi đủ chỗ và có hai hoạt động, bấm vòng tròn phụ 32 px để mở hoạt động thứ hai. Các hoạt động còn lại vẫn có thể chọn.
- Mở Stopwatch để bắt đầu, tạm dừng, chạy tiếp hoặc kết thúc. Stopwatch dùng chung tùy chọn hiển thị với Focus. Focus có các mốc 15, 25, 45 và 60 phút. Launcher nhận `timer 7` hoặc `focus 25` cho thời lượng khác từ 1 đến 180 phút. Cả hai dùng đồng hồ từ lúc khởi động Linux và sống qua nạp lại cấu hình. Khởi động lại tiến trình sẽ xóa đồng hồ.
- Trình phát MPRIS cung cấp ảnh, tiêu đề và những thao tác hỗ trợ. Khi đã ghim, bấm tiêu đề để đưa ứng dụng lên trước nếu nó cho phép `Raise`. Khi chưa có trình phát, Browse media apps mở Launcher ở Multimedia. Cột âm thanh nhận đỉnh từ PipeWire.
- Thông báo nguồn điện và kết nối Bluetooth xuất hiện 3,4 giây, có pin tai nghe nếu thiết bị cung cấp. Không làm phiền chặn thông báo ngắn. Khi một bảng đang mở, sự kiện mới không thay nội dung đã ghim. Hoạt động riêng tư đến từ các liên kết PipeWire nhận diện được trên mọi màn hình có bật Live Activities.
- Ví dụ theo dõi lệnh tải lên đã có của bạn bằng `rice-activity run --kind upload --title "Đồng bộ" -- <lệnh và đối số>`. Các loại khác gồm `download`, `transfer`, `build` và `task`. Chỉ hiện phần trăm nếu ứng dụng cung cấp tiến độ thật qua [IPC](../DEVELOPMENT.md#producer-ipc). Chương trình bao lệnh chỉ thông báo vòng đời. Không đọc đầu ra lệnh hoặc theo dõi toàn bộ lưu lượng mạng.

## Đối chiếu thiết kế và triển khai

| Thành phần | Bản gốc và mục tiêu | Quyết định |
|---|---|---|
| Island | Capsule có sẵn, việc đồng thời thu vào số đếm. HIG dùng nhiều dạng trình bày. | Giữ chế độ nghỉ 138×32 và nội dung gọn. Bổ sung minimal và split. Tách theo cùng tâm, hai cung Bézier thắt lại giữa hai mép. Cầu chỉ tồn tại trong đoạn tách hoặc nhập, với vùng nhập riêng cho vòng tròn. |
| Nội dung | Chữ có thể bị cắt khi vỏ chưa đủ rộng. Cần phân biệt cùng một đối tượng và hoạt động mới. | Giữ dữ liệu cũ đến khi mờ hết, gộp cập nhật nhanh, co nội dung theo giới hạn vỏ. Thay đổi thông tin bài hát dùng MultiEffect với blurMax 4 trong lúc chuyển, tắt ở chế độ tiết kiệm và giảm chuyển động. Kéo chậm giữ nguyên mục tiêu đang bấm. |
| Điều phối | Danh sách theo đầu ra, pin và thông báo có thể tranh chỗ. | Quyền hiển thị thuộc Dashboard, thẻ ghim, cảnh báo rồi danh sách hoạt động. Ưu tiên ghi hình → quyền riêng tư → Focus → Stopwatch → thiết bị → tác vụ ngoài → media. Tác vụ cùng hạng xếp theo thời điểm và ID. Đổi thế hệ làm vô hiệu thao tác cũ. |
| Thanh trên, khay và workspace | Biểu tượng thiếu phản hồi nhấn, chấm workspace đổi kích thước tức thời. | Nhấn biểu tượng xuống 88% trong 70 ms, nhả 120 ms. Khay mở từ mép trên 97,5% đến 100%. Workspace dùng một biến cho rộng, cao và bán kính khi đổi hoặc kéo thả. |
| Control Center, widget, menu | Bảng lớn cần ổn định, ngăn bên cần nảy nhẹ. | Chỉnh riêng ngăn bên. Giữ tải Home trễ hai khung, thanh trượt bám tay, chuyển tab, menu nguồn và xử lý phím, tránh ép chung một đường cong. |
| Launcher, cài đặt và hình nền | OutBack làm danh sách vượt kích thước khi gõ, có thể đóng giữa lúc mở. | Launcher dùng OutCubic 200 ms. Cài đặt kết thúc fade khi bật giảm chuyển động. Trình chọn nền dùng 97,2%, OutQuint và chuyển từ giá trị hiện tại khi đóng. Giữ giao dịch đổi nền, sinh bảng màu và khôi phục chủ đề. |
| Thông báo, OSD, kính | Lớp đồ họa của banner luôn bật. | Banner nở từ cạnh trên từ 96,5%, chỉ gộp lớp khi trong suốt một phần. Giữ Notification Center, hành động thông báo, OSD âm lượng, micro, độ sáng, GlassSurface, bóng và lấy mẫu ảnh nền hiện có. |
| Cửa sổ, resize, workspace | Hyprland xử lý bề mặt ứng dụng. | Giữ vào cửa sổ popin 96%, đóng 97% với release tốc độ 1,8. Dịch chuyển và resize dùng travel 2,2, workspace 3,4. Tách fade vào, ra, popup. Giữ quy tắc bỏ hoạt ảnh compositor ở lớp QML tự chuyển động. |
| Khóa và tổng quan | Hyprlock, HyMission và COD-29 tách khỏi shell. | Hyprlock dùng fadeIn 2,4, fadeOut 1,8, inputFieldDots 1,2. Giữ đồng hồ, xác thực và nền. Xác nhận plugin HyMission 0.13.0-rice26 và COD-29 0.1.7 còn nạp. Không sửa mã nhị phân hay đường chuyển nội bộ của overview. |

## Cơ sở vật lý và khác biệt với Apple

Dùng lại bộ giải nghiệm giải tích của Rice. Với khối lượng quy ước m = 1, độ cứng k = ω² và hệ số cản c = 2ζω. Mỗi khung dùng thời gian thực của FrameAnimation. Khi đổi đích, vị trí và vận tốc cuối khung trước là điều kiện đầu. Bộ giải ngừng khi cả sai lệch và vận tốc dưới ngưỡng. Kéo ngang đặt đích theo 20·tanh(x/60) px. Đây là hệ số của Rice.

- Mở hoạt động dùng ω = 15,5 − 3w rad/s, ζ = 0,735. Trọng số w là độ dài chênh lệch vector rộng, cao và bán kính chia 640, tối đa 1. Thu về dùng ω = 31 − 8w và ζ = 0,96. Vòng tròn phụ mở với tần số cơ sở 24, ngăn bên 25 và ζ = 0,81. Media giữ cách nảy riêng.
- Chữ, ảnh và vỏ có thời điểm chuyển khác nhau. Đường nối là phép dựng hình cục bộ, không tính trường metaball toàn màn hình. Làm mờ theo tiến độ đổi bài chỉ tác động đến chữ. Chưa có motion blur theo vector vận tốc hoặc progressive blur nhiều lớp. Tránh thêm lượt kết xuất toàn desktop và giữ độ nét khi đọc.
- Hyprland dùng hai đường Bézier travel (0,22 · 0,70 · 0,22 · 1) và release (0,28 · 0 · 0,66 · 0,62). Các giá trị tốc độ compositor là đơn vị cấu hình. Chuyển workspace không giữ vận tốc vật lý như bộ giải QML. Giảm chuyển động của shell không tự thay cấu hình Hyprland, HyMission hay Hyprlock.
- Không phát hiện dock riêng hay đích thu nhỏ cửa sổ kiểu Genie. Ứng dụng Wayland tùy ý không cung cấp mặt nạ và vị trí nguồn cho hiệu ứng chuyển liên tục từ cửa sổ sang Island. Giữ chuyển cửa sổ, workspace đặc biệt, nhận diện media và mở ứng dụng theo khả năng giao thức. Không có API riêng của SpringBoard hay SystemAperture.

## Nguồn kỹ thuật

Các mốc video WWDC, GIF SwiftPizza, REA, HIG, ActivityKit, SwiftUI, WidgetKit, Atoll, impasto, BrimDeck và giấy phép ở [phụ lục nghiên cứu](2026-12-14-apple-motion-research.md). Dùng phương pháp và phép đo công khai, tự triển khai QML, không nhúng hình ảnh hay mã độc quyền Apple. Tham khảo thêm [CASpringAnimation](https://developer.apple.com/documentation/quartzcore/caspringanimation), [Qt FrameAnimation](https://doc.qt.io/qt-6/qml-qtquick-frameanimation.html), [TapHandler](https://doc.qt.io/qt-6/qml-qtquick-taphandler.html), [MultiEffect](https://doc.qt.io/qt-6/qml-qtquick-effects-multieffect.html), [Quickshell](https://quickshell.org/docs/), [MPRIS](https://specifications.freedesktop.org/mpris-spec/latest/Media_Player.html) và [Hyprland](https://wiki.hypr.land/). Tra Context7 theo tài liệu Qt 6, Quickshell 0.3.0 và Hyprland hiện hành, sau đó đối chiếu với bản chạy thật Qt 6.12.1, Quickshell 0.3.2, Hyprland 0.57.2 và Hyprlock 0.9.8. Chỉ mục không có đầy đủ phiên bản vá tương ứng.

## Đo trên khung hình

Cùng mã sản phẩm, cùng máy và đầu ra Wayland riêng 1920×1080 cấu hình 144 Hz, Sway headless, GLES2 và GPU Intel. Đọc vùng 500×210 qua wlr-screencopy, dùng mốc hoàn tất từng lần lấy ảnh. Khung hình có thể lặp. Khoảng cách lấy mẫu không phải FPS hiển thị hoặc độ trễ từ thiết bị nhập đến photon. Video ghép hai lần chạy độc lập, lấy mẫu lại ở 60 fps, 404 khung. Các tác vụ trong cảnh tách là sự kiện IPC của bài đo. Sản phẩm không tạo dữ liệu minh họa.

| Chỉ số | Trước | Sau |
|---|---:|---:|
| Mở 32 → 160 px, mốc 10% và 90% sau dwell | 25 và 117 ms | 38 và 202 ms |
| Mở, khoảng 10–90% | 92 ms | 164 ms |
| Đỉnh mở so với hành trình 128 px | 162 px · 1,56% | 165 px · 3,91% |
| Nằm hẳn trong ±2 px sau khi hết dwell | 148 ms | 439 ms |
| Thu, khoảng 10–90% | 122 ms | 122 ms |
| Độ vượt đích khi thu | 0% | 0% |
| Thu ổn định ±2 px sau grace | 221 ms | 219 ms |
| Hover, số mẫu và p50 / p95 / tối đa | 569 · 6,07 / 6,14 / 6,33 ms | 569 · 6,08 / 6,14 / 6,30 ms |
| Hai hoạt động, số mẫu và p95 | 571 · 6,11 ms | 570 · 6,13 ms |
| 10 lần đổi đích Dashboard, số mẫu và p95 / tối đa | 568 · 6,15 / 13,45 ms | 566 · 6,17 / 13,47 ms |

Mở đạt 90% sau khoảng 302 ms tính từ lúc rê vào, so với 217 ms trước đây. Đây là đánh đổi có chủ đích để vỏ và nội dung cùng đến, với phần nảy còn lại nhỏ. Lần đo trước bản tinh chỉnh cuối là 159 ms cho 10–90%. Đo trực tiếp video WWDC23 ISS Flyover cho khoảng 267 ms và đỉnh vượt 3,39%, GIF SwiftPizza cho khoảng 180 ms mở và 300 ms thu. Rice gần biên độ của ISS hơn, vẫn mở nhanh hơn cả hai mẫu và ưu tiên đóng nhanh cho chuột. Bản ghi không cho biết công thức riêng của Apple. Chưa đo iPhone thật.

Dữ liệu gồm quỹ đạo [trước](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/before-gpu-hover.csv) và [sau](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/final-gpu-hover.csv), [mốc sự kiện và phân vị](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/final-gpu.metrics). Đo từ đường viền trên nền đen. Cảnh Dashboard tràn khỏi vùng 210 px, chỉ dùng để kiểm tra nhịp lấy mẫu. Kiểm tra vị trí ngang, vùng nhập và kết quả đảo chiều độc lập bằng QTest và Hyprland.

## Chi phí và độ ổn định

| Phép đo tiến trình Quickshell | Trước | Sau |
|---|---:|---:|
| GPU lab, nghỉ 15 giây, CPU tích lũy | 0,00 s | 0,00 s |
| Cùng lượt, thời gian render của GPU | 0,155 ms | 0,129 ms |
| 24 lần chuyển Dashboard, CPU tích lũy | 1,27 s | 1,27 s |
| Cùng lượt, thời gian render của GPU | 1.207,40 ms | 1.198,25 ms |
| Hai lượt chạy song song, PSS + SwapPss sau 12 giây nghỉ | 192,21 / 180,21 MiB | 192,33 / 182,27 MiB |
| Cùng phép đo, RSS | 281,94 / 276,62 MiB | 282,22 / 269,08 MiB |
| Sau 40 lần đổi trạng thái và nghỉ 6 giây, PSS + SwapPss | 173,8 / 171,5 MiB | 172,9 / 174,4 MiB |
| Số mô tả tệp sau làm nóng → sau 40 lần | 58 → 56 | 58 → 56 |

CPU lấy từ /proc theo đơn vị tick, GPU từ drm-engine-render khử trùng theo drm-client-id, bộ nhớ từ smaps_rollup. Đây là thời gian GPU riêng của shell. Lượt A/B nối tiếp đầu tiên cho RSS tăng 47,92 MiB và PSS tăng 14,14 MiB. Khi lặp, RAM cư trú biến động mạnh ngay cả trên bản cũ. Vì máy có swap và trang chia sẻ, đã đo thêm hai cặp chạy đồng thời, đảo thứ tự khởi chạy và tính cả SwapPss. Chênh lệch khi nghỉ còn khoảng 0,1–2,1 MiB. Không thấy số mô tả tệp hoặc bộ nhớ tăng liên tục trong cửa sổ đo. Chưa đủ bằng chứng kết luận không bao giờ rò rỉ hoặc GPU giảm có ý nghĩa thống kê.

Nguồn đo [A](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/before-gpu.lab.json) và [B](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/stage-gpu.lab.json) có thứ tự giây đơn điệu, giây CPU, ms GPU, RSS, PSS, số mô tả tệp. Hai lượt ghép [A](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/before.paired) và [B](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/stage.paired) thêm PSS, SwapPss, Private_Dirty và Pss_Anon theo MiB. Lượt CPU/GPU 24 lần có trước xử lý ghim thiết bị và kéo chậm cuối cùng. Lượt RAM ghép có trước sửa nhấn giữ. Bài đo khung hình cuối và toàn bộ kiểm thử đã chạy với đúng mã tích hợp.

## Kiểm chứng trực tiếp và giới hạn

- **Máy thật.** Xác nhận liên kết cấu hình đến `/home/admin/Projects/dotfiles-live`. Trước khi sửa, eDP-1 1920×1080, 144,005 Hz, tỷ lệ 1. Đã thu 169 khung khi rê vào, rời và đảo chiều. Trong 20 giây nghỉ, CPU shell 0,00%, GPU 0,04 ms, RSS 270,16 MiB, PSS 192,04 MiB và 75 mô tả tệp. Hai đợt 8 thao tác trong khoảng 4,67 giây mỗi đợt sử dụng 11,12% và 14,57% một lõi cùng 242,25 và 254,24 ms GPU. [Dữ liệu](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/before.stats).
- **Sau tích hợp.** Quickshell nạp lại cấu hình ngay trong PID 1200, NRestarts = 0, IPC trả ok. Hyprland PID 1034 không báo lỗi cấu hình, trả đúng travel 3,4 và release 1,8. Không khởi động lại hoặc mở khóa máy. Hypridle đã khóa và tắt đầu ra vật lý trước khi đo lại. Bài [compositor trên máy](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/live-compositor.log) thấy lớp nhận thao tác đóng nhưng hết thời gian 6 giây khi chờ bộ đệm mở rộng. Đã gọi dismiss và kiểm tra chỉ còn bar cùng Island x=248, rộng 1622, cao 46. Chưa xác nhận chuyển động sau sửa trên eDP-1 đang sáng. Trong 30 giây khóa, trước → sau lần nạp cuối, CPU shell 0,00% → 0,067% một lõi, GPU 0 → 0 ms, mô tả tệp trở về 75. Không so sánh RAM đang khóa với máy đang hiển thị.
- **Hyprland riêng.** Dùng Hyprland 0.57.2 chạy lồng trên Wayland qua Niri và Sway, đầu ra 1916×1051, tỷ lệ 2, 60 Hz. Dùng đúng cấu hình chuyển động của từng bản và shell tương ứng. Bài kiểm tra lấy PID phiên riêng và kiểm tra tiến trình còn sống thay cho truy vấn dịch vụ systemd của máy. Ba lượt mở, thu, đảo chiều và thu cuối của mỗi bản giữ nguyên tọa độ ngang và trả về x=1, rộng 956, cao 46. Trung vị cấp bộ đệm 51,1 → 51,2 ms, trả vùng nhập 26,1 → 29,6 ms, thu hồi bộ đệm 1.405,7 → 1.427,0 ms, gồm 1 giây giữ bộ đệm sau khi lò xo dừng. [Trước](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/isolated-before.json) · [Sau](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/isolated-stage.json).
- **Hình ảnh 2×.** Đã thu 119 khung trước và 121 khung sau khi chờ cảnh báo khởi động phiên riêng biến mất. So sánh gần mốc 360 ms từ đầu mỗi lượt cho thấy [chữ bị cắt ở bản cũ](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/nest-before1.png) và [nội dung co theo vỏ ở bản mới](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/nest-stage1.png). [Khung sau khi mở](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/evidence/nest-stage2.png). Hình nền mặc định của hai lần khởi động khác nhau. Các khoảng lấy mẫu ở đây gồm chi phí gọi grim, không dùng để suy ra tốc độ trình chiếu.
- **Tương tác.** Trong Wayland riêng, thử chuột, cuộn, ghim thẻ thứ hai, mở Launcher, bấm giờ, tạm dừng, tiếp tục, kết thúc và nạp lại. Tác vụ upload chạy curl qua file:// ở máy thử, tệp sao chép khớp từng byte, trạng thái running → completed → hết hạn. Thử giữ chuột 215 ms trước khi kéo đã tìm ra lỗi hover chiếm quyền. Sau sửa kéo được về 42 px và mở lại. mpv và plugin MPRIS thật đã phát video không âm thanh, chuyển toàn màn hình và cửa sổ, tạm dừng, phát tiếp và chuyển tệp. Thử hai đầu ra, đổi tỷ lệ 1,25 → 1,5, tháo đầu ra và kiểm tra số màn hình 2 → 1.
- **Giới hạn phần cứng.** Dùng nguồn dữ liệu sản phẩm UPower, PipeWire và Bluetooth. Đường sự kiện sạc, tai nghe, camera, micro, quay và chia sẻ màn hình có kiểm thử mô phỏng hoặc kiểm tra mã, chưa thao tác các thiết bị thật. Phiên thử không có PipeWire của người dùng. Chưa xác nhận trực tiếp cột âm thanh, ảnh bìa từ dịch vụ mạng, Raise, ghép đôi, ghi màn hình, mở khóa, thao tác HyMission hoặc đổi nền trên máy thật. Hyprlock nạp trên màn hình thử, hiển thị đúng đồng hồ, dùng nền dự phòng do môi trường pixman thiếu DMA-BUF. Cấu hình khóa mới có hiệu lực ở lần khóa mới.
- **Hồi quy.** Smoke 41, performance 43, hai lần full mỗi lần 586 bài trong 152,414 và 152,713 giây. Không có bài bỏ qua. Bao gồm validator, 24 trường hợp bảng màu Matugen và QML native. Đã sửa điều kiện vùng nhập, điều chỉnh dao động ngăn bên sau khi đo biên gần ngưỡng, kiểm tra đổi bài, nhận thao tác, thay hoạt động giữa chừng, giảm chuyển động và dọn tài nguyên. Thời gian chạy bộ thử không biểu thị FPS.


## Phạm vi tệp và khôi phục

Giữ nguyên các chỉnh sửa có trước và tệp chưa được Git theo dõi. Làm việc trên bản sao cách ly từ cấu hình thực tế, không dùng HEAD làm bản gốc. Không cài gói hệ thống, không thêm phụ thuộc chạy, không ghi đè tệp chủ đề được sinh hoặc dữ liệu cá nhân. Các công cụ thử Sway, Weston, Niri và mpv-mpris được giải nén trong vùng tạm và kiểm tra với gói Arch. Bản thử Weston và Sway trực tiếp không tương thích phiên bản giao thức với Hyprland, nên lần đo lồng dùng Niri giữa Sway và Hyprland.

Chạy lệnh sau từ tài khoản hiện tại để quay lại đúng nội dung trước thay đổi. Thao tác này cũng thu hồi các tệp mới trong danh sách, gồm báo cáo ở kho mã. Bản lưu, video và số đo trong thư mục checkpoint vẫn còn.

```sh
python3 /home/admin/.local/state/rice-motion-20261214.yZFdZx9I/apply.py rollback
```

Để áp dụng lại, đổi đối số cuối thành `install`. Script kiểm tra SHA-256 trước khi ghi, từ chối khi có xung đột, nạp lại shell và Hyprland nếu cấu hình tương ứng thay đổi. Nếu gặp Conflict, giữ tệp có sửa đổi, đối chiếu riêng với hai bản trong checkpoint. Đã thử khôi phục, áp dụng lại và từ chối khi có sửa đổi mới trên bản sao, không chạy khôi phục trên desktop chính. [Danh sách và dấu kiểm tra](/home/admin/.local/state/rice-motion-20261214.yZFdZx9I/hashes.json).

| Tệp trong dotfiles-live | Thay đổi |
|---|---|
| [`bin/rice-activity`](/home/admin/Projects/dotfiles-live/bin/rice-activity) | Sửa |
| [`config/hypr/config/animations.lua`](/home/admin/Projects/dotfiles-live/config/hypr/config/animations.lua) | Sửa |
| [`config/hypr/hyprlock.conf`](/home/admin/Projects/dotfiles-live/config/hypr/hyprlock.conf) | Sửa |
| [`config/quickshell/rice-shell/bar/BarButton.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/bar/BarButton.qml) | Sửa |
| [`config/quickshell/rice-shell/bar/TrayContextMenu.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/bar/TrayContextMenu.qml) | Sửa |
| [`config/quickshell/rice-shell/bar/Workspaces.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/bar/Workspaces.qml) | Sửa |
| [`config/quickshell/rice-shell/dashboard/Dashboard.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/dashboard/Dashboard.qml) | Sửa |
| [`config/quickshell/rice-shell/island/ActivityContent.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/ActivityContent.qml) | Sửa |
| [`config/quickshell/rice-shell/island/Island.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/Island.qml) | Sửa |
| [`config/quickshell/rice-shell/island/IslandContentMotion.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/IslandContentMotion.qml) | Sửa |
| [`config/quickshell/rice-shell/island/IslandSatellite.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/IslandSatellite.qml) | Thêm |
| [`config/quickshell/rice-shell/island/IslandShape.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/IslandShape.qml) | Sửa |
| [`config/quickshell/rice-shell/island/IslandSpring.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/IslandSpring.qml) | Sửa |
| [`config/quickshell/rice-shell/island/IslandState.js`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/IslandState.js) | Sửa |
| [`config/quickshell/rice-shell/island/NotificationBanners.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/island/NotificationBanners.qml) | Sửa |
| [`config/quickshell/rice-shell/launcher/Launcher.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/launcher/Launcher.qml) | Sửa |
| [`config/quickshell/rice-shell/services/ActivityState.js`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/services/ActivityState.js) | Sửa |
| [`config/quickshell/rice-shell/services/DeviceActivities.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/services/DeviceActivities.qml) | Thêm |
| [`config/quickshell/rice-shell/services/LiveActivities.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/services/LiveActivities.qml) | Sửa |
| [`config/quickshell/rice-shell/services/qmldir`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/services/qmldir) | Sửa |
| [`config/quickshell/rice-shell/settings/SettingsWindow.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/settings/SettingsWindow.qml) | Sửa |
| [`config/quickshell/rice-shell/shell.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/rice-shell/shell.qml) | Sửa |
| [`config/quickshell/wallpaper-switcher/shell.qml`](/home/admin/Projects/dotfiles-live/config/quickshell/wallpaper-switcher/shell.qml) | Sửa |
| [`docs/DEVELOPMENT.md`](/home/admin/Projects/dotfiles-live/docs/DEVELOPMENT.md) | Sửa |
| [`docs/audits/2026-12-14-apple-motion-research.md`](/home/admin/Projects/dotfiles-live/docs/audits/2026-12-14-apple-motion-research.md) | Thêm |
| [`docs/audits/2026-12-14-apple-motion.md`](/home/admin/Projects/dotfiles-live/docs/audits/2026-12-14-apple-motion.md) | Thêm |
| [`docs/audits/2026-12-14-desktop-audit.md`](/home/admin/Projects/dotfiles-live/docs/audits/2026-12-14-desktop-audit.md) | Thêm |
| [`docs/plans/task.md`](/home/admin/Projects/dotfiles-live/docs/plans/task.md) | Sửa |
| [`tests/test_dashboard_motion.py`](/home/admin/Projects/dotfiles-live/tests/test_dashboard_motion.py) | Sửa |
| [`tests/test_device_activities.py`](/home/admin/Projects/dotfiles-live/tests/test_device_activities.py) | Thêm |
| [`tests/test_island_mask_regression.py`](/home/admin/Projects/dotfiles-live/tests/test_island_mask_regression.py) | Sửa |
| [`tests/test_stopwatch.py`](/home/admin/Projects/dotfiles-live/tests/test_stopwatch.py) | Thêm |
