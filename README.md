# Dotfiles — CachyOS + Hyprland

Rice Shell chạy bằng Quickshell trên Hyprland (Lua), với Alacritty, fcitx5/Bamboo,
swww/awww và Matugen. Theme có hai chế độ Dark/Light; wallpaper chỉ cung cấp focus accent.

## Cài đặt / khôi phục

Installer chỉ liên kết cấu hình, không cài package hệ thống. Xem [khôi phục](docs/RESTORE.md)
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

- Super+Enter: Alacritty; Super+X: Control Center; Super+V: clipboard history;
  Super+Ctrl+Shift+F12: Safe Mode; Super+Ctrl+Shift+R: khởi động lại Rice.
- Clipboard: tìm kiếm, xem trước, Enter/Copy/nhấp đúp để sao chép; Esc để đóng.
  Xóa có xác nhận; preview chữ giới hạn 20000 ký tự, Copy giữ nguyên dữ liệu.
- Theme: đổi Dark/Light từ Settings/Control Center hoặc Launcher. Wallpaper
  switcher chạy cấu hình Quickshell riêng. Chỉ generator sở hữu giao dịch theme.

Cấu hình desktop, user units và script của Rice trên máy này lấy từ
`~/Projects/dotfiles-live`. Quickshell tự build và các plugin Hyprland
nằm trong `.runtime/` và `build/` của checkout. Git bỏ qua các binary này.
