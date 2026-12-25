#!/usr/bin/env bash
# =============================================================================
# Dotfiles installer — tạo symlink từ repo về ~/.config và ~/.local/bin
# Cách dùng:
#   ./install.sh           # cài các cấu hình desktop live mặc định
#   ./install.sh --all     # cài toàn bộ (gồm cả systemd và snapshot máy)
#   ./install.sh hypr btop # chỉ cài các mục được chọn
#   ./install.sh --dry-run # xem trước, chưa thay đổi thật
# =============================================================================
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CONFIG_SRC="$REPO/config"
ROOT_SRC="$REPO/root"
STATE_SRC="$REPO/state"
BIN_SRC="$REPO/bin"

TARGET="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_TARGET="${XDG_STATE_HOME:-$HOME/.local/state}"
[[ "$TARGET" == /* ]] || TARGET="$HOME/.config"
[[ "$STATE_TARGET" == /* ]] || STATE_TARGET="$HOME/.local/state"
BIN_TARGET="$HOME/.local/bin"
BACKEND_TARGET="$HOME/.local/lib/rice-shell/rust-backends"

# Core live desktop targets (mặc định chỉ cài những mục này để đảm bảo tính an toàn & khả chuyển)
CORE_CONFIGS=(hypr quickshell matugen rice alacritty gtk-3.0 gtk-4.0 qt5ct qt6ct btop micro starship.toml
              fcitx5 uwsm xkb satty menus)
CORE_ROOTS=(kdeglobals brave-origin-flags.conf mimeapps.list)
CORE_STATES=()

DRY_RUN=0
INSTALL_ALL=0
INSTALL_STATE=1
ONLY=()
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --all)     INSTALL_ALL=1 ;;
        --no-state) INSTALL_STATE=0 ;;
        -h|--help)
            echo "Cách dùng: $0 [--dry-run] [--all] [--no-state] [mục1 mục2 ...]"
            echo "  Mặc định: Chỉ cài các cấu hình desktop live (${CORE_CONFIGS[*]} ${CORE_ROOTS[*]})."
            echo "  --all:    Cài toàn bộ cấu hình, bao gồm cả systemd và cấu hình riêng máy (snapshot)."
            echo "  --dry-run: Chỉ in thao tác dự kiến, không thay đổi file."
            echo "  --no-state: Giữ nguyên state hiện tại, kể cả khi chọn --all."
            echo "  Mục chọn: Tên component (config/, root/, state/), script trong bin/, hoặc rust-backends."
            exit 0
            ;;
        *) ONLY+=("$arg") ;;
    esac
done

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RED='\033[0;31m'; NC='\033[0m'
info()   { echo -e "${CYAN}[INFO]${NC} $1"; }
ok()     { echo -e "${GREEN}[OK]${NC} $1"; }
backup() { echo -e "${YELLOW}[BACKUP]${NC} $1"; }
warn()   { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()    { echo -e "${RED}[ERROR]${NC} $1" >&2; }

run() { if [ "$DRY_RUN" -eq 1 ]; then echo "DRY: $*"; else "$@"; fi; }

# Lazy creation of unique backup directory in current shell (tránh subshell làm mất biến)
ACTUAL_BACKUP_DIR=""
ensure_backup_dir() {
    if [ -z "$ACTUAL_BACKUP_DIR" ]; then
        local timestamp
        printf -v timestamp '%(%Y%m%d-%H%M%S)T' -1
        if [ "$DRY_RUN" -eq 1 ]; then
            ACTUAL_BACKUP_DIR="$TARGET/backups/dotfiles-$timestamp-dryrun"
        else
            mkdir -p "$TARGET/backups"
            ACTUAL_BACKUP_DIR="$(mktemp -d "$TARGET/backups/dotfiles-$timestamp-XXXXXX")"
        fi
    fi
}

# Undo only links created by this run. Never overwrite a concurrent replacement.
declare -a linked=() sources=() backups=()
declare -a backend_installed=() backend_inodes=()
BACKEND_STAGE=""
BACKEND_BACKUP=""
rollback_links() {
    local i dst saved
    for (( i=${#linked[@]}-1; i>=0; i-- )); do
        dst=${linked[i]}
        saved=${backups[i]}
        if [[ -L "$dst" && $(readlink -- "$dst") == "${sources[i]}" ]]; then
            rm -- "$dst" || err "Không gỡ được liên kết: $dst"
        fi
        if [[ -n "$saved" && ( -e "$saved" || -L "$saved" ) ]]; then
            if ! mv -nT -- "$saved" "$dst" || [[ -e "$saved" || -L "$saved" ]]; then
                err "Không khôi phục được $dst; giữ backup: $saved"
            fi
        fi
    done
}
rollback_backends() {
    local i name dst saved
    for (( i=${#backend_installed[@]}-1; i>=0; i-- )); do
        name=${backend_installed[i]}
        dst="$BACKEND_TARGET/$name"
        [[ $(stat -c '%d:%i' -- "$dst" 2>/dev/null) == "${backend_inodes[i]}" ]] || continue
        saved="$BACKEND_BACKUP/$name"
        if [[ -e "$saved" || -L "$saved" ]]; then
            cp -aT -- "$saved" "$BACKEND_STAGE/$name" &&
                mv -fT -- "$BACKEND_STAGE/$name" "$dst" || err "Không khôi phục được $dst; giữ backup: $saved"
        else
            rm -- "$dst" || err "Không gỡ được backend: $dst"
        fi
    done
}
finish_install() {
    local status=$?
    if (( status != 0 && ! DRY_RUN )); then
        rollback_backends
        rollback_links
    fi
    if [[ -n "$BACKEND_STAGE" ]]; then rm -rf -- "$BACKEND_STAGE"; fi
    return "$status"
}
trap finish_install EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# --- symlink một mục -------------------------------------------------------
link() {
    local src="$1" dst="$2"
    local saved=""

    # Bỏ qua cùng file, kể cả khi thư mục cha là symlink
    if [ "$src" -ef "$dst" ]; then
        ok "đã link sẵn: $dst"
        return
    fi

    # Nếu target đã tồn tại thì backup trước khi ghi đè
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        if [ -d "$dst" ] && [ ! -L "$dst" ]; then
            local destination_dir repository_dir
            destination_dir="$(realpath -- "$dst")"
            repository_dir="$(realpath -- "$REPO")"
            if [[ "$repository_dir/" == "$destination_dir/"* ]]; then
                err "Không thể thay thế thư mục chứa repo: $dst"
                return 1
            fi
        fi
        ensure_backup_dir
        local bdir="$ACTUAL_BACKUP_DIR"
        local rel_dst
        if [[ "$dst" == "$HOME/"* ]]; then
            rel_dst="${dst#"$HOME"/}"
        else
            rel_dst="${dst#/}"
        fi
        local bdst="$bdir/$rel_dst"
        run mkdir -p "${bdst%/*}"
        backup "$dst → $bdst"
        if [ -e "$bdst" ] || [ -L "$bdst" ]; then
            bdst="$(mktemp -u "${bdst}-XXXXXX")"
        fi
        saved="$bdst"
    fi

    linked+=("$dst")
    backups+=("$saved")
    sources+=("")
    if [[ -n "$saved" ]]; then run mv -T "$dst" "$saved"; fi
    run mkdir -p "${dst%/*}"
    run ln -sT "$src" "$dst"
    sources[-1]="$src"
    if [ "$DRY_RUN" -eq 1 ]; then
        info "DRY: link dự kiến: $dst → $src"
    else
        ok "linked: $dst → $src"
    fi
}

# --- kiểm tra tham số ONLY ------------------------------------------------
is_valid_target() {
    local target="$1"
    case "$target" in
        ''|.*|*/*) return 1 ;;
    esac
    [ -e "$CONFIG_SRC/$target" ] && return 0
    [ -e "$ROOT_SRC/$target" ] && return 0
    [ -e "$STATE_SRC/$target" ] && return 0
    [ -e "$BIN_SRC/$target" ] && return 0
    [[ "$target" == rust-backends && -f "$REPO/rust/Cargo.toml" ]] && return 0
    return 1
}

should_build_backends() {
    local target
    [ -f "$REPO/rust/Cargo.toml" ] || return 1
    [ "${RICE_BUILD_RUST_BACKENDS:-1}" != 0 ] || return 1
    [ "${#ONLY[@]}" -eq 0 ] && return 0
    for target in "${ONLY[@]}"; do
        case "$target" in
            rust-backends|hypr|quickshell|rice|systemd) return 0 ;;
        esac
    done
    return 1
}

build_rust_backends() {
    local target_dir="${CARGO_TARGET_DIR:-$REPO/rust/target}"
    [[ "$target_dir" == /* ]] || target_dir="$REPO/rust/$target_dir"
    local target="$target_dir/release"
    local -a wrapped=(rice-telemetry rice-clipboard rice-launcher rice-hotspot rice-theme)
    local name wrapper binary help
    if [ "$DRY_RUN" -eq 1 ]; then
        info "DRY: (cd $REPO/rust && cargo build --locked --release)"
        info "DRY: cài Rust backends vào $BACKEND_TARGET"
        return 0
    fi

    info "Đang build Rust backends (release)..."
    (cd "$REPO/rust" && CARGO_TARGET_DIR="$target_dir" cargo build --locked --release)

    for name in "${wrapped[@]}" rice-desktop; do
        binary="$target/$name"
        [[ -f "$binary" && -s "$binary" && -x "$binary" ]] || { err "Thiếu binary sau build: $binary"; return 1; }
    done
    if [[ -L "$BACKEND_TARGET" ]]; then
        err "Từ chối ghi qua liên kết: $BACKEND_TARGET"
        return 1
    fi
    mkdir -p "$BACKEND_TARGET"
    BACKEND_STAGE="$(mktemp -d "$BACKEND_TARGET/.staging-XXXXXX")"
    install -m755 "$target/rice-desktop" "$BACKEND_STAGE/rice-desktop"
    for wrapper in rice-backend-wrapper rice-theme-wrapper; do
        install -m755 "$REPO/rust/bin/$wrapper" "$BACKEND_STAGE/$wrapper"
    done
    for name in "${wrapped[@]}"; do
        install -m755 "$target/$name" "$BACKEND_STAGE/$name.bin"
        wrapper=rice-backend-wrapper
        [[ "$name" != rice-theme ]] || wrapper=rice-theme-wrapper
        ln -s -- "$wrapper" "$BACKEND_STAGE/$name"
    done
    if ! help=$(timeout 5 "$BACKEND_STAGE/rice-desktop" --help) || [[ "$help" != *'session-capture'* ]]; then
        err "rice-desktop không qua kiểm tra --help"
        return 1
    fi
    for name in rice-clipboard rice-theme; do
        timeout 5 "$BACKEND_STAGE/$name.bin" --help >/dev/null
    done
    timeout 5 "$BACKEND_STAGE/rice-telemetry.bin" --processes >/dev/null
    timeout 5 "$BACKEND_STAGE/rice-launcher.bin" </dev/null >/dev/null
    timeout 5 dbus-run-session -- sh -c 'DBUS_SYSTEM_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS exec "$1"' \
        sh "$BACKEND_STAGE/rice-hotspot.bin" </dev/null >/dev/null
}

publish_rust_backends() {
    [[ -n "$BACKEND_STAGE" ]] || return 0
    local src name dst lock inode backup_root="$STATE_TARGET/rice-backups"
    exec {lock}<"$BACKEND_TARGET"
    flock "$lock"
    for src in "$BACKEND_STAGE"/*; do
        dst="$BACKEND_TARGET/${src##*/}"
        if [[ -d "$dst" && ! -L "$dst" ]]; then
            err "Từ chối thay thư mục backend: $dst"
            return 1
        fi
        if [[ ! -e "$dst" && ! -L "$dst" ]]; then continue; fi
        if [[ -z "$BACKEND_BACKUP" ]]; then
            mkdir -p "$backup_root"
            BACKEND_BACKUP="$(mktemp -d "$backup_root/rust-backends-$(date +%Y%m%d-%H%M%S)-XXXXXX")"
        fi
        cp -aT -- "$dst" "$BACKEND_BACKUP/${src##*/}"
    done
    for src in "$BACKEND_STAGE"/*; do
        name=${src##*/}
        inode=$(stat -c '%d:%i' -- "$src")
        backend_installed+=("$name")
        backend_inodes+=("$inode")
        mv -fT -- "$src" "$BACKEND_TARGET/$name"
    done
    ok "Đã cài Rust backends vào $BACKEND_TARGET"
    if [[ -n "$BACKEND_BACKUP" ]]; then backup "$BACKEND_BACKUP"; fi
}

if [ "${#ONLY[@]}" -gt 0 ]; then
    invalid_targets=()
    for o in "${ONLY[@]}"; do
        if ! is_valid_target "$o"; then
            invalid_targets+=("$o")
        fi
    done
    if [ "${#invalid_targets[@]}" -gt 0 ]; then
        err "Mục cài không hợp lệ: ${invalid_targets[*]}"
        echo "Các mục hợp lệ có thể chọn:" >&2
        for d in "$CONFIG_SRC"/* "$ROOT_SRC"/* "$STATE_SRC"/* "$BIN_SRC"/*; do
            [ -e "$d" ] && echo "  - ${d##*/}" >&2
        done
        exit 1
    fi
fi

should_install() {
    local category="$1" # config, root, state, bin
    local name="$2"
    if [ "$category" = "state" ] && [ "$INSTALL_STATE" -eq 0 ]; then return 1; fi

    # Nếu người dùng chỉ định cụ thể mục cần cài
    if [ "${#ONLY[@]}" -gt 0 ]; then
        for o in "${ONLY[@]}"; do
            [ "$o" = "$name" ] && return 0
        done
        return 1
    fi

    # Nếu chọn --all thì cài toàn bộ
    [ "$INSTALL_ALL" -eq 1 ] && return 0

    # Mặc định: Chỉ cài các thành phần Core Live Desktop
    case "$category" in
        bin) return 0 ;; # Toàn bộ script tiện ích máy bàn
        config)
            for c in "${CORE_CONFIGS[@]}"; do [ "$c" = "$name" ] && return 0; done
            return 1
            ;;
        root)
            for r in "${CORE_ROOTS[@]}"; do [ "$r" = "$name" ] && return 0; done
            return 1
            ;;
        state)
            for s in "${CORE_STATES[@]}"; do [ "$s" = "$name" ] && return 0; done
            return 1
            ;;
    esac
    return 1
}

# --- main ------------------------------------------------------------------
info "Repo: $REPO"
info "Target: $TARGET"
if [ "${#ONLY[@]}" -gt 0 ]; then
    info "Chế độ: Chọn lọc (${ONLY[*]})"
elif [ "$INSTALL_ALL" -eq 1 ]; then
    info "Chế độ: Toàn bộ (bao gồm cả systemd và snapshot máy)"
else
    info "Chế độ: Desktop Live mặc định (chạy './install.sh --all' nếu muốn liên kết cả systemd/snapshot)"
fi
[ "$DRY_RUN" -eq 1 ] && info "(dry-run — chưa thay đổi gì)"
echo

# Do not traverse a previous checkout installed with --all when linking child units.
if should_install config hypr && ! should_install config systemd; then
    for parent in systemd systemd/user systemd/user/{graphical-session.target.wants,hypridle.service.d,wayland-wm@hyprland.desktop.service.d,xdg-document-portal.service.d}; do
        if [[ -L "$TARGET/$parent" && ! "$TARGET/$parent" -ef "$CONFIG_SRC/$parent" ]]; then
            err "Từ chối ghi qua liên kết ngoài checkout: $TARGET/$parent"
            exit 1
        fi
    done
fi
if should_build_backends; then
    build_rust_backends
fi
run mkdir -p "$TARGET"

# 1) Các mục trong config/ → ~/.config/<tên>
if [ -d "$CONFIG_SRC" ]; then
    for src in "$CONFIG_SRC"/*; do
        [ -e "$src" ] || continue
        name="${src##*/}"
        should_install "config" "$name" || continue
        link "${src%/}" "$TARGET/$name"
    done
fi

# 2) Các file lẻ trong root/ → ~/.config/<tên-file>
if [ -d "$ROOT_SRC" ]; then
    for src in "$ROOT_SRC"/*; do
        [ -e "$src" ] || continue
        name="${src##*/}"
        should_install "root" "$name" || continue
        link "$src" "$TARGET/$name"
    done
fi

# 3) File state → ~/.local/state/<tên-app>/<file>
if [ -d "$STATE_SRC" ]; then
    for app_src in "$STATE_SRC"/*/; do
        [ -d "$app_src" ] || continue
        app="${app_src%/}"
        app="${app##*/}"
        should_install "state" "$app" || continue
        for src in "$app_src"*; do
            [ -e "$src" ] || continue
            link "$src" "$STATE_TARGET/$app/${src##*/}"
        done
    done
fi

# 4) Desktop scripts → ~/.local/bin/<tên-script>
if [ -d "$BIN_SRC" ]; then
    run mkdir -p "$BIN_TARGET"
    for src in "$BIN_SRC"/*; do
        [ -e "$src" ] || continue
        name="${src##*/}"
        should_install "bin" "$name" || continue
        link "$src" "$BIN_TARGET/$name"
    done
fi

# 5) Cài riêng các dịch vụ Rice cùng Hyprland.
reload_user_units=0
rice_units="$CONFIG_SRC/systemd/user"
if should_install "config" "hypr"; then
    for unit in rice-shell.service rice-shell-safe.service rice-desktop.service rice-profile.service swww-daemon.service \
        graphical-session.target.wants/{rice-shell,swww-daemon,hyprpolkitagent,hypridle}.service \
        hypridle.service.d/rice-session.conf \
        wayland-wm@hyprland.desktop.service.d/rice-session-restore.conf \
        xdg-document-portal.service.d/90-restart-on-failure.conf; do
        [ -e "$rice_units/$unit" ] || continue
        link "$rice_units/$unit" "$TARGET/systemd/user/$unit"
        reload_user_units=1
    done
fi
publish_rust_backends
if [ -d "$BIN_SRC" ]; then
    # Dọn các symlink mồ côi trong ~/.local/bin từng trỏ vào repo bin/ nhưng file nguồn đã bị xóa
    if [ -d "$BIN_TARGET" ]; then
        for dst in "$BIN_TARGET"/*; do
            [ -e "$dst" ] || [ -L "$dst" ] || continue
            if [ "${#ONLY[@]}" -gt 0 ]; then
                name="${dst##*/}"
                [ -e "$BIN_SRC/$name" ] && should_install "bin" "$name" || continue
            fi
            if [ -L "$dst" ]; then
                target_path="$(readlink "$dst" 2>/dev/null || true)"
                if [[ "$target_path" == "$BIN_SRC/"* ]] && [ ! -e "$dst" ]; then
                    if [ "$DRY_RUN" -eq 1 ]; then
                        info "DRY: rm -f $dst (symlink mồ côi)"
                    else
                        rm -f "$dst"
                        warn "Đã dọn symlink mồ côi: $dst"
                    fi
                fi
            fi
        done
    fi
fi

if [ "$DRY_RUN" -eq 0 ] && { [ "$reload_user_units" -eq 1 ] || should_install "config" "systemd"; }; then
    if [ -d "${XDG_RUNTIME_DIR:-/run/user/$UID}/systemd" ] && command -v systemctl >/dev/null 2>&1; then
        if systemctl --user daemon-reload; then
            info "Đã reload systemd user daemon."
        else
            warn "Không nạp được các unit mới. Thử lại: systemctl --user daemon-reload"
        fi
    fi
fi

echo
if [ "$DRY_RUN" -eq 1 ]; then
    if [ -n "$ACTUAL_BACKUP_DIR" ]; then
        ok "Xem trước hoàn tất (preview only). Thư mục backup dự kiến: $ACTUAL_BACKUP_DIR"
    else
        ok "Xem trước hoàn tất (preview only). Không có thay đổi nào được thực hiện."
    fi
else
    if [ -n "$ACTUAL_BACKUP_DIR" ] && [ -d "$ACTUAL_BACKUP_DIR" ]; then
        ok "Xong. Backup nằm trong: $ACTUAL_BACKUP_DIR"
    else
        ok "Xong. Tất cả symlink đã được đồng bộ."
    fi
fi
echo
info "Các symlink KHÔNG hoạt động trên máy khác cần tạo lại thủ công:"
info "  $TARGET/hypr/current_wallpaper → ảnh trong ~/Ảnh/Wallpaper"
info "  $TARGET/hypr/gpu/{intel,nvidia} → /dev/dri/by-path/..."
