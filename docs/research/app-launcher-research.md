# Nghiên cứu app launcher cho rice-shell

Ngày 20-12-2026. Các nguồn dưới đây là README/tài liệu upstream công khai, dùng để rút ra mẫu triển khai cho Quickshell + Hyprland.

## So sánh mẫu mã nguồn mở

| Dự án | Xếp hạng/tìm kiếm | Bàn phím | Mật độ giao diện |
|---|---|---|---|
| [Rofi](https://github.com/davatorium/rofi#readme) | Tokenized search, SmartCase, fuzzy/regex/prefix/glob, tùy chọn Levenshtein hoặc fzf-like sorting. Có history đưa 25 lựa chọn gần nhất lên đầu. | Điều hướng bàn phím cấu hình được, Enter chọn, Escape đóng. Nhiều mode (`run`, `drun`, `window`, `ssh`, filebrowser) và combi mode. | Popup danh sách văn bản, nhiều mode dùng chung một bề mặt. Phù hợp launcher nhỏ, thông tin cao.
| [Ulauncher](https://github.com/Ulauncher/Ulauncher#readme) | Fuzzy app search, cộng thêm calculator, shortcut, file browser và extension providers. | Một ô nhập trung tâm, kết quả chọn bằng bàn phím, provider có thể trả hành động riêng. | Popup một cột với icon, tên và metadata. Theme là dữ liệu cấu hình. Lưu ý README ghi API extension của v6 còn thay đổi.
| [Wofi](https://github.com/SimplyCEO/wofi#readme) | Tách các chế độ `run`, `drun`, `dmenu`; tích hợp desktop files/XDG qua mode drun. | Launcher/menu cho wlroots, thích hợp phím tắt compositor và thao tác bàn phím tối giản. | GTK popup có thể style bằng CSS, giữ danh sách gọn. Không nên phụ thuộc vào fork này cho API ổn định.

## Kết luận áp dụng cho rice-shell

- **Ranking:** chuẩn hóa query, lọc theo từng token, ưu tiên exact-prefix rồi fuzzy score, cộng điểm recency. Giới hạn history nhỏ như Rofi để tránh dữ liệu cũ lấn át.
- **Providers:** tách desktop apps, shell commands, windows, files và calculator thành provider. Provider chỉ trả `id`, `title`, `subtitle`, `icon`, `action`. View Quickshell không nên biết cách đọc desktop file.
- **Keyboard:** mở launcher thì focus input ngay. Dùng Escape để đóng, mũi tên hoặc Ctrl-j/Ctrl-k để di chuyển, Enter để chạy. Giữ một phím tắt Hyprland để toggle popup.
- **Visual density:** một popup, một ô tìm kiếm, khoảng 6–8 hàng kết quả, mỗi hàng icon + tên + dòng phụ tùy chọn. Không thêm dashboard, tab hay preview khi chưa có workflow yêu cầu.
- **Wayland boundary:** surface placement và global shortcut là lớp tích hợp Hyprland/Wayland. Logic ranking và provider giữ độc lập để dễ kiểm thử.
- **Extension escape hatch:** Rofi hỗ trợ script/plugin và Ulauncher có extension ecosystem. Chỉ thêm giao thức provider ngoài tiến trình khi cần một nguồn dữ liệu thực tế.

## Nguồn chính

- Rofi features/modes: <https://github.com/davatorium/rofi#features>
- Ulauncher features and v6 status: <https://github.com/Ulauncher/Ulauncher#readme>
- Wofi wlroots launcher and modes: <https://github.com/SimplyCEO/wofi#readme>

## Nền tảng Quickshell được đối chiếu

- [PopupWindow](https://quickshell.org/docs/v0.3.1/types/Quickshell/PopupWindow/) hỗ trợ `visible`, `anchor` và `grabFocus`, nên overlay launcher có thể giữ focus bàn phím mà không cần tự dựng cơ chế Wayland riêng.
- [HyprlandFocusGrab](https://quickshell.org/docs/v0.3.1/types/Quickshell.Hyprland/HyprlandFocusGrab/) nhận danh sách cửa sổ được phép tương tác và phát `cleared` khi click ra ngoài. Đây là đường nâng cấp phù hợp nếu scrim hiện tại cần xử lý click ngoài chính xác hơn.
- [ScriptModel](https://quickshell.org/docs/v0.3.1/types/Quickshell/ScriptModel/) cập nhật model theo thay đổi danh sách, tránh dựng lại toàn bộ delegate của `ListView`. Launcher hiện tại đã dùng mô hình này ở danh sách kết quả.
- [Quickshell config files](https://quickshell.org/docs/v0.3.1/guide/introduction/) xác nhận cấu hình có thể chạy bằng `-p` hoặc `-c`. Runtime live của phiên này là `rice-shell` qua `-p`.
