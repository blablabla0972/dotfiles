# Nghiệm thu bản sửa Rice ngày 15/12/2026

Đã đối chiếu 100 mã duy nhất, tên và SHA-256 từng ghi chú với ZIP, kiểm CRC toàn gói và so 366 SHA-256 nguồn với bản trước sửa tại b1da663b. [Bảng trước và sau](2026-12-15-coverage.md) có 180 dòng, gồm 141 đạt trong phạm vi thử, 7 một phần và 32 đối chiếu hoặc hiệu chỉnh. Không cộng các dòng trùng nhau thành số lỗi.

Căn cứ ban đầu gồm báo cáo, CSV và ZIP do chủ máy cung cấp. Mốc kiểm nguồn trong ZIP là 09:14:46 và mốc kiểm Git là 09:15:11 giờ Việt Nam. Báo cáo gốc ghi hai lần AuditTrove lỗi -32603. Trong đợt sửa này, các tác vụ phản biện độc lập đã kiểm lại mã, bài thử và quy trình đưa bản sửa vào kho.

## Thứ tự xử lý

1. **Khôi phục và dữ liệu.** Bảo toàn bản dự phòng Settings, khóa giao dịch theme trước khi đọc nguồn, kiểm phiên bản trước khi thay thế, ghi trạng thái chờ phục hồi sau khi bị ngắt. Preview màn hình chỉ xóa nhật ký sau khi xác nhận hoàn tác. Kiểm tra vị trí cửa sổ đúng output khi khôi phục phiên.
2. **Phiên và quyền điều khiển.** Bổ sung kiểm tương thích Qt và commit plugin, startup có chẩn đoán, khóa màn hình qua một helper, chặn trả lời muộn khi đổi modal, bảo vệ preedit. Ưu tiên khởi chạy app và action qua transient service. Nếu phải chạy trực tiếp thì không bảo đảm cách ly cgroup.
3. **Thao tác hằng ngày.** Thêm chọn, ghim và ẩn nguồn phát, mốc Stopwatch, kết quả Focus gần nhất, truy cập tray với Super+F10, tạm dừng lịch sử clipboard, thử lại preview, chẩn đoán và khôi phục ảnh sau lỗi. Ghi chú riêng về thiết bị ở bảng dưới.
4. **Chuyển động và hồi quy.** Giữ hệ số spring, sửa bước nhảy khi đổi tab và lấy thời gian đơn điệu tại lần đồng bộ khung. Nạp bộ chọn nguồn phát khi cần. Xem [số đo trước và sau](2026-12-15-motion-research.md).

## Bổ sung sau phản biện

| Nhóm | Trước sửa | Kết quả sau sửa và giới hạn |
|---|---|---|
| Clipboard · 030 | Khởi động lại watcher hoặc bật lại nhanh làm ghi nhầm mẫu đã sao chép trong lúc tạm dừng. Có 6/10 lần bật nhanh bị ảnh hưởng. | Ngắt đăng ký khi dừng và bỏ sự kiện đầu khi đăng ký lại. 0/10 lần rò trong phép thử lặp, kể cả kiểm riêng sau restart. Giữ cờ dừng khi khách ngắt trước khi nhận phản hồi, bỏ dữ liệu nếu chủ đóng kênh lúc đọc. Không báo đang ghi nếu xóa cờ thất bại. 21 ca clipboard đạt. Với nguồn chỉ cho dán một lần, hãy dán trước khi bật lại vì wl-paste có thể dùng mất lượt đọc. |
| Hotspot · 036 | Timeout cho phép ghi tiếp khi yêu cầu trước còn chạy. | Chờ phản hồi muộn, sau 20 giây báo chậm và sau 40 giây tiếp theo mới dừng worker riêng. Chỉ đọc trạng thái sau khi worker thoát. Không phát lại thao tác. Bật Wi-Fi cần xác nhận riêng. Mặc định giữ Wi-Fi nếu thất bại. Đợt bảy bổ sung tùy chọn tắt lại cho riêng lần thử đó, xem điều kiện dưới đây. |
| Ghi hình · 038 | Dừng cưỡng bức có thể tạo MKV rỗng. | Thông báo ghi rõ đường dẫn, tách trường hợp không có dữ liệu và tệp chưa hoàn chỉnh. Thử wf-recorder trên màn hình Sway tổng hợp. ffprobe đọc được 30 khung H.264 1920×1080 sau SIGINT. SIGKILL để lại 0 byte, không thể khôi phục nội dung. Công cụ chọn output, thông báo và gọi bước kết thúc được giả lập. |
| Trợ năng · 067, 091 | Thanh trượt mất thiết bị vẫn có cờ khả dụng, đổi kích thước khiến focus ngoài vùng nhìn. | QTest và AT-SPI xác nhận tắt cờ khả dụng, không phát lệnh, chuyển focus sang điều khiển kế tiếp. Với Power và UPower giả ở bốn kích thước, thu từ 860×450 còn 520×280 đưa hàng Performance từ y=623–718 về 181–276. Qt vẫn liệt kê hai cặp điều chỉnh, mỗi lần gọi chỉ phát một lệnh hợp lệ. |
| Ngôn ngữ · 070, 071 | Ngó Sen có thể gửi Enter hoặc Escape ngay sau khi kết thúc preedit. Các ngày trong tuần ghi cứng bằng tiếng Anh. | Thử hai ô Launcher, 12 ca cơ bản và 4 ca giữ phím hoặc Space rồi Enter trên Fcitx5. Bản đầu nhả chặn theo sự kiện thả phím, xem các ca giao nhau ở đợt sáu. Giới hạn 1 giây dựa trên lần nhấn giữ đến sau 501 ms. Sau chọn ứng viên chỉ bằng chuột, phím tiếp theo trong khoảng này vẫn có thể bị chặn. QML kiểm ba locale và bản dịch trong bộ nhớ. Giữ thứ Hai đầu tuần và giờ 24 giờ. |
| Cuộn · 072 | Một số cập nhật chỉ có pixel bị bỏ qua. Cuộn chéo vừa chuyển workspace vừa trượt dải ngang. | QQuickWindow nhận sự kiện chuột và touchpad tổng hợp, kiểm hai trục, đảo hướng, kết thúc cử chỉ và rời vùng. Cùng chuỗi nghiêng dọc chuyển 4 bước, lệch ngang 36 → 0 px. Cuộn ngang riêng vẫn hoạt động. |
| Lịch · 073 | RANGE=THISANDFUTURE làm các lần sau hiện sai giờ. | ICalGLib xử lý đổi giờ hoặc hủy từ một lần lặp, ngoại lệ riêng, SEQUENCE và DST. Dữ liệu mơ hồ, đổi quy tắc hoặc dịch hơn 30 ngày được cảnh báo. Giới hạn 10.000 lượt xử lý, giữ ba sự kiện. Deadline tiến trình vẫn cần thiết khi thư viện tiếp tục gọi callback. |
| Tray · 023 | Menu có thể giữ mục con đã xóa. | Trên Sway và D-Bus riêng, Qt mở menu bằng phím, xóa submenu đưa về menu gốc, khi exporter thoát thì popup đóng. Cửa sổ thử nhận lại phím sau cả ba nhánh kích hoạt mục con, Escape và mất ứng dụng. Hàm mở tray được gọi trực tiếp. |
| Media · 015 | Chưa có kiểm chứng chọn nguồn qua D-Bus. | Ba lượt với hai dịch vụ MPRIS dữ liệu giả xác nhận ghim, ẩn, chọn lại, chuyển đúng lệnh Next và mất ghim khi nguồn đăng ký lại. Không phát âm thanh thật. |

### Kiểm tra bổ sung với hai đầu ra và portal

**077 · Bộ chọn hình nền.** Trước sửa, khi Sway tắt màn hình B, Qt nhận cửa sổ đã ẩn rồi mới chuyển nó sang A. Tiến trình còn giữ khóa khiến yêu cầu mở sau không hiện. Hiện lại ngay trong tín hiệu đổi màn hình gây đệ quy trong bản thử. Bản cuối đợi vòng sự kiện kế tiếp, chỉ hiện lại nếu có màn hình hợp lệ và chưa đóng. Ca WallpaperOutputTests thất bại trên bản trước và đạt sáu lần liên tiếp sau sửa. Kiểm lại bằng ảnh trên từng đầu ra khi thay đổi 2→1→0→1→2, mở trùng, thiếu đích, đổi focus trước khi chạy, nhấn Escape và mở lại. Bốn ca gọi hàm tạo lệnh dùng tên màn hình đang focus của Sway thay cho Hyprland. Chưa thử cổng vật lý. Bộ chạy cô lập cũng xóa WAYLAND_SOCKET để ứng dụng thử không kế thừa kết nối Wayland từ ngoài.

**056 · Portal.** Hai phép kiểm riêng trên phiên hiện tại xác nhận dịch vụ không công bố org.freedesktop.portal.Secret. Introspection không liệt kê giao diện và truy vấn thuộc tính version trả lỗi không có giao diện. Không tự chuyển sang GNOME Keyring hay KWallet vì lựa chọn đó ảnh hưởng tới nơi ứng dụng lưu bí mật. Các giao diện còn lại trả phiên bản như ghi trong bảng đối chiếu. Phiên bản không chứng minh yêu cầu của ứng dụng hoàn tất.

**056.1 · Đối chứng Secret.** Trong bwrap với HOME trắng, giao diện vẫn vắng khi đã chạy GNOME Keyring nhưng giữ cấu hình mặc định. Chỉ thêm lựa chọn GNOME cho Secret trong lab, ứng dụng cô lập mang metadata Flatpak thử nhận mã 0 và FD 64 byte. Chỉ đo kích thước, không đọc nội dung. KWallet mở hộp thoại và chưa trả lời sau 4,2 giây. Không thay nơi lưu bí mật trên máy.

### Kiểm chứng bổ sung ở giai đoạn bốn

| Hạng mục | Lỗi hoặc giới hạn trước đó | Sửa và nghiệm thu |
|---|---|---|
| 004, 052 · systemd | Kiểm chuỗi lệnh chưa chứng minh phục hồi | User manager thật với các unit riêng, tiến trình giả. Ba lần khởi động lỗi đều vào journal, Safe Mode chạy một lần rồi giữ trạng thái. Sau khi sửa stub và resume, readiness trở lại và Safe Mode tắt. Gọi start lặp không tạo PID thứ hai. Dịch vụ idle phục hồi sau lỗi khi đã sẵn sàng. |
| 007, 008 · Hyprland | Cửa sổ Steam ban đầu rỗng bị đặt 0 0. Phủ định xdg_tag bỏ sót .exe thiếu metadata. | [Mã so khớp](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/desktop/rule/windowRule/WindowRule.cpp) loại trường thiếu trước khi chạy regex. Gắn thẻ game trước các rule float, bỏ ép tắt fullscreen và loại modal khỏi nhánh game. 10 ca Lua/RE2 với TagKeeper thật, 54 mẫu hình học và 6 tình huống đổi tên/mode. Đợt sáu đã kiểm lại khi map và đổi tiêu đề trên Hyprland lồng. |
| 019, 038 · Ghi hình | ExecStopPost của transient unit nhận nguyên văn %E. Lệnh stop có thể gặp phiên ghi khác sau truy vấn. | Truyền chung đường dẫn script qua môi trường, khóa lệnh Rice và kiểm InvocationID. Unit thử riêng với Quickshell và wf-recorder trên Sway ghi 44 khung H.264. Hai lỗi truy vấn đổi badge sang chưa xác minh, giữ chặn thao tác, sau đó phục hồi. Báo đúng tệp rỗng, cho quay lại và hủy chuẩn bị treo trong 0,14 giây. Lệnh systemctl ngoài Rice không tham gia khóa. |
| 022, 037 · DND và nguồn | Cần chứng minh phục hồi không có sự kiện và xử lý từ chối | Quickshell offscreen với chuỗi fullscreen 2 → lỗi → 2 → 0 → 2 giữ lựa chọn qua lỗi và tự thử lại. Kiểm nhãn thiếu quyền Sleep và Restart, hủy bằng Escape và quá hạn. Lỗi tắt máy giả chỉ phát một lệnh sau xác nhận và mở lại đúng lý do. |
| 023, 072 · Phím | Trước chỉ gọi trực tiếp hàm mở tray | wtype gửi Super+F10 qua Sway và IPC. Menu, Shift+F10, submenu, Escape và mất exporter đều trả focus về ứng dụng Qt. Lua kiểm binding của tray và 41 cấu hình workspace. QTest kiểm các phím bộ chọn, kể cả Enter bàn phím số. Đợt sáu kiểm giao thức global với bàn phím ảo. |
| 033, 035 · Thiết bị | Báo route trước khi có node làm mất yêu cầu. Đổi profile có thể chọn sai cổng. | Hiện tên cổng đang dùng và xóa lỗi cũ. Chờ kết thúc lệnh và đúng node, chuyển thêm route nếu cần trước khi chọn mặc định. Fixture có hai cổng ra và một micro thuộc profile khác. Bluetooth giữ số 0 đầu qua cập nhật có ANSI, kiểm riêng hủy và ghép thành công. Thiết bị giả. |
| 042, 081 · Theme | SIGKILL để lại palette dở dang làm bản sao lần sau | Lưu revision dự kiến trước khi ghi tệp và thiết lập. Dưới khóa, kiểm phạm vi đường dẫn cùng bản sao trước khi phục hồi. Chạy tiến trình con thật, gửi SIGTERM và SIGKILL ngay sau lần thay đầu. Kiểm đúng byte, liên kết và token cả trước khi tạo snapshot mới. Kiểm thêm alias cùng đích, đích ảnh cũ bị mất, marker cũ, bản sao hỏng và sửa đổi khác. Xung đột dừng với rollback_incomplete. Không cam kết chịu mất điện. |
| 053, 100.2 · Nghỉ và khóa | Chế độ tự phát hiện hyprlock bỏ sót helper nên nhả chặn ngủ trước khi khóa xong | Dùng inhibit_sleep = 3. Hypridle 0.1.8 với login1 và notifier giả đợi khóa đúng 4/4. Ba chuỗi chạy Hyprlock thật trên Sway với PAM giả, chuyển tiếp locked() qua notifier thử, giữ khóa qua resume mô phỏng. Awake dùng lệnh systemd-inhibit thật với login1 giả, không phát marker khi giữ. Khi nhả, dim, lock, DPMS, suspend lần lượt ở 1,026, 2,023, 3,022, 4,020 giây với ngưỡng rút ngắn. |
| 071 · Tiếng Việt | Sen gõ lặp dấu trong Alacritty/Vim | Alacritty=5 chọn Preedit riêng, đúng 3/3, đối chứng GTK4 vẫn dùng Sen. GTK3/4 module và tự chọn đều gõ đúng trong thử nghiệm Preedit. Code::Blocks qua XWayland lưu đúng chú thích và mã C++. Electron 44 native Wayland đạt 3/3 khi tắt XWayland và dùng profile thử. Hai ứng dụng sau chuyển ngôn ngữ bằng fcitx5-remote. |
| 076 · Rút đầu ra | Chưa tháo đúng lúc nạp Home hoặc đang dán | Ba lượt, mỗi lượt chín chuỗi trên mô hình có sáu registry. SystemTelemetry 0 → 1 → 0. Focus giữ định danh và deadline. Thử Sway tắt đầu ra khi Settings đang mở, clipboard hiện hoặc chờ dán, kiểm cửa sổ trên B và nhả chủ. Mô phỏng bước trước khi Settings tạo xong và backend dán. |

**Khi không có xác nhận khóa.** Trên login1 giả, hypridle vẫn giữ bộ chặn ở giây thứ hai trước khi nhận xác nhận muộn. Thử tiếp với một chu kỳ mất thông báo, bộ chặn vẫn còn ở giây thứ sáu và chu kỳ tiếp theo nhả đúng khi nhận xác nhận. Nếu compositor không công bố giao thức ngay từ đầu, hypridle 0.1.8 báo `Sleep inhibition disabled`. Trong tình huống này cả lệnh trước ngủ và lệnh khóa đều được gọi nhưng không có yêu cầu giữ chặn nào. Xem [hướng dẫn kiểm tra khi phục hồi](../RESTORE.md).

**Giới hạn vận hành.** Logind có hạn chờ và cần thông báo khóa từ compositor. Hyprland hiện công bố hyprland_lock_notifier_v1 v1. Không kiểm mật khẩu thật, DPMS, PAM hoặc ngủ máy. Hyprlock 0.9.8 gặp SIGSEGV khi PAM giả trả lỗi ngay cả với cấu hình tối thiểu, chưa quy cho cấu hình Rice. Electron từng gặp SIGSEGV ở fixture khác trước khi có kết quả gõ, chưa xác định nguyên nhân. Đợt sáu kiểm lại GTK và popup bằng phím ảo có bảng mã ổn định. Giữ Preedit riêng cho Alacritty.

### Kiểm tra Hyprland cô lập và lỗi phát hiện thêm ở đợt sáu

Sway thử dùng GLES2 và yêu cầu wlroots tạo xdg-shell v6 thay cho v5 bằng thư viện chỉ nạp vào tiến trình thử. Hyprland 0.57.2 chạy trong bwrap với HOME, bus và socket Wayland riêng, có renderD128 và thông tin GPU cần thiết, không có card KMS, thiết bị nhập hay bus của máy. Chỉ dùng ứng dụng và dữ liệu thử. Cấu hình tối thiểu thay đổi theo từng kịch bản.

| Mã | Tái hiện trên bản trước | Cách xử lý và kiểm tra lại |
|---|---|---|
| 047 | Tiến trình chết sau khi gửi lệnh. Trạng thái vẫn là 1920, watcher bỏ nhật ký rồi lệnh đang chờ hạ về 1280. | Gửi lại rule cũ khi cùng danh tính, topology và trạng thái cũ. Kiểm tra lại trước khi xóa nhật ký. Fixture trễ giữ 1920. Trong hai phiên thật với eDP-2 ảo, không UI, scale 2 → 1 → 2 sau 15,26 và 15,31 giây. Kiểm SIGKILL ở hai biên apply_rule, sai token, thay đổi ngoài, Recover, Cancel và Keep qua reload. Dùng tiến trình riêng chạy watch thay bộ hẹn giờ systemd. |
| 050 | Chuyển cửa sổ trước khi tạo name:dev vẫn tạo workspace trên màn hình đang focus. | Trong cùng lượt Lua chỉ chuyển workspace thường vừa được tạo nếu không active, không toàn màn hình và chỉ có đúng cửa sổ đã xác minh. Ba lần với bốn cửa sổ Alacritty mỗi lần, mô tả giả để ánh xạ cổng. Cửa sổ tới đúng output, nổi, focus giữ nguyên, từ chối chuyển workspace đã có khi xung đột. Nếu relocation bị từ chối, cửa sổ mới có thể ở sai đích, kiểm kê cuối báo khôi phục chưa đầy đủ. |
| 007, 008 | Ở 640×360, terminal 600×320 lấn 8 đơn vị vào thanh 48. | Trừ chiều cao thanh chuẩn 40 và hai lề 20, tối đa 500. Terminal còn 600×280. Xem 13 ảnh Qt cùng 18 lần đo client Wayland, 9 trạng thái đầu ra. Màn xoay 90° scale 1,5, QDialog nổi và game thử giữ fullscreen. Không suy rộng sang thanh cao hơn 80, Steam hay Wine thực. |
| 071 | Enter khi chưa nhả chữ cuối có thể kích hoạt sớm, giữ Tab hoặc ↓ lọt qua, chọn ứng viên bằng chuột nuốt Enter đầu ở cả hai ô. | Giữ chặn sau preedit, nuốt phím lặp, chỉ chấp nhận Enter độc lập khi cặp mã quét khớp và focus, lựa chọn, revision còn hợp lệ. 14 ca Qt, 40 lượt Fcitx trên hai ô. 8/8 lượt chuột rồi Enter thường hoặc số, nhấn nhanh hoặc giữ, kích hoạt đúng một lần khi nhả. |
| 023, 039 | Thiếu kiểm phím global và chụp vùng trên compositor đích. | Super+F10 qua GlobalShortcut, cả kích hoạt, Escape và mất exporter đều trả focus. Dùng panel tối giản và resolve_binds_by_sym trong lab. Ba lượt chụp vùng đổi nền khi đang chọn, PNG 320×200 giữ màu trước đổi, clipboard trùng byte. Hủy không tạo tệp hoặc đổi clipboard. |

**Bộ gõ.** Đo vị trí QuickPhrase ở 10 tình huống với PanelWindow và kết quả tìm giả. Cả tám lượt chốt “đi” đều kích hoạt đúng một lần. Hai lượt dùng Return thay vì chọn ứng viên giữ nguyên “rice”, không có kết quả để chạy. Thử cho phím điều hướng qua sau một vòng Qt vẫn làm giữ Tab đổi nhóm. Vì vậy Tab, ↓ hoặc Esc ngay sau chọn bằng chuột có thể bị chặn một lần trong tối đa một giây. Không suy rộng quy tắc mã quét Fcitx sang bộ gõ khác.

**Đính chính GTK.** Gán BackSpace đúng mã 14 và giữ cùng một tiến trình wtype suốt mỗi ca. Hai lượt GTK3/4 native và module với Sen đạt 8/8 khi chọn đúng ngôn ngữ và đặt con trỏ cuối ô. Một ca thăm dò thiếu End sai chữ và chưa tái hiện ổn định. Module có thể giữ ngôn ngữ riêng từng ô. Không đổi GTK toàn hệ thống.

**Portal.** GTK3 và Qt6 trong hai lớp bwrap mở, lưu, hủy mở và hủy lưu 8/8. Hủy rồi cấp và dừng ScreenCast cho màn hình, cửa sổ và workspace. GStreamer nhận 3, 3 và 5 khung. Các node mất sau đóng, backend báo bỏ qua types và multiple. GlobalShortcuts v1 nhận Activated và Deactivated với F10 gán tường minh. Đăng ký lại cùng ID có phản hồi nhưng trả danh sách rỗng ở hai lượt. InputCapture v1 kích hoạt trên rào con trỏ, nhận FD, Release và Disable trả thành công. Không thấy tín hiệu Deactivated hoặc Disabled trong 1,2 và 0,6 giây quan sát. Chưa thử dữ liệu EIS, FUSE hay Flatpak. Đây là kết quả backend trên cấu hình thử.

**Runtime và khóa.** Ba phiên với COD-29 lưu sẵn → mới → lưu sẵn trên cùng bộ Hyprland và thư viện. Nạp được Hymission, mở rồi đóng overview, kéo cửa sổ từ workspace 1 sang 2 qua IPC dải thẻ mô phỏng, 9 lần kiểm configerrors sạch. Hai lượt Hyprland và hypridle thật với login1 giả và client khóa thử đều chỉ nhả bộ chặn sau tín hiệu khóa, còn khóa sau resume mô phỏng. Không chạm tới PAM hoặc ngủ máy.

## Kết quả đo trên Sway cô lập

Ở giai đoạn đầu, ba lượt xen kẽ cho khoảng cách khung P99 Home 6,32 → 6,28 ms, Launcher 6,36 → 6,35 ms. Sáu lần đổi đích giữ trạng thái vị trí và vận tốc. **Vẫn có hai lần mở Home chậm bất thường** trong lượt thứ hai, khiến P99 từ lệnh đến khung đầu tăng từ 23,65 lên 40,42 ms. Launcher tăng từ 37,14 lên 39,83 ms. PSS cuối cao hơn lần lượt 3,9 và 1,0 MiB. Chưa chứng minh cải thiện độ trễ đầu vào hoặc bộ nhớ trên thiết bị thật. Phép đo tách IPC cho thấy hai mẫu chậm nhất mất 26,43 và 28,33 ms trước khi vào QML. [Chi tiết và phép đo lại](2026-12-15-motion-research.md).

Ở giai đoạn hai trước khi sửa riêng bộ chọn hình nền, ba cặp đo cho mỗi bề mặt cho thấy P99 từ lệnh tới khung đầu của Home là 31,38 → 24,28 ms và của Launcher là 35,34 → 35,21 ms. P99 khoảng cách khung của Home giữ ở 6,36 ms. **Launcher tăng từ 6,38 lên 12,19 ms.** Mọi khoảng trên 9 ms đều nằm giữa hai khung đầu khi mở, tăng từ 20/45 lên 24/45 lần. P99 các khoảng còn lại xấp xỉ 6,34 ms ở cả hai bản. PSS cuối tăng lần lượt 5,09 và 0,53 MiB. Kết quả biến thiên giữa các đợt, chưa đủ để kết luận về hiệu năng trên màn hình thật.

Giai đoạn bốn bổ sung 45 ảnh Island ở ba mức thu phóng và ba cặp đo xen kẽ. P99 lệnh → khung đầu của Home là 32,39 → 27,62 ms và Launcher là 51,49 → 46,56 ms. P99 khoảng cách khung gộp tương ứng 6,40 → 6,36 ms và 6,38 → 6,34 ms. **Khoảng lớn nhất lúc mở Launcher tăng từ 18,19 lên 24,57 ms.** Kết quả hai đợt khác chiều. Chưa thể khẳng định cải thiện trên phần cứng. Phép đo này trước thay đổi riêng cho phục hồi theme và chọn cổng âm thanh.

**Bổ sung với Hyprland lồng.** Trong 12 lượt, cả 336 cửa sổ đo có phản hồi trình bày. P95 khoảng khung khi mở Home là 6,11 → 6,11 ms và Launcher 24,09 → 24,03 ms. P95 lệnh mở Launcher tới khung đầu tăng từ 55,36 lên 60,57 ms, biến thiên khác chiều giữa ba cặp. Tám lượt bổ sung có đầu đo trên bản giao cho thấy thời gian chạy hàm QML có trung vị 1 ms ở cả hai bản. Xem [phân tách IPC, commit, trình bày và bộ nhớ](2026-12-15-motion-research.md). Không coi kết quả này là bằng chứng tăng tốc trên panel 144 Hz.

## Đợt bảy · Khôi phục Wi-Fi, nguồn điện và portal

- [x] **036.1 · Quyền thay đổi Wi-Fi.** Khi bật hotspot cần mở Wi-Fi, có thể chọn tắt lại nếu lần khởi tạo này thất bại. Ô chọn ban đầu trống và được đặt lại sau mỗi lần xác nhận. Nếu không chọn, có thể tắt thủ công sau khi mọi adapter rảnh.
- [x] **036.1 · Tranh chấp và phản hồi trễ.** Hai lỗi ban đầu để Wi-Fi bật sau khi hết hạn chờ thiết bị hoặc khi lệnh kích hoạt bị từ chối. Bản thử đầu có thể tắt nhầm sau thay đổi thoáng qua. Ba phép thử thêm phát hiện lệnh tắt sau khi dịch vụ nhả rồi nhận lại tên, báo NoReply hoặc trả lời quá 8 giây. Sau sửa, 21/21 ca CLI với NetworkManager giả đạt. Năm ca xen giữa lặp 10 lần mỗi ca đều giữ radio. Không thử trên Wi-Fi thật.
- [x] **037.2, 054 · Pin và chế độ nguồn.** Khi đổi chủ dịch vụ không phát lại thuộc tính, hai giao diện giữ mức 60% đang sạc dù pin còn 57% và giữ Balanced dù đã về Power Saver sau hơn 5,15 giây. Trước sửa, Settings còn hiển thị 125% với dữ liệu ngoài miền. Bản thử trung gian lặp cảnh báo ở 17% sau lần báo 18%. Giờ đồng bộ trạng thái trước khi xử lý cảnh báo, giới hạn mức hiển thị trong 0–100%, không ghép hai chủ UPower và bỏ thông tin đã cũ khi worker dừng.
- [x] **054.1 · Adaptive.** Trong 8 tổ hợp, trạng thái hiệu quả trên Balanced khi dùng pin và Power Saver, chất lượng đầy đủ trên Balanced khi cắm điện và Performance. Next, Previous và Pause tới trình phát giả đúng 24 lần. Reduce motion chỉ đổi theo yêu cầu. Giữ tùy chọn Adaptive của người dùng.
- [x] **056.2 · Cấp tệp.** Thêm 8/8 thao tác mở, lưu và hủy trên GTK 3 và Qt 6 qua Documents/FUSE, mỗi ứng dụng có HOME riêng và không được gắn trước tệp đích. Đã xác nhận quyền theo ID, nội dung sau ghi và việc hủy không tạo tệp. Dùng metadata Flatpak giả trong bwrap. Kết quả kiểm thử ScreenCast, GlobalShortcuts và InputCapture cùng các giới hạn backend ở trên vẫn áp dụng.
- [x] **064, 090.2 · Phục hồi binary.** Trong bwrap, kiểm đường dẫn tiến trình khi binary gói tương thích, khi phải dùng bản riêng và sau khi phục hồi symlink cùng hash từ bản lưu. Hai nhánh thiếu hoặc sai bản đều thoát 1. IPC hoạt động trở lại trên Qt 6.12.1. Đợt tám bổ sung phép thử Qt 6.12.0 từ kho lưu trữ Arch.

**Điều kiện tắt Wi-Fi.** Chỉ ghi khi đã có xác nhận bật thành công, được cấp quyền, chưa quá 20 giây, bộ adapter vẫn khớp, không có kết nối cạnh tranh hay dấu hiệu mất quyền điều khiển. Chỉ báo đã tắt khi lệnh thành công và đọc lại đúng trạng thái tắt. NetworkManager không có phép kiểm và ghi nguyên tử cho công tắc toàn hệ thống, nên vẫn còn khoảng đua rất ngắn. Khi chưa chắc lệnh kích hoạt đã bị từ chối, giữ Wi-Fi và báo người dùng.

**Đo chuyển nguồn.** Quickshell và powerprofilesctl chạy thật trong Sway và D-Bus riêng, UPower và dịch vụ profile mô phỏng. 34 ca chính, 7 ca đổi chủ, 14 ca biên và 3 ca mất pin đều đạt. Ba chu kỳ cắm/rút cập nhật trong 5,18–46,42 ms. Sáu lần đổi chế độ qua cả hai giao diện mất 5,11–92,63 ms. Hai lần chọn lại Balanced trùng giá trị trong bộ đệm cũ mất 81,83 và 189,99 ms. So mẫu QML cách nhau 20 ms, yêu cầu giữ đúng ít nhất 150 ms. Ảnh Dashboard rộng 860 px và Settings rộng 880 px xác nhận các nhãn, mức pin và lựa chọn đồng bộ. Chưa đo công suất hay độ trễ trên pin thật.

**Chi phí theo dõi nguồn.** Dùng Gio trong tiến trình telemetry có sẵn để nhận thay đổi và đọc lại thuộc tính khi đổi chủ. Không thêm tiến trình nền, gói hệ thống hay vòng thăm dò pin. Trong 33 giây ở lab có tải kiểm thử khác, hai phiên đều gửi 7 bản tóm tắt, bản mới thêm một thông báo nguồn đầu kỳ. PSS trung vị riêng của worker tăng 7.330 → 19.287 KiB, tương đương 11,68 MiB. CPU tính cả khởi động là 26,05 → 86,57 ms. Chênh lệch lúc nghỉ 10 ms trong 31 giây chỉ bằng độ phân giải phép đo. Chạy Python với -OO không giảm PSS trong phép thử tách riêng nên giữ nguyên lệnh khởi động. Chưa có bằng chứng tiết kiệm điện.

**093 · Tải lặp và phục hồi giao diện.** Trên Hyprland lồng 1916×1051 ở 60 Hz, đợi shell đạt 18 giây tuổi, làm nóng bằng bảy cặp Home và Launcher, chạy 14 vòng qua tám bề mặt cùng bốn ngăn thiết bị. Đạt 130/130 lượt mở và đóng. Sau 240 giây nghỉ, Island trở lại 956×46, tiến trình giữ nguyên và IPC trả lời. Lấy 1.852 mẫu, khoảng cách trung vị 200 ms, lớn nhất 201 ms. Trong 1.200 mẫu nghỉ, trung vị PSS 87,88 MiB, USS 72,30 MiB và SwapPSS 54,16 MiB của Quickshell, CPU 0,09 giây. Trung vị tổng PSS và SwapPSS theo bốn phút lần lượt là 156,43, 158,29, 138,86 và 136,76 MiB.

Phép đo này dùng bản trước khi thêm chặn tắt Wi-Fi nếu mất phản hồi kích hoạt. Không có thao tác bật hotspot. Có một worker telemetry bền, thiếu PipeWire trong lab và có tải hoán đổi từ phép thử song song. Không suy ra mức tăng tốc, tốc độ khung hình hay thu hồi hết bộ đệm. Bản cuối qua riêng 28 lượt mở và đóng, có kiểm tra tab, ngăn và trạng thái thu gọn. Môi trường thử thiếu biểu tượng preferences-system-network của theme.

## Đợt tám · Dịch vụ phản hồi chậm và phục hồi Qt

- [x] **054.2 · Ngăn khởi động lại khi đọc pin chậm.** Yêu cầu GetAll đồng bộ chặn cả CPU, RAM và dịch vụ nguồn khác. Khởi tạo ba proxy độc lập trong worker cũ và xử lý sự kiện cả khi lấy mẫu CPU. Không thêm tiến trình hay thay thời hạn giám sát 12 giây.
- [x] **057, 090.2 · Phục hồi cặp tương thích.** Kiểm chữ ký và metadata sáu gói Qt 6.12.0 từ Arch. Bốn phiên Hyprland lồng lần lượt dùng Qt 6.12.1, 6.12.0, 6.12.1, 6.12.0 với Quickshell 0.3.2. Bản đóng gói và bản riêng đều được chọn đúng. Cả sáu lần mở shell, gồm hai lần phục hồi bản riêng, đều nạp 27 thư viện Qt đúng phiên bản, mở đóng được Launcher và Dashboard, trả lời IPC và không có lỗi cấu hình. Khi không còn bản tương thích, cả tám lệnh kiểm tra và khởi chạy đều trả mã 1 kèm hướng dẫn. Không cài hay hạ gói trên máy chính.
- [x] **100.2 · Thứ tự khóa và nhả chặn trong lab.** Ba lần Hypridle nhận tín hiệu đã khóa của Hyprlock trước khi nhả chặn, sau 363,70–398,72 ms tính từ tín hiệu chuẩn bị ngủ, gồm 200 ms trì hoãn chủ động. Sau tín hiệu thức vẫn khóa. Dùng login1 giả với hạn 5 giây, chặn PAM và mô phỏng DPMS. Chưa thử ngủ, mở khóa hay xác thực trên máy thật.

**Đo D-Bus riêng.** Trước sửa lỗi ở 4/6 tình huống, sau sửa đạt 6/6. Khi lần lượt giữ phản hồi từng dịch vụ trong 13 giây, thời gian nhận CPU và RAM lần đầu giảm từ 13,37–13,49 giây xuống 383–448 ms. Tín hiệu từ dịch vụ còn lại mất 1,12–2,06 ms. Trong lúc lấy mẫu CPU, độ trễ giảm từ 160,21 xuống 0,83 ms. Với singleton Quickshell thật, mỗi bản chạy một lượt 16,2 giây. Trước sửa worker thoát ở 12,05 giây và khởi động lại một lần. Sau sửa có mẫu đầu sau 318,8 ms, không khởi động lại và nhận mức pin sau khi nhả phản hồi 2,7 ms. Đây là thời gian quan sát tại bộ thử với dữ liệu giả.

**Chi phí bổ sung.** Ba cặp đo 33 giây, mỗi lượt có bảy bản tóm tắt. PSS trung vị của worker theo từng cặp đợt bảy → tám là 17.903 → 17.934, 17.146 → 17.334 và 17.469 → 17.485 KiB. CPU gồm khởi động là 81,49–86,21 → 84,06–89,80 ms. Ba thông báo nguồn đầu kỳ thay cho một khi dịch vụ sẵn sàng riêng rẽ. Chi phí bộ nhớ của Gio ở đợt bảy vẫn còn. Không suy diễn mức tiết kiệm pin từ các mẫu này.

## Đợt chín · Khóa khi tín hiệu đến trễ và phục hồi plugin

- [x] **053, 100.2 · Khóa trước khi ngủ.** Khi giữ tín hiệu Lock qua hạn giả lập 5 giây, bản cũ yêu cầu bật màn hình lúc 5.048 ms dù chưa khóa. Đến 6.179 ms mới quan sát thấy khóa. Giờ Hypridle gọi trực tiếp helper đang dùng trước khi ngủ và vẫn đợi xác nhận của compositor. Giữ lệnh khóa qua loginctl khi hết 300 giây không tương tác. Không đổi thời hạn hệ thống hay cách mở khóa.
- [x] **012 · Chẩn đoán.** Lệnh status chỉ ra đường dẫn nếu thiếu plugin và cảnh báo bản COD-29 0.1.5 cản thiết lập Mission Control. Trong lab, bản thử ban đầu chỉ nhầm bundle 0.8 theo gói cài trên máy dù compositor nạp 0.6. Dùng phiên bản build của compositor để chỉ bundle và so với thư viện trong bộ nhớ ở cả hai môi trường.
- [x] **090.1 · Đổi và khôi phục.** Kiểm chữ ký bốn gói Arch. Dựng COD-29 bằng hai bộ header khớp Hyprland 0.57.1 và 0.57.2 với Hyprgraphics 0.6.0. Chạy script session và status cùng Lua thật. Khi chỉ có binary sai commit, script bỏ qua và báo thiếu. Khi có thêm binary chung phù hợp, nạp đúng bản và kéo được cửa sổ. Khôi phục bộ 0.57.1 rồi quay lại 0.57.2 với Hyprgraphics 0.8.0 và cả hai plugin. Không có bản Hymission cho 0.6 trong bộ lưu, đã kiểm chẩn đoán trên bộ đó.

**Nghiệm thu.** Hai lượt qua đủ năm trường hợp tín hiệu bình thường, đến muộn, mất, trùng và đã khóa từ trước. Mỗi phiên chỉ khởi chạy một Hyprlock. Lượt cuối nhận xác nhận trong 154–197 ms ở bốn phiên ban đầu chưa khóa. Ca trễ vẫn khóa tại 5.005 ms, khi bật màn hình và sau tín hiệu đến ở 6.039 ms. Đầu đo ban đầu đọc log client trước khi sự kiện tới, đã sửa để chờ cả hai kết nối trong cùng hạn và chạy lại. Không kiểm PAM, DPMS vật lý, lỗi Hyprlock kéo dài quá hạn hoặc logind thật.

Bảy phiên plugin lồng, 20 lần configerrors trống, sáu lần kéo Alacritty sang workspace 2 và ba lần mở đóng overview trên bộ 0.8. Có 4.169–4.170 mẫu ảnh thay đổi trong 20.220 mẫu khi mở, không còn khác biệt khi đóng. Dùng chuột ảo, IPC dải workspace mô phỏng và cấu hình tối thiểu. Không thay plugin đang chạy hoặc cài gói vào máy.

## Kết quả kiểm thử

### Đợt chín

Cả hai lượt Full phát hiện 764 ca. Mỗi lượt đạt 762, bỏ qua hai ca cần user manager. Hai tên trùng khớp với hai ca đạt khi chạy riêng trong từng lượt. Smoke đạt 57, bỏ qua một ca ghi hình trùng. Hiệu năng đạt 51, unit 68, Wayland 16. Lượt cuối kiểm bản đã sửa chỉ dẫn ABI. Không cộng ca trùng hoặc coi bỏ qua là thành công.

### Đợt tám với bản Quickshell phục hồi

| Phạm vi | Đạt | Lỗi | Bỏ qua | Giây trong unittest |
|---|---:|---:|---:|---:|
| Full | 761 | 0 | 2 | 204,514 |
| systemd riêng | 2 | 0 | 0 | 0,117 |
| Smoke | 56 | 0 | 1 | 14,888 |
| Hiệu năng | 51 | 0 | 0 | 40,511 |
| Unit | 68 | 0 | 0 | 1,898 |
| Wayland | 16 | 0 | 0 | 14,330 |

Đối chiếu đúng hai tên trong 763 ca với hai ca systemd chạy riêng. Ca ghi hình bỏ qua ở Smoke trùng với một trong hai ca đó. Không cộng các bộ trùng nhau hoặc tính ca bỏ qua là đạt. Đã chạy lại 58 tình huống nguồn, xem ảnh Dashboard và Settings ở bốn trạng thái, kiểm 28 lượt mở và đóng trong Hyprland lồng.

### Đợt bảy với bản Quickshell phục hồi

| Phạm vi | Đạt | Lỗi | Bỏ qua | Giây trong unittest |
|---|---:|---:|---:|---:|
| Full | 759 | 0 | 2 | 201,805 |
| systemd riêng | 2 | 0 | 0 | 0,115 |
| Smoke | 54 | 0 | 1 | 15,226 |
| Hiệu năng | 51 | 0 | 0 | 40,820 |
| Unit | 66 | 0 | 0 | 2,012 |
| Wayland | 16 | 0 | 0 | 14,683 |

Lượt đầu có 758 đạt và 2 bỏ qua trong 760 ca. Sau khi thêm kiểm thử mất phản hồi và đổi chủ NetworkManager, bộ đầy đủ có 761 ca. Đối chiếu đúng hai tên bị bỏ qua với hai ca chạy riêng thành công trên user manager. Smoke bỏ qua ca ghi hình trùng với một trong hai ca này. Không tính bỏ qua là đạt, không cộng các nhóm trùng nhau.

### Đợt sáu với bản Quickshell phục hồi

| Phạm vi | Đạt | Lỗi | Bỏ qua | Giây trong unittest |
|---|---:|---:|---:|---:|
| Full trước các ca bổ sung, lượt 1 | 739 | 0 | 2 | 208,468 |
| Full trước các ca bổ sung, lượt 2 | 739 | 0 | 2 | 203,701 |
| Full cuối | 741 | 0 | 2 | 201,147 |
| systemd riêng | 2 | 0 | 0 | 0,124 |
| Smoke cuối | 52 | 0 | 1 | 15,111 |
| Hiệu năng cuối | 51 | 0 | 0 | 40,748 |
| Unit cuối | 64 | 0 | 0 | 1,928 |
| Wayland cuối | 16 | 0 | 0 | 14,309 |

Đã đối chiếu đủ tên 743 ca của Full cuối. Hai ca cần user manager kiểm argv chứa dấu $ và finalizer của recorder, đều chạy riêng thành công. Smoke bỏ qua chính ca recorder. Không tính skip là đạt hoặc cộng trùng các profile. 317 SHA-256 mã và bài thử khớp sau từng nhóm. Kiểm 12 tệp nguồn native và 7 artifact. Hai ca bổ sung kiểm watcher mất tiến trình và chiều cao terminal. Sửa phép trích khối onVisibleChanged trong test Launcher vì trước đó nó lấy cả trường nhập phía sau.

### Các đợt trước


| Phạm vi | Đạt | Lỗi | Bỏ qua | Bằng chứng |
|---|---:|---:|---:|---|
| Smoke | 52 | 0 | 1 | 15,915 giây trong unittest. Thiếu user manager cho ca ghi hình. |
| Hiệu năng QML | 51 | 0 | 0 | 41,359 giây trong unittest. Thời lượng test không đo FPS. |
| Unit | 64 | 0 | 0 | 1,937 giây trong unittest. Bộ độc lập. |
| Wayland | 16 | 0 | 0 | 14,779 giây trong unittest. Sway riêng. |
| Full giai đoạn bốn, lượt 1 | 739 | 0 | 2 | 209,901 giây trong unittest. Ba bước trả 0. |
| Full giai đoạn bốn, lượt 2 | 739 | 0 | 2 | 210,952 giây trong unittest. Ba bước trả 0. |
| Full sau ghép C++ | 739 | 0 | 2 | 203,959 giây trong unittest. Bộ chạy của giai đoạn bốn. |
| Full sau sửa portal | 739 | 0 | 2 | 208,285 giây trong unittest. Mã bàn giao đã có thay đổi C++ và môi trường D-Bus. |
| systemd riêng | 2 | 0 | 0 | 0,153 giây trong unittest. Hai unit tạm kiểm argv của app và script kết thúc ghi hình. |
| Matugen | 24 | 0 | 0 | 12 màu × 2 chế độ × 10 đầu ra. Thiếu executable hoặc template sai đều thất bại như mong đợi |
| C++ COD-29 | 35 | 0 | 0 | 15 ca logic và 20 ca tích hợp, build riêng |

Các profile có phần giao nhau. Mỗi lượt full ở các đợt bốn và năm trong bảng phát hiện 741 ca, 739 đạt và hai bỏ qua do bus riêng thiếu user manager. Cả hai ca chạy riêng thành công với systemd thật. Smoke cũng bỏ qua ca ghi hình đó. Không cộng số ca chạy riêng vào từng lượt. Kiểm 317 SHA-256 mã và test sau mỗi profile. Sau hai lượt đầu trong bảng, cập nhật kiểu dữ liệu ID trong plugin_entry.cpp của bản native riêng để tránh biến giá trị thiếu thành số nguyên không dấu. Kiểm riêng 12 hash nguồn native, hai bản dựng Release, cả hai bộ C++ và các bài về startup, plugin và workspace sau khi ghép. Baseline có 614 đạt, một bỏ qua. Giai đoạn đầu có 715 ca. Giai đoạn hai có 730 đạt, một bỏ qua mỗi lượt. Giai đoạn ba có 731 đạt, một bỏ qua. Trước khi bổ sung phục hồi theme và kiểm tra audio, hai lượt giai đoạn bốn có 734 đạt, hai bỏ qua mỗi lượt.

Hai lượt kiểm tra bổ sung dùng tên đầy đủ của ca thử để đối chiếu với hai ca systemd riêng. Trong lượt sau ghép C++, thông báo D-Bus xen giữa tên và kết quả làm bộ đếm ban đầu thiếu hai dòng ok. Đối chiếu theo từng ca xác nhận đủ 741 kết quả. Sau khi sửa portal, đã chạy lại cả Smoke, Unit, Wayland và Hiệu năng. Các mốc thời gian của bốn profile đó trong bảng thuộc giai đoạn bốn.

Một lượt trung gian 741 ca lỗi ở test_theme_sync vì fixture để lại marker của lần tiêm lỗi reload trước. Thử lại giờ xác nhận marker tồn tại và hoàn tất phục hồi bằng compositor giả đã hết lỗi trước khi chuyển tình huống. Giữ nguyên các kiểm tra exception, byte gốc và kết quả reload. Kiểm riêng 47 ca liên quan rồi chạy lại cả bộ. Các vòng trước từng tìm ra lỗi focus, nhãn Wi-Fi và tên thứ ở locale C. Hyprland xác nhận config ok ở chế độ kiểm cấu hình. Chưa chạy workflow từ xa.

Chạy lại bằng **tests/run_headless.sh full** từ gốc kho với Sway, công cụ Wayland và bộ phụ thuộc kiểm thử trong [DEVELOPMENT](../DEVELOPMENT.md). Có thể đặt RICE_TEST_QUICKSHELL tới executable tương thích. Script tạo HOME, XDG, session bus và compositor tạm, không nối system bus. Hai phép thử locale và cuộn dùng PySide6 nếu có. Các phép thử thiếu runtime được ghi là bỏ qua. Profile performance trả lỗi nếu thiếu workload, kể cả khi discovery hoặc dependency hỏng.

## Mười hai bước của chuyên đề 094 và kiểm tra bổ sung 100.2

| Bước | Đã kiểm chứng | Giới hạn còn lại |
|---|---|---|
| 1. Settings | test_settings_preferences và test_adaptive_presentation kiểm chín lựa chọn, tiến trình mới, export/import, Retry và Discard | Chưa đăng nhập lại desktop |
| 2. Bản dự phòng | Lỗi ghi, 65.537 byte, số JSON dài, thay đổi revision và phục hồi đúng byte | Không cắt nguồn đĩa |
| 3. Theme | test_adaptive_transaction và test_theme_safety kiểm xung đột. SIGTERM, SIGKILL và worker treo trong bản sao | Không thay theme người dùng |
| 4. Display | 7 ca test_display_recovery, QML/Sway và hai phiên Hyprland lồng. Sai token giữ nhật ký, Keep qua reload, khôi phục sau mất tiến trình | Chưa thử scanout vật lý hoặc trễ phần cứng. Khoảng đua trước render dùng fixture |
| 5. Session | 102 ca test_session_restore, ba lượt đặt cửa sổ thật trong hai đầu ra ảo, kể cả workspace đã có trên màn hình khác | Chưa logout, reboot hay đối chiếu EDID thật |
| 6. Portal | FileChooser 8/8 và thêm 8/8 qua Documents/FUSE, ScreenCast đủ ba loại nguồn, kích hoạt phím và con trỏ ảo | Chưa xác nhận Secret cho phiên chính. Còn giới hạn backend nêu trên |
| 7. Mạng | Kiểm quét lại Wi-Fi, mở editor, lỗi đến muộn, khóa lệnh và khôi phục radio theo lựa chọn khi bật hotspot. Trạng thái VPN giới hạn ở NetworkManager | Không thay mạng thật. Không thể thu hồi lệnh NetworkManager đã nhận bằng cách dừng worker. Vẫn có thể có thay đổi bên ngoài sau lần kiểm cuối |
| 8. Quay và chụp | 13 ca screenshot, mô phỏng lỗi grim, Satty, copy và hủy. Quay có giới hạn chờ, giữ MKV dở và kiểm InvocationID | Sway riêng kiểm PNG 1920×1080 qua grim và Satty, Enter sao chép và Escape hủy. Kiểm hyprpicker và slurp trên Hyprland lồng, chưa thử ở nhiều đầu ra vật lý |
| 9. Bàn phím | QTest gửi preedit và commit tiếng Việt, thử focus tràn 600×480, slider QAccessible. Sway với wtype kiểm clipboard | Đã thử Fcitx5 5.1.25, Ngó Sen 1.14.7 và AT-SPI trên bus riêng. Chưa kiểm các bộ gõ khác, touchpad vật lý, trình đọc màn hình hoặc trả focus cho mọi ứng dụng |
| 10. Motion và nguồn | 45 ảnh Island, hai bộ 15 ảnh toàn shell và ảnh lịch tiếng Việt, sáu lần đảo chiều, thử giảm chuyển động giữa chừng, chuyển nguồn qua UPower mô phỏng, MPRIS và nhịp trình bày ảo | Đã đo bộ đếm i915, thiếu nhịp lỡ vật lý, xả pin và chuyển AC thật |
| 11. Thiết bị | Bluetooth giữ mã bắt đầu bằng 0, hủy và thử lại sau khi mất adapter. PipeWire riêng kiểm default và mất route | Chưa ghép thiết bị, đổi mạng hoặc mixer thật |
| 12. Hotplug | Sway 2→1→0→1→2 kiểm registry, Settings, clipboard và owner cũ. Qt giữ placeholder rỗng | Chưa thử tháo cáp hoặc chuyển focus giữa màn hình vật lý |
| 13. Idle | Lệnh Awake và hypridle thật, marker ngắn theo thứ tự, Hyprlock trên Sway giữ khóa qua resume mô phỏng. Hypridle và Hyprlock thật với login1 giả giữ khóa sau thức ở hai lượt, mỗi lượt năm trường hợp, kể cả khi không có Lock. Độ sáng giả 50→50→50 và 350→100→350 | Chưa xác minh logind, xác thực, độ sáng hoặc suspend/resume vật lý |

## Phát hiện thêm và phản biện

- [x] **056.2, 065 · Portal trong bộ kiểm thử.** D-Bus đã chạy trước khi bộ thử xuất địa chỉ màn hình Sway, nên GTK báo `cannot open display` dù unittest qua. Bây giờ bus nhận đúng môi trường Sway ngay từ đầu. Bản cũ không trả lời được yêu cầu FileChooser. Ở ba lượt đối chứng sau sửa, cả FileChooser v4 và Settings v2 đều phản hồi trên bus riêng với một màn hình ảo. Không dùng system bus, không kiểm cấp quyền chia sẻ màn hình ở bước này.

- Tranh khóa khi hỏi trạng thái clipboard từng khiến watcher thoát lúc khởi động. Ca giữ hai khóa thất bại trước sửa và đạt sau sửa. Tám lượt khởi động với dữ liệu giả đều đạt. Watcher cũ còn chạy sẽ báo chưa hỗ trợ pause đến khi dùng watcher mới ở lần đăng nhập kế tiếp.
- Chặn xóa lịch sử calculator bị ghi ngược bởi lệnh copy trả muộn và chặn sao chép kết quả fallback chưa bảo đảm chính xác. Sửa metadata PipeWire thiếu trường, lỗi audio tới nhầm phiên và batch Bluetooth bỏ sót thay đổi.
- Sửa khe hở giữa di chuyển và ghi nhật ký rollback của installer, bảo toàn sửa đổi xen giữa kiểm tra và công bố theme, giữ generation đã đóng khi đồng hồ dân sự lùi. Bổ sung ca worker treo và callback lỗi thời.
- Chỉnh nhãn ghi hình bị cắt ở scale 2, giữ mô tả trợ năng đầy đủ. Ảnh ở scale 2 phát hiện locale C hiển thị 1–7 ở hàng tên thứ. Đã khôi phục các chữ cái ở C, kiểm T2 đến CN ở vi_VN, 29/2 và dấu thập phân. Chưa có bản dịch tiếng Việt đầy đủ.
- Tinh giản theo Ponytail ở các tra cứu màn hình, điều hướng drawer, cache, giải mã Variant và helper test. Watcher dùng setpriv có sẵn trong util-linux để dừng tiến trình con khi mất chủ. Không cài thêm gói desktop. Sway chỉ dùng trong môi trường kiểm thử.

## 7 mục chưa nghiệm thu trọn vẹn

| Mã | Điều kiện còn thiếu hoặc quyết định đã giữ |
|---|---|
| 054.2, 058, 093 | Không có phép đo chuyển AC, xả pin, điện năng i915 hoặc nhịp lỡ trên panel thật. Khoảng đầu Launcher có lúc chậm. |
| 056.1 | Phiên chính không công bố Secret. Chưa có lựa chọn nhà cung cấp của chủ máy. Không ghi đè cấu hình lưu khóa. |
| 064 | Thiếu bản vá Hymission và preset Quickshell gốc để tái dựng hai binary riêng. Bản Quickshell hệ thống cần Qt 6.12.0, máy đang dùng 6.12.1. |
| 094, 100.2 | Các bước còn cần phần cứng, phiên đăng nhập, xác thực và resume thật trong ma trận trên. |

Các dòng đạt bằng mô phỏng chỉ xác nhận đúng tiêu chí được nêu trong [bảng đối chiếu](2026-12-15-coverage.md). Chưa cài lại, đổi nhà cung cấp dịch vụ, thử mật khẩu, thay mạng, tắt máy hoặc cắt nguồn.

## Phục hồi và vận hành

Chín đợt thay đổi tổng cộng 173 đường dẫn, trong đó có 17 đường dẫn mới. Giai đoạn đầu thay đổi 164, giai đoạn hai có 4 đường dẫn bổ sung. Giai đoạn ba chỉ cập nhật các đường dẫn đã sửa. Giai đoạn bốn bổ sung quy tắc Ngó Sen cho Alacritty. Đợt năm sửa bộ chạy thử và báo cáo. Đợt sáu cập nhật 13 đường dẫn. Đợt bảy cập nhật 18 đường dẫn, gồm bốn tệp đã theo dõi chưa sửa trong sáu đợt trước. Đợt tám cập nhật bốn đường dẫn đã có, đợt chín cập nhật năm. Checkpoint cục bộ giữ nguyên một tệp đã sửa và chín tệp chưa theo dõi. Script triển khai xác minh HEAD, hash, quyền và symlink, hoán đổi nguyên tử từng thư mục Quickshell và Hyprland để phiên đang chạy không đọc lẫn hai phiên bản. Thử trên bản sao với tiến trình thật đã giữ được IPC qua apply và rollback, từ chối ghi đè khi có sửa đổi và phục hồi được sau SIGKILL tại ba vị trí. Khi có sửa đổi đồng thời, công cụ giữ nhật ký và dừng. Đã kiểm thứ tự hoàn tác 9→8→7→6→5→4→3→2→1 trên bản sao và đối chiếu lại nội dung, quyền, liên kết và các thay đổi gốc. Hướng dẫn và bằng chứng kỹ thuật chi tiết lưu riêng với checkpoint.

Không cài lại hệ thống, thay plugin đang nạp, restart shell hay ép reload. Phiên hiện tại có thể tiếp tục dùng mã đã nạp và watcher cũ cho tới lần khởi động mới. Unit và plugin mới chưa được cài. Ở phiên quan sát, hypridle đang chạy ngoài unit. Đã thử riêng bản sao Quickshell đúng hash qua kiểm tra Qt và IPC, dựng lại hai shader trùng hash và biên dịch COD-29 với commit Hyprland phù hợp. [RESTORE](../RESTORE.md) ghi quy trình và [manifest native](../native-artifacts.sha256) ghi bảy hash. Quickshell riêng tương thích Qt 6.12.1, bản hệ thống nhắm 6.12.0 vẫn không tương thích. Thiếu patch và cờ build gốc để tái tạo hai bản riêng. Trong lab có hai lần gọi nhầm thư viện .so như executable gây SIGSEGV, không tính là kiểm thử ABI, không nạp trong hai lần gọi nhầm. Các phiên nạp thật được kiểm riêng ở đợt sáu và chín.
