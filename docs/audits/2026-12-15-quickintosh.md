# Rice Shell · Bản chuyển thể Quickintosh, 15/12/2026

## Dynamic Island

- Rê chuột lên Island để xem hoạt động. Dùng con lăn hoặc Tab và Shift+Tab để chuyển giữa các hoạt động. Khi ghim, thẻ vẫn nằm giữa màn hình, không kèm lịch hoặc thanh lối tắt. Nhấp trái khi rảnh để mở Control Center.
- Khi phát nhạc, Island thu gọn hiện bìa, giờ và sóng. Bìa thật chỉ quay trong lúc phát ở chế độ thu gọn. Trình duyệt được nhận diện dùng biểu tượng ứng dụng nếu có. Khi tạm dừng, hai vạch thay cho sóng. Reduce Motion hoặc chế độ tiết kiệm tắt xoay.
- Màu sóng, nút phát và thanh tua lấy từ bìa nhạc. Bìa thiếu màu hoặc chế độ tiết kiệm dùng màu Rice. Rê lên nút để xem thao tác, rê trên thanh tua để xem mốc thời gian. Kéo rồi thả để tua. Khi đổi bài hoặc đổi trình phát trong lúc kéo, Island hủy thao tác và đưa núm tua về vị trí đang phát.
- Nhấp phải hoặc thả tệp cục bộ lên Island để mở khay ngang. Dùng bánh xe hoặc ←/→ để chọn tệp, Space hoặc Enter để xem, biểu tượng ghim để giữ tệp qua phiên mới. Delete chỉ bỏ tham chiếu. Escape đóng bản xem trước trước khi đóng khay. Nút thư mục mở trình quản lý ở Home.
- Tắt **Settings → Desktop shell → Dynamic Island → Island shelf** để dùng kiểu cũ. Khi đó chuột phải mở thẳng trình quản lý. Tùy chọn tự ẩn lúc rảnh hoạt động độc lập.

## Dùng các tính năng chính

| Nơi mở | Thao tác và giới hạn |
| --- | --- |
| **Home → File Tray** hoặc nút thư mục ở khay ngang | Thả URI tệp cục bộ, dùng nút thêm hoặc mở menu hành động của kết quả tìm kiếm rồi chọn **Add to tray**. Chọn một hàng để mở, hiện trong thư mục, sao chép URI hoặc ghim. Enter hoặc nhấp đúp để xem trước. Kéo hàng sang ứng dụng hỗ trợ tệp để gửi URI với hành động Copy. Escape tùy compositor trong lúc đang kéo. |
| **File Tray** | Tối đa 128 tham chiếu, 32 mục ghim. Bỏ tham chiếu hoặc xóa các mục chưa ghim giữ nguyên tệp nguồn. Tệp mất, bị thay hoặc thuộc đường dẫn loại trừ sẽ báo không khả dụng. Refresh kiểm tra lại. Mục chưa ghim qua được nạp lại QML và mất khi kết thúc tiến trình. |
| **Launcher → Ctrl+Space**, File Tray hoặc Capture results → Preview | ←/→ đổi tệp, Page Up/Down đổi trang PDF, Enter mở trong ứng dụng khi được phép, Space hoặc Escape đóng. Chọn Play để phát audio/video, kéo thanh tiến độ để tua nội dung xem trước. Tệp quá lớn hoặc thiếu bộ đọc vẫn có thể mở bằng ứng dụng ngoài nếu tệp hợp lệ. |
| **Alerts** | Mở rộng nhóm, Mute hoặc Unmute theo ứng dụng, Dismiss group để bỏ cả nhóm. Mute giữ lịch sử, ẩn banner và âm báo. Mở Settings → Notifications → Muted apps để bỏ tắt tiếng kể cả khi lịch sử đã trống. |
| **Reply** | Có trên thông báo còn hoạt động, có hành động trả lời và runtime có bộ đếm lần phát. Gõ nội dung rồi Enter hoặc Send. Đây là yêu cầu tới ứng dụng, việc giao tin do ứng dụng quyết định. Đổi tab giữ bản nháp trong cùng Dashboard. Đóng Dashboard, nạp lại, khóa, mất trạng thái khóa hoặc thay thông báo sẽ bỏ bản nháp liên quan. Tối đa 10 bản trong RAM, mỗi bản 4.096 đơn vị UTF-16. |
| **Quick Settings → Awake** | Nhấn ô chính để bật vô hạn hoặc tắt. Mở chi tiết để chọn 15, 30, 60 phút hoặc vô hạn. Chỉ báo đang bật sau khi giữ được quyền chặn idle. Nạp lại QML giữ hạn theo thời gian từ lúc khởi động. Restart toàn tiến trình sẽ bỏ yêu cầu. |
| **Home → Edit Home** hoặc Settings → Control Center | Chọn bố cục Balanced, Compact hoặc Media. Chọn Controls hoặc Cards, kéo để đổi thứ tự hoặc dùng Ctrl+↑/↓. Space ẩn/hiện. Done ghi một lần, Cancel/Escape bỏ bản nháp. Nếu tùy chọn đã đổi từ nơi khác, nạp lại trước khi sửa tiếp. |
| **Home → biểu tượng máy ảnh** sau khi có kết quả, hoặc chi tiết Record | Xem tám kết quả gần nhất trong phiên. Chỉ nhận ảnh vùng đã lưu hoặc kết quả chốt bản ghi từ trình ghi. Preview, Add to tray và Reveal dùng đúng tệp đã xác nhận. Ghim một ảnh PNG tối đa 8 MiB ở góc, nút đóng giải phóng ảnh. Satty lưu bản chỉnh sửa riêng. Ảnh toàn màn hình vẫn theo luồng Satty cũ. |

Ảnh xem trước giới hạn 12 MB, PDF 20 MB, văn bản 16 KiB. ZIP chỉ liệt kê tối đa 48 tên từ tệp không quá 4 MiB. HTML hiển thị dạng chữ. Media tối đa 256 MiB mỗi tệp, hai vị trí tạm tối đa 512 MiB, tối đa 5 giây để sao chép. Mỗi lần mở kiểm lại định danh và cả đường dẫn gốc lẫn đích. Trình chuyển đổi và bộ phát đọc bản sao riêng. Tạo bản sao cục bộ có thể tốn bộ nhớ trên máy ít RAM.

Chỉ khi cần hiển thị nội dung được bảo vệ, Rice hỏi trạng thái khóa Hyprland cách nhau 500 ms, mỗi lần tối đa 1 giây và 4 KiB. Việc phát hiện khóa có độ trễ. Không rõ trạng thái thì chặn trình bày và dừng media. Trình xem, bản nháp và ảnh ghim dùng chung một bộ quan sát.

## Tính năng tùy chọn

Các tùy chọn sau mặc định tắt.

- **Settings → Dynamic Island → Hide idle Island** thu Island thành tay nắm lúc rảnh. Di chuột lên mép trên để mở lại.
- **Settings → Desktop tools → Play queue** hiện nút hàng đợi trên thẻ Media khi player thực sự cung cấp TrackList. Tối đa 200 dòng. Xem hoặc sửa tùy quyền của player. Kiểm tra lại tên bus, chủ sở hữu và bài hát trước khi điều khiển. Các nút phát thông thường giữ nguyên khi thiếu TrackList.
- **Dock** dùng chung danh sách yêu thích với launcher. Nhấp để kích hoạt hoặc mở, chuột giữa hay Shift+Enter yêu cầu cửa sổ mới, chuột phải hoặc Menu đổi ghim. Dùng Tab, ←/→, Home/End và Escape khi Dock có focus. Dock ẩn nhường chuột cho ứng dụng. Tắt sẽ dỡ Dock và dừng kiểm tra hình học.
- **Desktop widgets** có đồng hồ, lịch tháng và Focus. Trong Edit, kéo để di chuyển, dùng tay nắm để đổi cỡ hoặc dùng phím mũi tên và Shift+mũi tên. Enter/Done lưu, Escape/Cancel bỏ thay đổi. Chế độ thường cho phép nhấp xuyên. Tắt vẫn giữ vị trí.

## Bảo toàn và đường lui

- Cấu hình vẫn dùng SettingsPreferences và preferences.py. Giữ nguyên các khóa cũ và dữ liệu lạ khi lưu. Không chép đè toàn bộ preferences.json để tắt một mục.
- Tệp ghim ở `$XDG_STATE_HOME/rice-file-tray/pinned.json` hoặc `~/.local/state/rice-file-tray/pinned.json`, quyền 0600. Khi báo hỏng, giữ tệp gốc để phục hồi. Không xóa các tệp được tham chiếu.
- Settings và bản lưu tốt gần nhất nằm trong `$XDG_CONFIG_HOME/rice-settings/`. Dữ liệu Dock vẫn do `Quickshell.stateDir/launcher.json` quản lý. Bản sao riêng trước khi áp dụng nằm ngoài gói phát hành.
- Để tắt tạm một phần, đặt biến tương ứng bằng 0 trong môi trường của riêng tiến trình Rice Shell ở lần khởi động được phép. Bỏ biến để dùng lại. Các biến không ghi đè tùy chọn.

| Biến | Hành vi khi bằng 0 |
| --- | --- |
| `RICE_FILE_TRAY` | Đóng lối mở và thao tác Tray. Giữ chức năng mở tệp của Capture và Preview. |
| `RICE_NATIVE_FILE_DRAG` | Tắt kéo ra từ Tray và thả trực tiếp lên Island. Giữ các nút thao tác. |
| `RICE_EXTENDED_PREVIEW` | Một mục và trang PDF đầu, ảnh và văn bản vẫn hoạt động. Tắt tạo bản sao media. |
| `RICE_NOTIFICATION_GROUPS` | Danh sách phẳng, các ứng dụng đã mute vẫn im lặng. |
| `RICE_TIMED_AWAKE` | Chỉ bật vô hạn hoặc tắt, không nhận hẹn giờ mới. |
| `RICE_ISLAND_TRAY` | Tắt lối vào khay từ Island, giữ nút ở Home. |
| `RICE_EDIT_HOME` | Bố cục mặc định, ẩn trình sửa, giữ tùy chỉnh đã lưu. |

Khi dùng cả hai gói, hoàn nguyên bản Dynamic Island trước các tệp core của đợt đầu. Gỡ riêng đợt Reply để quay về Quickshell mặc định. Bản mặc định không phát hiện được mọi lần thay thông báo giống hệt nên Rice tự ẩn Reply. Gỡ đợt Capture để trở về quy trình lưu và clipboard cũ. Gói triển khai có manifest, SHA-256, nội dung trước/sau và lệnh hoàn nguyên theo đợt. Khi hoàn nguyên toàn bộ, dừng riêng Rice Shell theo quyền phiên và kiểm tra xung đột trước. Để nguyên tệp cá nhân, ảnh, video và trạng thái mới hơn.

## Phạm vi

Nguồn tham chiếu là Quickintosh `b04ceef31484d0ffcb18c8eebfefa58ed4bc9870` và các bước ghép đã ghim trong gói nghiên cứu. Tích hợp dùng các thành phần Rice hiện có. Giữ giao diện tối, Noto Sans, nguồn biểu tượng, đồng hồ khóa, UWSM, hypridle, hyprlock, giao dịch theme và COD-29. Bộ chuyển đổi DDC chờ kiểm chứng màn hình ngoài. Native glass chỉ có phép thử biên dịch riêng. Không cài desktop, phiên Nix, tài khoản, font, plugin hay dịch vụ mạng mới.
