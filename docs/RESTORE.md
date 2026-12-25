# Khôi phục desktop — Rice Shell

## Runtime

Chuẩn bị CachyOS/Arch, Hyprland Lua, Qt-compatible Quickshell, Alacritty, Matugen,
ImageMagick, Node.js, Python >=3.11, Fcitx5/Ngó Sen, font/icon, hypridle/hyprlock
và awww hoặc swww. Installer liên kết dotfiles và dùng các package đã cài.
Để dùng prompt Starship với Zsh, khởi tạo Starship trong `~/.zshrc`.
Quickshell/qs ưu tiên bản system tương thích Qt, rồi thử bản cục bộ tại
`.runtime/quickshell/current/bin/quickshell` trong checkout.
COD-29 là tùy chọn và nạp từ `build/`. Build theo [Development](DEVELOPMENT.md)
với headers khớp Hyprland. Hymission dùng bundle khớp commit Hyprland tại
`${XDG_DATA_HOME:-$HOME/.local/share}/hymission/`. Trên máy này bundle đang dùng
nằm trong `.runtime/hymission/` và được liên kết vào đường dẫn dữ liệu đó.
`.runtime/` và `build/` là dữ liệu cục bộ theo máy.

Để build backend Rust từ `rust/Cargo.lock`, cần Rust/Cargo stable (đã kiểm tra
với Rust 1.100.1), toolchain C/linker, `pkg-config`, GLib/GIO và `dbus-run-session`. Tính năng
lịch Rust cần `libical-glib.so.4.0` (gói `libical` trên CachyOS/Arch). Installer
tự build với `cargo build --locked --release` khi cài đầy đủ hoặc chọn
`hypr`, `quickshell`, `rice` hay `systemd`. Chọn `rust-backends` nếu chỉ
muốn build và cài binary; đặt `RICE_BUILD_RUST_BACKENDS=0` nếu không muốn build
lại (không gỡ binary cũ).

## Cài đặt và xác minh (chỉ khi được phép)

1. Chọn checkout/revision mong muốn; kiểm tra wallpaper và GPU theo máy đích.
2. Xem trước `./install.sh --dry-run --no-state`; sau khi duyệt mới chạy
   `./install.sh --no-state` (hoặc chỉ component đã chọn).
3. Kiểm tra user units, UWSM, wallpaper daemon và một owner idle/lock duy nhất.
   Installer liên kết Rice Shell, Safe Mode, hypridle, wallpaper daemon, polkit agent,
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

Installer lưu backup vào `${XDG_CONFIG_HOME:-$HOME/.config}/backups/dotfiles-<timestamp>-<id>/`, giữ đường
dẫn tương đối trong HOME, ví dụ `.config/alacritty` hoặc `.local/bin/<script>`. Với đích bên ngoài HOME, bỏ dấu / đầu đường dẫn. Biến XDG rỗng hoặc tương đối dùng giá trị mặc định.
Kiểm tra đúng backup và đích; chỉ bỏ symlink do installer tạo tại đích cần
khôi phục rồi di chuyển mục backup về chỗ cũ. Không copy đệ quy qua symlink
trỏ vào repo. Giữ backup cho tới khi nghiệm thu. Khôi phục checkout trước đó
bằng installer chọn đúng component và --no-state; không reset dirty tree.
Theme transaction snapshots nằm trong `${XDG_STATE_HOME:-$HOME/.local/state}/desktop-wallpaper/backups/`.
Khi còn `desktop-wallpaper/pending.json`, lần chạy tiếp theo giữ khóa, kiểm
phiên bản và khôi phục các đầu ra đã ghi trước khi chụp bản dự phòng mới.
Bản ghi đã xử lý nằm ở `previous-pending.json` trong snapshot bị gián đoạn.
Nếu ảnh cũ không còn, có thể yêu cầu áp dụng một tệp ảnh còn tồn tại.

Nếu nhận `rollback_incomplete`, giữ nguyên marker, các đầu ra và thư mục
backup. So sánh `manifest.json`, `appearance.json`, các bản sao đánh số và
tệp hiện tại. Không chép đè chỉnh sửa ngoài giao dịch. Trình tạo dừng nếu
không còn đủ bằng chứng để tự phục hồi, kể cả khi gặp marker từ bản cũ.
Sau khi đã sao lưu riêng, xử lý xung đột và xác nhận trạng thái nhất quán,
chỉ chuyển marker chưa xử lý ra khỏi vị trí trên khi đã phục hồi thủ công.
Nếu cần reload sau rollback, chỉ làm khi được phép; kiểm tra compositor errors
và rice-shell.service/IPC. Không tự restart desktop hoặc thay plugin.

## Phiên đăng nhập và chẩn đoán

Chọn **Hyprland (UWSM-managed)** ở màn hình đăng nhập, hoặc chạy
`uwsm start hyprland.desktop` từ TTY. Phiên Hyprland chạy trực tiếp thiếu
vòng đời `graphical-session.target` mà Rice, Safe Mode và hypridle sử dụng.
Để xem trạng thái hai unit Rice, phiên bản plugin và kiểm tra Qt, chạy
`bash "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/start-rice-shell.sh" status`.
Trong Safe Mode, nhấn lại Super+Ctrl+Shift+F12 để xem hướng dẫn.
`journalctl --user -b -u hypridle.service -u rice-shell.service` cung cấp
nhật ký khi khóa màn hình hoặc khởi động thất bại.

Khi chưa cài liên kết mới, hook phiên yêu cầu khởi động unit hypridle
của hệ thống sau khi nhập môi trường. Không khởi động thêm daemon riêng
cùng phiên. Liên kết mới chỉ có tác dụng sau khi cài và bắt đầu phiên mới.
Hãy kiểm tra trạng thái sau đăng nhập, nhất là khi chuyển từ daemon cũ.

Trước khi ngủ, hypridle đợi thông báo khóa của compositor bằng
`inhibit_sleep = 3`. Tự phát hiện không thấy hyprlock bên trong script
dùng chung. Kiểm tra `hyprland_lock_notifier_v1` khi chuyển sang máy mới.
Khi compositor thiếu giao thức này, hypridle 0.1.8 ghi cảnh báo
`Compositor is missing hyprland-lock-notify-v1!` và `Sleep inhibition disabled`.
Lệnh khóa vẫn có thể chạy nhưng máy không đợi xác nhận. Khi có giao thức,
thời gian chờ vẫn bị giới hạn bởi logind. Nếu thấy cảnh báo hoặc khóa lỗi,
kiểm tra nhật ký và xác nhận khóa thủ công trước khi cho máy ngủ.

## Khôi phục runtime native

Mốc kiểm toán ngày 15/12/2026 dùng Hyprland 0.57.2, Hymission 0.13.0-rice26,
COD-29 0.1.7, Quickshell 0.3.2 ở revision
`4f508be500dea6e5732cc3d50382a0048b17e7b1` và Qt 6.12.1. Bản Quickshell
đóng gói với Qt 6.12.0 không qua kiểm tra tương thích trong bộ này.
Dùng `bin/quickshell --private-check-compat` để kiểm tra cặp thực tế trước khi mở Rice.

Máy gốc có thêm bản Quickshell 0.3.2 với bản vá notification revisions tại
`~/.local/lib/rice-shell/quickshell-reply-0.3.2`. Repo không chứa binary
hoặc bản vá nguồn của bản build riêng đó. Nếu không có bản Reply tương thích,
Rice dùng Quickshell tương thích thông thường. Backend thông báo Rust vẫn hỗ
trợ trả lời khi hoạt động; khi cả hai đường trả lời đều không có, Rice ẩn nút Reply.

- Trong bản sao phục hồi, ghi `git rev-parse HEAD`, `Hyprland --version`,
  `pacman -Q hyprland hyprgraphics aquamarine hyprutils json-c gcc cmake qt6-base qt6-declarative qt6-shadertools`
  và checksum SHA-256 của bộ đang hoạt động. Giữ nguyên cả bộ cũ để quay lại.
- COD-29 nằm trong checkout. Sau khi build bằng headers khớp trong thư mục build riêng theo
  [Development](DEVELOPMENT.md), dùng `install -Dm755 "$build_dir/libcod29_top_edge_drag.so" "$staging/build/libcod29_top_edge_drag.so"`.
  Loader thử artifact chung mới trước, lọc commit Hyprland nhúng trong plugin và kiểm tra API hash khi nạp.
- Đặt bản Quickshell đã build tương thích tại `$staging/.runtime/quickshell/current/bin/quickshell`.
  Liên kết `current` của bộ đã kiểm trỏ tới `0.3.2-qt6.12.1`. Các gói qt6-base, qt6-declarative
  và qt6-shadertools đều ở 6.12.1-1.1. Binary báo bật jemalloc, Wayland, layer-shell, IPC,
  global shortcuts và focus grabbing của Hyprland, PipeWire, MPRIS, UPower, Bluetooth và Network.
  Các cờ này giúp đối chiếu tính năng, chưa đủ để tái tạo bản build.
  Từ gốc checkout với đường dẫn staging tuyệt đối, ép smoke dùng đúng bản vừa khôi phục.

  ```sh
  qs="$staging/.runtime/quickshell/current/bin/quickshell"
  "$qs" --private-check-compat &&
      RICE_TEST_QUICKSHELL="$qs" tests/run_headless.sh smoke
  ```

  Kiểm dòng `Quickshell` trong kết quả và xem riêng từng ca bị bỏ qua. Trong phiên thử có shell
  chạy bằng chính binary đó, đặt `pid` theo tiến trình thử rồi xác nhận
  `"$qs" ipc --pid "$pid" prop get rice status` trả về `ok`.
- Hymission dùng `$XDG_DATA_HOME/hymission/$hyprland_commit/libhymission-rice26-hg$hg.so`
  (`hg` là major.minor Hyprgraphics trong compositor). Kiểm tra checksum của bản đã lưu trước
  khi đặt vào thư mục staging. Dùng manifest [native-artifacts.sha256](native-artifacts.sha256)
  từ gốc checkout với `sha256sum -c docs/native-artifacts.sha256` để xác minh bộ mốc.
  Manifest khớp commit Hyprland `11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947`,
  Hyprgraphics 0.8.0, Aquamarine 0.16.0, Hyprutils 0.14.5 và json-c 0.19.
  Các binary riêng còn thiếu commit/patch nguồn rice26 và preset biên dịch Quickshell ban đầu. Muốn dựng lại đúng từng byte
  cần lấy bộ nguồn/bản vá và thông số build từ bản lưu của người duy trì.
- Shader trong `config/quickshell/rice-shell/theme` dùng Qt Shader Baker 6.12.1:
  vertex `qsb --qt6 -b -o glass-rim.vert.qsb glass-rim.vert`, fragment
  `qsb --qt6 -o glass-rim.frag.qsb glass-rim.frag`. Kiểm tra bằng
  `python3 -m unittest discover -s tests -p test_glass_resources.py`.
  Trước khi dùng một bộ mới, so checksum, chạy kiểm tra tương thích, test shell và
  cả hai tính năng native trong compositor cô lập. Nếu thất bại, khôi phục *cả*
  cặp Qt/Quickshell và bộ Hyprland/phụ thuộc/plugin đã xác minh từ staging.


### Đối chiếu bản dựng COD-29 ngày 15/12

Bộ đang cài và bản vừa dựng có mã khác nhau. Giữ riêng bản gốc theo manifest.
Bản mới dựa trên b1da663bd3326a162348079b472c5449269e0238 cộng các thay đổi
chưa commit trong nguồn COD-29 của đợt này. Hai bộ thử chạy độc lập trong lab.
Dùng CMake 4.5.1 và GCC 16.2.1 với kiểu build Release của CMake, cờ
`-O3 -DNDEBUG` trên bộ headers ghi ở trên. Từ checkout được phục hồi,
đặt `build_dir` trỏ tới một thư mục build tạm mới trước khi chạy.

```bash
cmake -S . -B "$build_dir" -DCMAKE_BUILD_TYPE=Release
cmake --build "$build_dir" --target cod29_top_edge_drag top_edge_drag_logic_test cod29_integration_test
sha256sum "$build_dir/libcod29_top_edge_drag.so"
```

SHA-256 tham chiếu của binary mới trong staging là
`ca5238989791fcddb49c58709736dcf2df7a5f6275340479c069c6070881d1f8`.
Đối chiếu các đầu vào và commit nhúng trước khi nạp. Commit khớp không xác
nhận toàn bộ ABI. Không thay thế thư viện đang dùng khi thử build.
