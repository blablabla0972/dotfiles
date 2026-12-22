# Dotfiles — CachyOS + Hyprland

Rice Shell chạy bằng Quickshell trên Hyprland (Lua), với Alacritty, Fcitx5/Ngó Sen,
swww/awww và Matugen. Theme có hai chế độ Dark/Light; wallpaper chỉ cung cấp focus accent.

## Cài đặt / khôi phục

Phiên tự khởi động Rice dùng UWSM và graphical-session.target. Installer chỉ liên kết cấu hình, không cài package hệ thống. Xem [khôi phục](docs/RESTORE.md)
để chuẩn bị runtime, wallpaper, GPU, backup và recovery. Trên máy mới:

```bash
git clone https://github.com/blablabla0972/dotfiles.git ~/Projects/dotfiles-live
cd ~/Projects/dotfiles-live
./install.sh --dry-run --no-state
./install.sh --no-state
```

Chọn component cụ thể khi cần; `--all` bao gồm snapshot/systemd riêng máy.
Không dùng `--all` mặc định.

## Kiến trúc / phát triển

Xem [Development](docs/DEVELOPMENT.md) cho bản đồ kiến trúc, owners, IPC, test
profiles và quy tắc preview; [AGENTS.md](AGENTS.md) cho giới hạn an toàn.

## Sử dụng

- Super+Space mở Launcher. Super+. mở bộ chọn emoji và ký hiệu. Gõ tên, nhấn Enter để dán vào cửa sổ trước hoặc sao chép khi không có cửa sổ đích.
  Gõ `?` để tra phím tắt, ví dụ `? terminal` hoặc `? Super+V`. Enter mở danh sách đầy đủ trong Settings → Keyboard.
  Workspace 5 dùng bố cục cột cuộn. Super+[ và Super+] chuyển độ rộng cột giữa ⅓, ½, ⅔ và toàn màn hình.
  Hyprland ẩn launcher, lịch sử clipboard và thông báo nổi khỏi luồng chia sẻ màn hình. Nội dung đã dán vào ứng dụng và trung tâm thông báo vẫn có thể xuất hiện.
  Super+F10 chuyển focus đến khay hệ thống. Dùng Enter để kích hoạt, Menu hoặc Shift+F10 để mở menu.
  Super+Escape hủy chuyển cửa sổ nếu đang chọn, nếu không sẽ vào chế độ buộc đóng cửa sổ.
- Super+Alt+C hoặc nút nguồn trong Control Center (Super+X) mở menu nguồn trên Island.
  Dùng 1–5 hoặc phím mũi tên để chọn rồi nhấn Enter. Khóa và ngủ có hiệu lực ngay.
  Với đăng xuất, khởi động lại và tắt máy, nhấn Enter hoặc bấm lại cùng nút trong 5 giây để xác nhận.
  Đổi lựa chọn hoặc nhấn Esc để hủy xác nhận. Khi không chờ xác nhận, Esc đóng menu.
- Super+Enter: Alacritty; Super+X: Control Center; Super+V: clipboard history;
  Super+Ctrl+Shift+F12: Safe Mode; Super+Ctrl+Shift+R: khởi động lại Rice.
- Ctrl+Shift đổi bộ gõ. Với Ngó Sen, Alacritty dùng Preedit để tránh lặp dấu khi gõ trong Vim.
  Ứng dụng khác giữ chế độ đã chọn. Nếu sửa dấu bị lặp trong một ứng dụng GTK,
  mở menu Ngó Sen bằng phím dấu huyền ASCII rồi nhấn q để thử Preedit riêng cho ứng dụng đó.
- Awake tạm ngăn cả tự khóa lẫn các bước nghỉ do hypridle quản lý.
  Tắt Awake để cho phép tự khóa trở lại.
- Super+R bắt đầu hoặc dừng quay màn hình đang dùng. Thêm Shift để chọn vùng, Alt để thu tiếng máy hoặc Ctrl để thu cả tiếng máy và mic.
  Để kết hợp vùng với âm thanh, dùng `qs ipc -p ~/.config/quickshell/rice-shell call rice toggleRecording region mic`.
  Thay `mic` bằng `none`, `system` hoặc `both`. Chọn vùng trong một màn hình. Esc hủy chọn.
- Super+Shift+T sao chép văn bản tiếng Việt và Anh, Super+Shift+Q đọc mã QR. Launcher cũng có hai thao tác này.
  Phím XF86Display mở cài đặt màn hình. Vuốt ba ngón sang phải mở Mission Control.
- Clipboard: tìm kiếm, xem trước, Enter hoặc nhấp đúp để dán vào cửa sổ trước. Chọn Sao chép để chỉ sao chép. Esc để đóng.
  Xóa có xác nhận; preview chữ giới hạn 20000 ký tự, Copy giữ nguyên dữ liệu.
  Nút trạng thái ghi cho phép tạm dừng và tiếp tục, giữ trạng thái tạm dừng qua lần đăng nhập sau.
  Lịch sử lưu tối đa 750 mục và bỏ qua nội dung lớn hơn 5 MB. Mỗi lần khởi động hoặc tiếp tục, watcher bỏ qua nội dung đang có trên clipboard.
  Rice bỏ qua nội dung được wl-paste đánh dấu nhạy cảm. Ứng dụng có thể không gửi dấu này.
  Với dữ liệu riêng tư, hãy tạm dừng và đợi trạng thái Đã dừng ghi trước khi sao chép.
  Hãy dán nội dung chỉ cho đọc một lần trước khi tiếp tục ghi vì wl-paste có thể dùng mất lượt đọc đó.
- Theme: đổi Dark/Light từ Settings/Control Center hoặc Launcher. Wallpaper
  switcher chạy cấu hình Quickshell riêng. Chỉ generator sở hữu giao dịch theme.

Cấu hình desktop, user units và script của Rice trên máy này lấy từ
`~/Projects/dotfiles-live`. Quickshell tự build và các plugin Hyprland
nằm trong `.runtime/` và `build/` của checkout. Git bỏ qua các binary này.

## Thiết lập laptop

Chạy từng lệnh trong phiên Hyprland sau khi liên kết dotfiles. Cài riêng `pipewire-jack` để lựa chọn thay JACK không làm hủy các gói còn lại.
Nếu pacman hỏi `Remove jack2? [y/N]`, gõ `y` để chuyển sang JACK của PipeWire. Nhấn Enter sẽ giữ `jack2` và hủy giao dịch đó.
Kiểm tra danh sách gói trước khi xác nhận và xem PKGBUILD khi cài XWayland Video Bridge từ AUR.

```bash
sudo pacman -S --needed libscfg qt5ct qt5-wayland wl-clip-persist tesseract tesseract-data-eng tesseract-data-vie udiskie kanshi localsend easyeffects fwupd gamemode gamescope mangohud
sudo pacman -S --needed pipewire-jack
paru -S --needed xwaylandvideobridge
sudo install -Dm644 ~/Projects/dotfiles-live/docs/10-rice-hibernate.conf /etc/systemd/sleep.conf.d/10-rice-hibernate.conf
bash ~/.config/hypr/scripts/laptop-session.sh
systemctl --user is-active rice-{lid,clipboard-persist,udiskie,kanshi}.service
```

- Nút Tailscale đọc trạng thái của tài khoản đã đăng nhập. Để cho phép người dùng `admin` điều khiển daemon, chạy `sudo tailscale set --operator=admin`.
  Quyền này cũng cho phép thay đổi các thiết lập Tailscale khác. Nút máy bay khôi phục các radio đã bật trước đó trong phiên.
- Khi khôi phục trên máy khác, liên kết thêm `./install.sh --no-state kanshi`. Mẫu trong [kanshi](config/kanshi/config) giữ chế độ, tỉ lệ và vị trí do Rice Settings quản lý.
  Dùng `hyprctl monitors all` để lấy tên đầu ra trước khi thêm cấu hình dock.
- Qt5 và Qt6 trên CachyOS dùng chung khóa `qt5ct` qua UWSM. Đăng nhập lại để mọi tiến trình nhận môi trường mới.
  `wl-clip-persist` chỉ giữ clipboard thường, bỏ qua các dấu nhạy cảm đã biết và giới hạn 5 MB.
  Tạm dừng lịch sử không tắt tính năng giữ clipboard. Dùng `wl-copy --clear` để xóa nội dung hiện tại.
- Khi gập nắp, Rice tắt eDP-1 nếu có màn hình ngoài đang hoạt động. Nếu không, Rice chờ khóa xong rồi yêu cầu ngủ.
  Máy mở lại eDP-1 khi mở nắp. Khi không thao tác, máy ngủ sau 15 phút dùng pin hoặc 30 phút cắm sạc.
  Với [cấu hình ngủ](docs/10-rice-hibernate.conf), hệ thống chuyển sang ngủ đông sau 45 phút dùng pin trong trạng thái ngủ, có thể sớm hơn khi pin yếu.
  Kiểm tra swap và thiết bị resume của từng máy trước khi bật ngủ đông.
- `rice-lid.service` giữ quyền xử lý nắp bằng `handle-lid-switch` đến khi phiên đồ họa kết thúc. Kiểm tra bằng `systemd-inhibit --list`.
  Nếu cần tắt xử lý của logind trên **mọi phiên**, kể cả màn hình đăng nhập, có thể tạo `/etc/systemd/logind.conf.d/10-lid-clamshell.conf` như dưới đây và khởi động lại máy. Với dịch vụ phiên đang chạy, bỏ qua bước này.

```ini
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
```
