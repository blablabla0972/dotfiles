# Khôi phục desktop — Rice Shell

## Runtime

Chuẩn bị CachyOS/Arch, Hyprland Lua, Qt-compatible Quickshell, Alacritty, Matugen,
ImageMagick, Node.js, Python >=3.11, fcitx5/Bamboo, font/icon, hypridle/hyprlock
và awww hoặc swww. Installer liên kết dotfiles và dùng các package đã cài.
Để dùng prompt Starship với Zsh, khởi tạo Starship trong `~/.zshrc`.
Quickshell/qs ưu tiên bản system tương thích Qt, rồi thử bản cục bộ tại
`.runtime/quickshell/current/bin/quickshell` trong checkout.
COD-29 là tùy chọn và nạp từ `build/`. Build theo [Development](DEVELOPMENT.md)
với headers khớp Hyprland. Hymission dùng bundle khớp commit Hyprland tại
`${XDG_DATA_HOME:-$HOME/.local/share}/hymission/`. Trên máy này bundle đang dùng
nằm trong `.runtime/hymission/` và được liên kết vào đường dẫn dữ liệu đó.
`.runtime/` và `build/` là dữ liệu cục bộ theo máy.

## Cài đặt và xác minh (chỉ khi được phép)

1. Chọn checkout/revision mong muốn; kiểm tra wallpaper và GPU theo máy đích.
2. Xem trước `./install.sh --dry-run --no-state`; sau khi duyệt mới chạy
   `./install.sh --no-state` (hoặc chỉ component đã chọn).
3. Kiểm tra user units, UWSM, wallpaper daemon và một owner idle/lock duy nhất.
   Installer liên kết Rice Shell, Safe Mode, wallpaper daemon, polkit agent,
   session restore và cấu hình cho document portal khi cài Hyprland.
4. Sau khi đăng nhập: `systemctl --user status rice-shell.service`,
   `journalctl --user -b -u rice-shell.service`, `hyprctl configerrors`.
   Không chạy thêm notification daemon. Super+Enter mở Alacritty;
   Safe Mode: Super+Ctrl+Shift+F12; restart Rice: Super+Ctrl+Shift+R.
5. Khi thực sự cần đổi wallpaper, chạy
   `python3 ~/.config/hypr/scripts/generate-theme.py --apply-wallpaper /path/to/wallpaper.jpg`.
   Các wrapper swww trong repo chọn awww nếu có và dùng swww của hệ thống
   khi cần. Kiểm tra JSON acknowledgment và giữ snapshot.

## Rollback

Installer backup nằm ở ~/.config/backups/dotfiles-<timestamp>-<id>/, giữ đường
dẫn tương đối trong HOME, ví dụ .config/alacritty hoặc .local/bin/<script>.
Kiểm tra đúng backup và đích; chỉ bỏ symlink do installer tạo tại đích cần
khôi phục rồi di chuyển mục backup về chỗ cũ. Không copy đệ quy qua symlink
trỏ vào repo. Giữ backup cho tới khi nghiệm thu. Khôi phục checkout trước đó
bằng installer chọn đúng component và --no-state; không reset dirty tree.
Theme transaction snapshots nằm trong ~/.local/state/desktop-wallpaper/backups/.
Nếu cần reload sau rollback, chỉ làm khi được phép; kiểm tra compositor errors
và rice-shell.service/IPC. Không tự restart desktop hoặc thay plugin.
