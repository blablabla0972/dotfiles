# Nghiên cứu chuyển động · 15/12/2026

## Căn cứ thiết kế

[Apple WWDC23 về spring](https://developer.apple.com/videos/play/wwdc2023/10158/) giải thích chuyển động liên tục khi đổi đích và duy trì vận tốc. [Live Activities](https://developer.apple.com/design/human-interface-guidelines/live-activities) mô tả các trạng thái hiển thị. Không có thông số nội bộ của Dynamic Island được công bố ở các nguồn này. [Qt Quick Behavior](https://doc.qt.io/qt-6/qml-qtquick-behavior.html) bắt đầu từ giá trị hiện tại khi đổi đích, nhưng điều đó chưa chứng minh vận tốc liên tục. [FrameAnimation](https://doc.qt.io/qt-6/qml-qtquick-frameanimation.html) và [ElapsedTimer](https://quickshell.org/docs/v0.3.0/types/Quickshell/ElapsedTimer/) cung cấp hai nguồn thời gian với điểm lấy mẫu khác nhau.

[Phép đo ngày 14/12](2026-12-14-apple-motion-research.md) cho T10–90 khoảng 234–267 ms từ ba cảnh Apple ở độ phân giải khoảng 33 ms mỗi khung. Các cảnh có thể đã dựng và khác hình học, vì vậy không dùng chúng làm thời lượng hay mục tiêu khớp từng pixel.

## Đổi hướng, đổi tab và giảm chuyển động

QTest với Dashboard thật cho thấy đổi Power sang Config sau 50 ms từng làm opacity tụt từ 0,937646 xuống 0,84 và độ lệch tăng từ 0,249416 lên 0,64 px. Sau khi giữ animation đang chạy, opacity ngay trước và sau lần đổi đều là 0,96544, lệch dọc cùng 0,13824 px. Mẫu kế tiếp lên 0,98685 và lệch 0,05260 px. Bật giảm chuyển động đưa opacity về 1, độ lệch về 0 và giữ trang Config. Thời điểm từng mẫu có thể khác nhau. Tiêu chí ở đây là bước nhảy tức thời.

Trong Sway headless 1920×1080 ở chế độ 144 Hz, scale 1, pixman, cửa sổ 800×400, IslandShape mở từ 138×32 đến 420×160. Bề rộng vượt ngưỡng 10% tại 31,07 ms và 90% tại 128,21 ms theo nội suy mẫu QML. **T10–90 khoảng 97 ms** so với 95 ms trong lần thử trước khi đổi clock. Date.now của đầu đo chỉ có độ phân giải mili giây. Không suy ra khác biệt có ý nghĩa từ hai mẫu riêng lẻ.

- Khi ngắt tại các ngưỡng 25%, 50% và 75%, mẫu thực đầu tiên vượt ngưỡng mở nằm ở 25,42%, 57,03%, 75,90%. Chiều đóng là 29,14%, 53,28%, 76,62%. Cả sáu lần giữ vị trí tại lúc đổi đích và dừng đúng đích cuối.
- Đo riêng IslandSpring với bước 1 ms và cùng cấu hình mở. Cả sáu lần đổi đích không có chênh lệch ở bất kỳ thành phần vị trí hoặc vận tốc nào, dưới dung sai 0,01 px và 0,01 px/s. Đây là trạng thái QML nội bộ. Chưa có phép đo vận tốc từ video màn hình.
- Không đổi hệ số spring hoặc easing. Tại lần đồng bộ cửa sổ, FrameAnimation có thể chưa phát tick mới. Dùng ElapsedTimer đơn điệu ở afterAnimating khắc phục mẫu đứng yên giữa hai tick. Driver không gắn cửa sổ dùng frameTime. Đường giảm chuyển động kết thúc ngay và đặt vận tốc về 0.

## Nhịp trình bày

Đo tín hiệu wp_presentation từ surface Island và Launcher trên Sway GLES2 headless, 1920×1080 ở chế độ 144 Hz, 5 giây làm nóng. Mỗi cây chạy ba lượt, mỗi lượt 12 chu kỳ mở/đóng Home hoặc 16 chu kỳ Launcher. Cửa sổ lấy mẫu dài 450 ms kể từ trước IPC. Bỏ chu kỳ đầu mỗi lượt. First là độ trễ từ lệnh tới tín hiệu đầu, gap là khoảng giữa hai tín hiệu liên tiếp trong cùng cửa sổ. Đơn vị ms, phân vị lấy theo chỉ số phần nguyên của (n−1)×p sau khi sắp tăng.

| Mẫu | First n | First P50 | P95 | P99 | Gap n | Gap P50 | P95 | P99 | PSS đầu → cuối (MiB) | RSS đầu → cuối (MiB) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Home trước | 66 | 23,39 | 32,31 | 33,83 | 4505 | 6,14 | 6,26 | 6,4 | 157,8 → 157,6 | 223,5 → 227,6 |
| Home giữa đợt sửa | 66 | 23,39 | 26,35 | 27,32 | 4510 | 6,13 | 6,23 | 12,19 | 176,5 → 191,9 | 224,4 → 238,7 |
| Home sau | 66 | 23,51 | 31,3 | 33,4 | 4500 | 6,14 | 6,25 | 6,47 | 165,3 → 169,5 | 232,8 → 237,6 |
| Launcher trước | 90 | 33,82 | 35,42 | 37,14 | 2228 | 6,11 | 6,22 | 6,36 | 188,4 → 198,7 | 233,9 → 245,1 |
| Launcher sau | 90 | 33,59 | 36,09 | 39,83 | 2229 | 6,12 | 6,23 | 6,35 | 188,7 → 199,7 | 234,4 → 246,1 |

Các lượt đầu có tải kiểm thử khác. Khi chạy lại riêng, P99 khoảng cách Home vẫn tăng từ 6,40 lên 12,19 ms. Đo tách riêng đoạn mở cho thấy lần cập nhật sau đồng bộ đầu có thể đọc trùng thời gian tick. Sau khi đổi sang ElapsedTimer, P99 ba lượt là 6,52, 6,42 và 6,37 ms. Mẫu gộp sau sửa là 6,47 ms. Lượt Home cuối chạy sau lượt đối chứng, không xen kẽ. PSS cuối cao hơn khoảng 11,9 MiB và RSS cao hơn 10,0 MiB ở nhóm mẫu này. Không khẳng định tiết kiệm bộ nhớ.

Launcher có lần đo tách thời điểm cho PSS cuối 164,5 và 202,6 MiB. Bảng trên dùng phép đo lại sát nhau theo thứ tự trước/sau, sau/trước, trước/sau để giảm nhiễu từ mức chia sẻ trang bộ nhớ. PSS và RSS là trung vị ba lần đọc smaps_rollup tại mỗi mốc. Không diễn giải chênh lệch ngắn hạn là rò bộ nhớ hoặc lợi ích ổn định.

Mọi cửa sổ đo đều có sự kiện trình bày. Sequence, refresh và flags đều bằng 0 nên không tính được số lần lỡ nhịp. Độ dài khoảng 6 ms của compositor ảo không chứng minh tốc độ khung hình thực trên panel 144 Hz. Chưa có số đo i915 hoặc lần chạy Hyprland lồng thành công. Giữ nguyên shader, preload, VRR và direct scanout.

## Kiểm tra hình ảnh

Ở scale 1, 1,25 và 2 đã kiểm 15 ảnh chụp trên Sway riêng của trạng thái nghỉ, Home, đảo chiều, Launcher và thông báo tiếng Việt. Ở 2×, vùng Home có thể cuộn trong 960×540 logic. Nhãn trạng thái ghi hình bị rút gọn ngoài ý muốn, sau sửa hiển thị trọn chữ Unavailable và giữ mô tả trợ năng Status unavailable. Ảnh tĩnh cho biết bố cục và nội dung cuối, không chứng minh toàn bộ chuỗi chuyển động. Phiên lab không nối mạng, Bluetooth hay mixer của người dùng.

## Đo xen kẽ sau giai đoạn đầu

Để phân biệt chênh lệch thời điểm với chênh lệch bản dựng, chạy thêm Home bằng chính quy trình ghép cặp như Launcher. Bảng trên giữ các mốc Home khi tìm lỗi. Bảng dưới dùng cùng checkout và thứ tự trước/sau, sau/trước, trước/sau cho cả hai chức năng.

| Bề mặt | First P50 / P95 / P99 (ms) | Gap P50 / P95 / P99 (ms) | Số gap | PSS đầu → cuối (MiB) | RSS đầu → cuối (MiB) |
|---|---:|---:|---:|---:|---:|
| Home trước | 22,83 / 23,36 / 23,65 | 6,11 / 6,21 / 6,32 | 4561 | 187,9 → 187,5 | 234,4 → 234,7 |
| Home sau | 22,97 / 23,84 / 40,42 | 6,12 / 6,21 / 6,28 | 4539 | 186,9 → 191,4 | 233,1 → 238,4 |
| Launcher trước | 33,82 / 35,42 / 37,14 | 6,11 / 6,22 / 6,36 | 2228 | 188,4 → 198,7 | 233,9 → 245,1 |
| Launcher sau | 33,59 / 36,09 / 39,83 | 6,12 / 6,23 / 6,35 | 2229 | 188,7 → 199,7 | 234,4 → 246,1 |

Launcher có gap P99 gần như giữ nguyên, độ trễ đến khung đầu P95 tăng 0,67 ms và P99 tăng 2,69 ms. PSS cuối chênh khoảng 1 MiB khi ghép cặp. Không kết luận tăng tốc toàn giao diện hoặc suy ra độ mượt trên màn hình vật lý từ các phân vị này.

**Độ trễ mở Home cần theo dõi.** P99 khoảng cách khung giảm từ 6,32 xuống 6,28 ms trong khi P99 từ lệnh đến khung đầu tăng từ 23,65 lên 40,42 ms. Hai lần mở chậm nhất là 47,25 và 40,42 ms, cùng ở lượt thứ hai. Hai lượt còn lại không vượt 23,77 ms. Một cặp kiểm tra riêng, không trộn vào bảng, có độ trễ lớn nhất 24,15 ms ở bản trước và 38,53 ms ở bản sau trên 22 lần đo mỗi bản. IPC, khởi tạo giao diện và lập lịch đều nằm trong đường đo. Chưa xác định được nguyên nhân hai lần mở chậm. PSS cuối chênh khoảng 3,9 MiB trong ba lượt xen kẽ. Không thay thời lượng để che độ trễ này.

## Tách thời gian chờ IPC

Đầu đo trong bản sao dùng một lần ghi mốc khi vào và ra khỏi hàm QML. Mỗi bản có 44 lượt mở hoặc đóng sau làm nóng. Đồng hồ trong QML có độ phân giải 1 ms và việc ghi log tạo thêm chi phí. Không gộp các lượt này vào số đo không ghi log.

| Phân vị 99 (ms) | Trước sửa | Giai đoạn đầu |
|---|---:|---:|
| Gọi lệnh đến khung đầu | 24,36 | 34,01 |
| Gọi lệnh đến khi vào QML | 17,26 | 26,43 |
| Thời gian trong hàm | 1,00 | 1,00 |
| Vào QML đến khung đầu | 7,47 | 7,68 |

Ở hai mẫu chậm nhất, 26,43 và 28,33 ms đã trôi qua trước khi vào hàm QML trong tổng 34,01 và 36,16 ms. Phần chờ đó cần đo riêng khi chạy Hyprland thật để phân biệt khởi tạo tiến trình, lập lịch và IPC. Giữ nguyên hệ số spring.

## Khúc xạ khi mở bảng

A/B trên Sway, Mesa llvmpipe và Quickshell dùng 20 ảnh tổng hợp 1920×1080, đổi khi đóng. Khi tắt nguồn ảnh lúc không dùng, lần mở đầu mất 65 ms để ảnh chuyển sang Ready ở cả 1× và 2×. Lần mở lại mất 9 và 11 ms. So với ảnh khi đã ổn định, số kênh màu lệch hơn 5 đơn vị ở khung đầu là 18.233 và 69.516. Nạp sẵn cho kết quả khớp ở cả hai scale và khi đảo chiều. Phép thử so sánh trọng số rời rạc, không đo thời điểm photon xuất hiện trên panel.

Nạp sẵn có chi phí. Trace riêng ở 1× ghi nhận 20 lần tạo texture 1138×640 thay vì 2 trong toàn chuỗi. Đây là số lần tạo, không phải lượng texture cư trú đồng thời. Giữ cách nạp hiện có để khung đầu có đủ khúc xạ. Chưa có phép đo chi phí trên i915.

## Đo lại ở giai đoạn hai

So sánh lại bản gốc và bản giai đoạn hai ngay sau hồi quy, không chạy đồng thời bộ test. Vẫn dùng cùng Sway GLES2, trình tự ghép cặp và quy tắc bỏ lượt đầu. Mỗi hàng lấy ba lần chạy. Mọi lần mở và đóng đều có phản hồi trình bày. Các phân vị là P50 / P95 / P99 theo ms. Bộ nhớ lấy trung vị ba lần đọc tại mỗi mốc.

| Bề mặt | Lượt | Lệnh → khung đầu | Số khoảng | Khoảng cách khung | PSS đầu → cuối (MiB) | RSS đầu → cuối (MiB) |
|---|---:|---:|---:|---:|---:|---:|
| Home gốc | 66 | 22,81 / 24,42 / 31,38 | 4544 | 6,13 / 6,28 / 6,36 | 187,27 → 185,47 | 231,29 → 236,95 |
| Home cuối | 66 | 22,64 / 23,54 / 24,28 | 4541 | 6,14 / 6,28 / 6,36 | 191,86 → 190,56 | 236,09 → 235,88 |
| Launcher gốc | 90 | 25,51 / 34,47 / 35,34 | 2221 | 6,14 / 6,30 / 6,38 | 189,98 → 199,68 | 234,89 → 244,73 |
| Launcher cuối | 90 | 26,12 / 34,55 / 35,21 | 2218 | 6,14 / 6,30 / 12,19 | 188,86 → 200,21 | 233,73 → 245,14 |

**Launcher có P99 khoảng cách khung cao hơn trong đợt cuối.** Mọi khoảng trên 9 ms đều nằm giữa khung thứ nhất và thứ hai lúc mở. Bản gốc có 6, 6 và 8 lần trong ba lượt, bản cuối có 3, 11 và 10 lần. Tương ứng 20/45 và 24/45 lần mở. Tính trên toàn bộ các khoảng khi mở và đóng, tỷ lệ tăng từ 0,90% lên 1,08%, vừa vượt mốc 1%. Ở đợt đo giai đoạn đầu số lần này là 22 và 18, theo chiều ngược lại. Nếu tách đúng một khoảng đầu của mỗi lần mở ở cả hai bản, P99 của 2.176 và 2.173 khoảng còn lại là 6,342 và 6,337 ms. Bảng trên vẫn tính đủ cả khoảng đầu.

Đối chiếu mã khung giữa commit và phản hồi trình bày cho nhóm trên 9 ms, trung vị khoảng cách hai commit là 6,54 và 6,59 ms. Trung vị thời gian từ commit thứ hai tới trình bày là 6,14 và 6,13 ms. Ở nhóm còn lại của các lần mở, thời gian chờ tương ứng là 0,29 và 0,27 ms. Chênh lệch xuất hiện cả ở khâu trình bày. Chưa có căn cứ quy nguyên nhân cho spring hoặc điều chỉnh hệ số. Sequence, flags và refresh đều bằng 0 trên đầu ra ảo nên các số này không cho biết số nhịp bị lỡ trên màn hình thật.

PSS cuối của Home cao hơn 5,09 MiB và của Launcher cao hơn 0,53 MiB. P99 từ lệnh tới khung đầu của Home thấp hơn trong đợt này, trái với đợt trước. Cần đo trên cùng GPU và đầu ra vật lý để kết luận về độ trễ và chi phí dựng hình khi dùng hằng ngày.

## Giai đoạn bốn · Kiểm tra bố cục và lặp lại phép đo

Theo cách phân loại của [Live Activities](https://developer.apple.com/design/human-interface-guidelines/live-activities), kiểm thêm 45 ảnh bằng Island.qml với nội dung giả, ở 1×, 1,25× và 2×. Idle giữ lối vào Control Center. Bản minimal giữ biểu tượng. Bản compact rút gọn tiêu đề dài trước dạng sóng hoặc phần trăm. Bản split tách nguồn phụ vào vòng riêng. Bản expanded chừa chỗ cho điều khiển media hoặc nút đóng. Các ảnh ở 13% và 81% của bài hát, 57% và 94% của hoạt động cho thấy thanh tiến độ và chữ không chồng nhau. Trên desktop, cả hai phần của split cùng nằm ở giữa cạnh trên.

Khi đổi đích từ media sang hoạt động sau mốc hẹn 85 ms, cả ba mức thu phóng còn chuyển động lúc đổi, hiện nội dung mới trong mẫu sau đó và dừng đúng ở 420 × 176 với tiến độ 36%. Đây là kiểm tra theo ảnh và trạng thái QML. Không dùng thời điểm chụp làm số đo độ trễ. Fixture tắt Dashboard và banner. Hai bề mặt này được kiểm ở bộ ảnh toàn shell.

Đo lại bằng ba cặp trên Sway GLES2 sau khi sửa ghi hình, Awake, quy tắc cửa sổ và IME. Không chạy đồng thời bộ hồi quy. Đợt này diễn ra trước thay đổi riêng cho phục hồi theme, chọn tuyến âm thanh và các ca kiểm thử cuối. Các thay đổi sau đó không chỉnh thuật toán chuyển động. Giữ nguyên cách ghép cặp và cửa sổ 450 ms. Không thiếu phản hồi trình bày. Giá trị thời gian theo ms, bộ nhớ theo MiB.

| Bề mặt | Lượt | Lệnh → khung đầu P50 / P95 / P99 | Số khoảng | Khoảng cách khung P50 / P95 / P99 | PSS đầu → cuối |
|---|---:|---:|---:|---:|---:|
| Home gốc | 66 | 22,79 / 26,28 / 32,39 | 4528 | 6,15 / 6,27 / 6,40 | 179,59 → 185,05 |
| Home đợt bốn | 66 | 22,62 / 24,52 / 27,62 | 4558 | 6,12 / 6,25 / 6,36 | 182,97 → 185,47 |
| Launcher gốc | 90 | 33,76 / 48,05 / 51,49 | 2231 | 6,14 / 6,29 / 6,38 | 180,03 → 192,46 |
| Launcher đợt bốn | 90 | 33,44 / 40,18 / 46,56 | 2222 | 6,13 / 6,27 / 6,34 | 182,81 → 193,73 |

Ở Launcher, 19/45 lần mở bản gốc và 10/45 lần mở bản sửa có khoảng đầu vượt 9 ms. Kết quả đổi chiều so với giai đoạn hai. P99 của khoảng đầu trong nhóm trên 9 ms tăng từ 12,87 lên 18,43 ms dù tần suất giảm. Với toàn bộ khoảng còn lại, P99 là 6,344 và 6,327 ms. PSS cuối của Home tăng 0,42 MiB và Launcher tăng 1,26 MiB. Không suy ra mức cải thiện ổn định hoặc giảm sử dụng RAM từ một đợt. Giữ nguyên spring vì không có bằng chứng quy chậm khung đầu cho thông số vật lý.

### Chi tiết từng chiều chuyển động của đợt bốn

Cột lần đầu ghi độ trễ đến lần trình bày đầu tiên ở từng lượt chạy. Các mẫu sau bỏ một chu kỳ khởi động mỗi lượt. Hai cột phân phối lần lượt ghi P50, P95, P99 và giá trị lớn nhất theo ms. Mỗi phân vị lấy mẫu ở vị trí làm tròn xuống của (n − 1) × p sau khi sắp thứ tự, tính từ 0.

| Bề mặt | Pha | Lần đầu A / B / C | n | Độ trễ | Số khoảng | Khoảng cách khung |
|---|---|---:|---:|---:|---:|---:|
| Home gốc | Mở | 18,00 / 17,26 / 18,43 | 33 | 18,01 / 23,41 / 23,56 / 25,00 | 2294 | 6,15 / 6,27 / 6,34 / 12,97 |
| Home gốc | Đóng | 23,06 / 33,26 / 23,00 | 33 | 23,20 / 27,67 / 32,39 / 33,58 | 2234 | 6,14 / 6,27 / 12,18 / 12,61 |
| Home sửa | Mở | 18,11 / 17,96 / 18,26 | 33 | 17,96 / 20,55 / 22,58 / 23,01 | 2313 | 6,11 / 6,22 / 6,28 / 6,50 |
| Home sửa | Đóng | 22,96 / 23,07 / 22,77 | 33 | 23,05 / 26,45 / 27,62 / 27,72 | 2245 | 6,12 / 6,28 / 12,17 / 12,42 |
| Launcher gốc | Mở | 49,23 / 41,93 / 59,85 | 45 | 35,06 / 50,52 / 51,49 / 55,70 | 1345 | 6,14 / 6,29 / 12,30 / 18,19 |
| Launcher gốc | Đóng | 24,84 / 23,21 / 29,34 | 45 | 23,71 / 33,43 / 41,31 / 43,25 | 886 | 6,14 / 6,28 / 6,35 / 6,46 |
| Launcher sửa | Mở | 43,01 / 42,21 / 50,47 | 45 | 34,54 / 42,97 / 46,56 / 55,62 | 1338 | 6,13 / 6,24 / 6,34 / 24,57 |
| Launcher sửa | Đóng | 23,70 / 23,86 / 25,61 | 45 | 23,52 / 31,86 / 33,08 / 33,64 | 884 | 6,14 / 6,29 / 6,34 / 6,45 |

Ba khoảng trên 14 ms đều là khoảng đầu lúc mở Launcher. Ở bản gốc có một khoảng 18,19 ms. Bản sửa có hai khoảng 18,43 và 24,57 ms trong lượt hai. Trong mẫu 24,57 ms, khoảng giữa hai commit là 18,91 ms và khung thứ hai đợi 6,14 ms để trình bày. Mẫu này cần được giữ khi đánh giá đuôi phân phối. Việc giảm P99 gộp trong đợt bốn không loại trừ giật ở lần mở cá biệt.

## Đợt sáu · Hyprland lồng với phản hồi trình bày

Ba cặp xen kẽ A/B, B/A, A/B cho mỗi bề mặt. A là mã gốc, B là bản sửa trước phần bổ sung Enter số và xử lý lặp sau chọn bằng chuột. Cùng Quickshell phục hồi, Sway headless GLES2 và Hyprland 0.57.2 cấu hình tối thiểu. Sway yêu cầu 144 Hz, WAYLAND-1 1920×1080 báo 60 Hz, scale 1. Phản hồi wp_presentation có flags 1, sequence và refresh bằng 0. Không tính số nhịp lỡ hay FPS màn hình vật lý từ dữ liệu này.

Tách chu kỳ đầu trong từng lượt. Mỗi ô thời gian gộp theo thứ tự P50 / P95 / P99 / lớn nhất, đơn vị ms. Lấy phần tử ở chỉ số ⌊(n−1)p⌋. Mốc bắt đầu ngay trước khi gọi IPC, cửa sổ 450 ms. Sự kiện trình bày đầu tiên của bề mặt có thể chưa chứa nội dung cuối. Cả 336 cửa sổ đều có phản hồi. Không đồng nghĩa với không rơi khung. Launcher nhận 57 phản hồi discarded mỗi bản, Home nhận 3 mỗi bản.

| Bề mặt | Pha | Bản | Lần đầu từng lượt | n lặp | Tới khung đầu | Số khoảng | Khoảng trình bày |
|---|---|---|---|---:|---|---:|---|
| Launcher | mở | Gốc | 57,69 / 59,72 / 67,30 | 45 | 52,38 / 55,36 / 56,95 / 61,99 | 561 | 12,20 / 24,09 / 24,33 / 24,43 |
| Launcher | mở | Sửa | 55,75 / 64,19 / 63,22 | 45 | 52,65 / 60,57 / 61,41 / 78,46 | 564 | 12,22 / 24,03 / 24,30 / 24,46 |
| Launcher | đóng | Gốc | 34,82 / 35,99 / 34,38 | 45 | 32,44 / 36,82 / 39,36 / 45,27 | 359 | 12,15 / 18,28 / 24,30 / 24,37 |
| Launcher | đóng | Sửa | 39,82 / 34,45 / 30,23 | 45 | 31,67 / 36,41 / 38,88 / 44,71 | 360 | 12,17 / 18,31 / 24,23 / 24,33 |
| Home | mở | Gốc | 24,73 / 24,70 / 32,70 | 33 | 27,32 / 31,55 / 33,09 / 34,46 | 2285 | 6,04 / 6,11 / 6,15 / 12,16 |
| Home | mở | Sửa | 29,92 / 29,30 / 31,01 | 33 | 27,52 / 31,92 / 32,33 / 33,46 | 2280 | 6,04 / 6,11 / 6,16 / 18,11 |
| Home | đóng | Gốc | 32,25 / 29,89 / 31,78 | 33 | 32,42 / 37,06 / 37,36 / 37,70 | 2262 | 6,04 / 6,12 / 6,14 / 12,15 |
| Home | đóng | Sửa | 29,67 / 35,89 / 32,23 | 33 | 32,84 / 36,88 / 36,93 / 39,98 | 2255 | 6,04 / 6,11 / 6,14 / 18,14 |

**Chưa chứng minh tăng tốc.** Chênh lệch P95 khoảng trình bày gộp tối đa 0,06 ms. Khi mở Launcher, P95 tới khung đầu tăng 55,36 → 60,57 ms, nhưng chênh lệch theo cặp là +6,51 / −1,81 / +1,22 ms. Cực đại khoảng mở và đóng Home tăng từ khoảng 12 lên 18 ms ở lượt ba. Mẫu ngắn, các khoảng trong một lượt có liên hệ. Giữ hệ số spring và easing. Không quy các ngoại lệ cho hoạt ảnh khi chưa tách chi phí gọi lệnh và compositor.

**Đảo chiều.** Kiểm riêng ba lượt Dashboard với Quickshell phục hồi và Hyprland lồng. Đo qua IPC và trạng thái cửa sổ của compositor, kiểm PID cùng thời điểm bắt đầu trong sandbox thay cho user manager. Mở 52,7–57,3 ms, nhả vùng nhận nhập 28,2–34,7 ms và thu về hình học gọn 1516,0–1526,3 ms. Các mốc này đo vòng đời cửa sổ.

### Tách độ trễ Launcher trên bản giao

Hai cặp bổ sung đảo thứ tự bản và compositor, 12 chu kỳ mỗi lượt. Đặt dấu thời gian trong bản sao tạm của handler IPC. Ghép từng phản hồi với commit Wayland theo ID. Bỏ chu kỳ đầu, còn 22 lần mở mỗi hàng. Cột thành phần là trung vị ms, cột tổng là P50 / P95 / max. Date.now trong QML có độ phân giải 1 ms, đã kiểm chênh lệch đồng hồ so với CLOCK_MONOTONIC. Các trung vị không cộng trực tiếp được.

| Môi trường | Bản | Gọi tới QML | Trong hàm | Ra hàm tới commit | Commit tới trình bày | Tổng | Khoảng hai commit đầu | Khoảng hai khung đầu |
|---|---|---:|---:|---:|---:|---|---:|---:|
| Sway | Gốc | 16,22 | 1,00 | 16,91 | 0,42 | 35,04 / 35,52 / 35,81 | 6,59 | 12,30 |
| Sway | Sửa | 16,74 | 1,00 | 17,16 | 0,40 | 35,41 / 37,52 / 43,22 | 6,54 | 12,30 |
| Hyprland lồng | Gốc | 18,40 | 1,00 | 18,51 | 12,87 | 51,23 / 63,50 / 74,01 | 7,99 | 6,03 |
| Hyprland lồng | Sửa | 18,13 | 1,00 | 18,67 | 9,88 | 50,35 / 53,53 / 54,81 | 8,28 | 6,07 |

Lượt có gắn đầu đo dùng cấu hình lab và tải nền khác, không gộp với 12 lượt ở trên. Độ trễ sau commit tăng khi chạy lồng ở cả hai bản. Không thể ngoại suy sang scanout trực tiếp. Ưu tiên đo trên thiết bị thật trước khi đổi nhịp.

### Bộ nhớ và i915

Hai scope systemd và hai phiên Sway riêng chạy song song khi có hồi quy nền. Dùng bản A/B của phép đo 12 lượt. Lấy 1856 và 1857 mẫu cách nhau khoảng 200 ms. Chờ tiến trình đạt 18 giây tuổi, chạy 7 cặp Home và Launcher, sau đó 112 chu kỳ Home, Launcher, System, Notifications. Kiểm trạng thái mỗi lần mở, đóng và cuối 240 giây nghỉ. Phạm vi này không bao phủ đủ tám nhóm tải ban đầu.

| Bản | Pha | PSS | USS | SwapPSS | Cgroup | Swap cgroup | CPU shell / scope / Sway (s) | Render shell / Sway (ms) |
|---|---|---:|---:|---:|---:|---:|---|---|
| Gốc | Tương tác | 128,98 | 105,62 | 24,05 | 281,42 | 82,12 | 18,12 / 39,63 / 2,80 | 7374,25 / 19466,35 |
| Gốc | Nghỉ | 56,88 | 45,32 | 63,60 | 86,80 | 151,80 | 0,11 / 7,19 / 0,03 | 0,73 / 4,85 |
| Sửa | Tương tác | 128,99 | 105,52 | 25,49 | 274,13 | 83,80 | 18,21 / 40,04 / 2,79 | 7396,55 / 19366,99 |
| Sửa | Nghỉ | 69,99 | 57,95 | 58,46 | 72,65 | 167,62 | 0,11 / 7,48 / 0,03 | 0,87 / 2,79 |

Các cột bộ nhớ là trung vị MiB. PSS, USS và SwapPSS thuộc tiến trình shell. Cgroup bao gồm tiến trình phụ. Trung vị của tổng PSS + SwapPSS theo bốn khối nghỉ 60 giây là 147,28 → 123,54 → 114,62 → 110,97 MiB ở bản gốc và 148,38 → 133,08 → 117,63 → 113,99 MiB ở bản sửa. PSS giảm có phần do swap. Một cặp đo chưa đủ kết luận rò rỉ hoặc tiết kiệm bộ nhớ.

Bộ đếm i915 từ fdinfo được loại trùng theo thiết bị và DRM client ID, một ID cho nhóm shell và bốn cho compositor. Dùng hiệu cuối trừ đầu theo từng ID ổn định. Một mẫu ở bản gốc lùi 15,83 ms. Không cộng bộ nhớ GPU dùng chung vào RAM. Thời gian render tích lũy không đo điện năng hoặc độ trễ mỗi khung.
