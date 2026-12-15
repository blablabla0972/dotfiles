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

- Super+Space hoặc Super+. mở Launcher. Vào Settings → Keyboard để tìm và cập nhật danh sách phím tắt.
  Super+F10 chuyển focus đến khay hệ thống. Dùng Enter để kích hoạt, Menu hoặc Shift+F10 để mở menu.
  Super+Escape hủy chuyển cửa sổ nếu đang chọn, nếu không sẽ vào chế độ buộc đóng cửa sổ.
- Super+Enter: Alacritty; Super+X: Control Center; Super+V: clipboard history;
  Super+Ctrl+Shift+F12: Safe Mode; Super+Ctrl+Shift+R: khởi động lại Rice.
- Ctrl+Shift đổi bộ gõ. Với Ngó Sen, Alacritty dùng Preedit để tránh lặp dấu khi gõ trong Vim.
  Ứng dụng khác giữ chế độ đã chọn. Nếu sửa dấu bị lặp trong một ứng dụng GTK,
  mở menu Ngó Sen bằng phím dấu huyền ASCII rồi nhấn q để thử Preedit riêng cho ứng dụng đó.
- Awake tạm ngăn cả tự khóa lẫn các bước nghỉ do hypridle quản lý.
  Tắt Awake để cho phép tự khóa trở lại.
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
