# Historical desktop evidence (not current instructions)

These checkpoints record the old environment, not the active Rice Shell workflow. Do not execute historical commands on the current desktop.

## Sequential template alias audit (2026-11-08)

Matugen input template paths are resolved once before hashing and rendering.
An alias retargeted A→B→A during the subprocess can no longer hash template A
but render/cache B. Regressions cover both a file symlink and a linked template
directory, retained alias targets and stable cache hits. A real Matugen scratch
comparison rendered the wrong-template marker before the fix and not afterward.
Missing-file validation remains Matugen's responsibility; output paths are
unchanged. All 210 tests and 24 palette cases pass without skips. This was a
host-only change in `.worktrees/sequential-template-20261108`.

## Matugen wallpaper ownership guard (2026-11-08)

A real Matugen scratch reproduction invoked a stub wallpaper setter when its
wallpaper table used `set=true` or omitted `set` (enabled by default for that
table). Rendering now rejects both before any command, output write or cache
lookup, keeping backend changes within the transaction owner. The checked-in
`set=false` configuration is unchanged. Red/green tests use an isolated HOME,
verify no setter call and preserved output sentinels; 209 tests and all 24
palette cases pass without skips. This was a sequential host-only change in
`.worktrees/sequential-wallpaper-guard-20261108`.

## Sequential Matugen cache audit (2026-11-08)

Matugen render-cache identity now includes each opened input's device, inode,
size, nanosecond mtime and ctime alongside its content hash. Rewriting image,
template or config contents A→B→A during generation, even restoring mtime, no longer
publishes intermediate output under A's reusable cache key. The regression
failed for all three input classes before the fix and passes afterward; stable
inputs still hit the cache. Key identity revision 2 leaves record schema 1
unchanged; existing entries regenerate once. All 208 tests and 24 palette cases
pass, with no skips; changes were made directly by the host in
`.worktrees/sequential-cache-20261108`.

## Sequential host audit (2026-11-08)

Native asset discovery now tolerates Noctalia CLI processes exiting between
`pgrep` and `/proc/<pid>/environ` reads, while retaining live asset selection,
permission errors and conflicting-bundle checks. A deterministic regression
failed before the fix for ENOENT/ESRCH, then passed alongside the permission-error
case. All 207 tests pass without skips, all 24 palette cases pass, and diff checks
pass. Work was done directly by the host in `.worktrees/sequential-audit-20261108`.

## Eight-agent audit follow-up (2026-11-08)

Eight GPT-6.1 Sol max agents audited independent domains, with cross-review and
host integration; the unavailable Luna model was not impersonated. See
[the audit report](rice/PARALLEL_AUDIT_2026-11-08.md) for scopes, reproduced
defects, fixes and limits. Integrated checks pass 206 tests without skips and
all 24 palette cases; temporary Qt tests cover pointer/key behavior offscreen.

## Additional bug audit (2026-11-08)

Four reproduced defects fixed: stale thumbnails after source replacement with
preserved mtime; nonempty corrupt JPEG caches announced as ready; a directory
at the cache JPEG path receiving output and a false ready notification; and
theme-event rollback restoring files without reloading Hyprland's configuration.
Thumbnail cache records now fingerprint source and validated output metadata
(device/inode/size/nanosecond mtime/ctime); legacy records regenerate once.
Source metadata is captured before rendering, sidecars publish atomically, and
failed publication emits no ready key. Warm 40-image median was 0.091s versus
0.061s baseline (+30ms); these are helper timings, not GUI frame rates.

Event rollback reloads/checks compositor configuration only after a successful
restore and only with a compositor session. Recovery errors retain the original
failure and the existing shell-restart finally path. Quiesce failures still
retain snapshots rather than restoring while native writers may be active.
Regressions were observed failing before fixes; 181 unittests pass without
skips, all 24 palette cases pass, and shell syntax/diff checks pass. The fixes
were developed in `.worktrees/bughunt-20261108`, without generated-output edits
or forced desktop failures. Existing private MIME/Micro changes are preserved.
The active Quickshell preview received only the verified thumbnail helper
change (previous helper saved at `/tmp/dotfiles-thumbs-before-20261108.sh`);
its layout and selected live checkout are unchanged. Applying the current
wallpaper returned `status=applied` for `bughunt-20261108`; Hyprland has no config
errors, Noctalia validates, and generated tracked files remain unchanged.

## Full-access follow-up (2026-11-07)

Full access resolved the earlier sandbox limits: Hyprland `reload config-only`
returns `ok` with no config errors; Noctalia config validates, mode is dark,
the eDP-1 output is 1920x1080 at 144.005 Hz, `swww-daemon.service` is active and
no user units are failed. Reapplying the current wallpaper returned JSON
`status=applied` for `dotfiles-verify-20261107`, without dirtying generated files.

Main now includes three previously preview-only source changes: Noctalia
`card_borders=false`, symlink-aware thumbnail enumeration, and the carousel's
initial selection, stable delegate geometry and selected border fixes.
The newer main palette hash fast path is retained. Focused tests cover linked
images and library roots; all 167 unittests pass with no skips, and all 24
palette cases pass against the running native shell's assets.
The candidate picker loads without QML runtime errors; the screenshot attempt
stalled in `grim` and was terminated, so visual acceptance is not inferred.
The portal app-ID registration warning remains; live links and user state are
unchanged, and only the temporary picker instance was stopped.

Native source `ade8aa6c` (VERSION 5.3.0) is published on
`noctalia-dashboard-source:dotfiles-runtime-20261107` and verified by ls-remote.
The native target rebuilt successfully; the launcher points to that build and
its matching assets. See [RESTORE.md](RESTORE.md) for prerequisites and the
portable launcher. Fresh OS installation and forced lock/suspend remain untested.
AGY Gemini 3.8 High completed the installer audit and implementation (job
`implement-mw6belih-f33e536d`). Backups now mirror HOME-relative destinations
under one per-run root, dry-runs report preview-only status, help distinguishes
script selectors, and explicit selectors take precedence over `--all` in both
behavior and reporting. Host review additionally fixed quoted HOME-prefix
matching, with an observed failing regression for spaces and literal brackets.
Rollback coverage unlinks installed destinations before restoring backups and
checks that repository sources remain unchanged; config, state and bin paths
are covered. Historical backup directories are preserved. The integrated suite
passes 171 tests with no skips and all 24 palette cases; shell syntax, selected
dry-run and diff checks pass. Backup layout and safe recovery are in RESTORE.md.
Final publication `1625e3c` was verified equal on local main and GitHub main;
a fresh HTTPS clone of that commit independently passed all 171 tests and all
24 palette cases. Independent GPT review found no remaining blocker after the
per-item dry-run correction. Existing MIME/Micro edits, runtime state, generated
outputs and active preview links remain preserved. The visual/fresh-OS/power
action limits above are reported as coverage limits, not additional completed tests.

## Verification checkpoint (2026-11-07)

Rechecking `a86a7fd` found three E2E failures: native template staging treated
`pgrep` exit 1 (no running shell) as fatal, and E2E asset discovery used host
processes. The fix falls back to installed assets only for exit 1, preserves
other lookup errors, and gives E2E tests a scratch asset catalog. The palette
matrix command adapter now preserves subprocess error causes as production does.
Regression tests were observed failing before the fix and passing afterward.
All 166 unittests and 24 dark/light palette cases pass, with no unittest skips;
shell syntax, selected Hyprland installer dry-run and diff checks pass.
Noctalia config validates; compositor IPC is unavailable in this sandbox, so no
live reload, wallpaper transition, lock/suspend or visual acceptance is claimed.
Existing main and preview symlinks, generated files and unrelated Micro/MIME
edits are preserved. README documents the patched native Noctalia prerequisite
and its current source publication gap. AGY cannot start here (localhost socket
denied); GPT-6.1 Sol agents handled independent review and the E2E fixture.

## Audit verification checkpoint (2026-11-04)

All audit source fixes are implemented and applied to the running desktop; scope and evidence are in [AUDIT_FIXES_2026-11-04.md](rice/AUDIT_FIXES_2026-11-04.md). The reviewed changes are based on `70df281`; the user requested publication to `origin/main` on 2026-11-04. Unrelated Micro edits and local Graphify data are preserved; nine generated Graphify files are untracked/ignored, retained on disk.

Live testing corrected the initial hypridle proposal: Noctalia already owns `org.freedesktop.ScreenSaver`, handles logind locking and respects D-Bus/media, systemd and Wayland inhibitors. A second idle daemon conflicts and cannot inherit Noctalia's D-Bus inhibitors. Noctalia now owns dim=180 / lock=300 / screen-off=360 / lock-and-suspend=1800 seconds, with immediate actions, brightness restore and unchanged locked deadlines. Hypridle is inactive/disabled. Super+L calls native Noctalia locking; `hooks.started` preserves startup-lock intent after IPC is ready, including shell restarts, while config reload does not lock. Both locker layout/config files are preserved. A controlled idle181/reset0 test changed brightness 76800→19200→76800; logind reports `CanSuspend=yes`. Lock/suspend themselves were not forced during the user's session.

The three utility app IDs were tested in temporary native Wayland windows: Dolphin, Ark and pavucontrol all floated. Hyprland reload has no config errors; live blur passes=1 and monitor `eDP-1` is 144.005 Hz, giving transition FPS 144. Live carousel mapped in 0.445 s, displayed the ribbon/thumbnails correctly and had no runtime errors; the test instance was closed afterward. Its cold/cached producer, deferred fallback and mouse handling also passed isolated native tests. Cached-image availability benchmark: first notification 0.149 s, total 5.503 s for 40 synthetic 3840×2160 JPEGs, warm median 0.064 s; these are not GUI frame rates.

GPU check: repeatedly opened/closed native Control Center at 144 Hz, alternating blur passes 2/1, with two warmups then three trials per setting. Median Hyprland render-engine busy ratio was 24.208% at 2 passes and 22.508% at 1 (1.700 percentage points, about7.0% relative reduction). Measurements use deduplicated DRM client counters per the [kernel accounting specification](https://docs.kernel.org/gpu/drm-usage-stats.html); this short desktop workload is not a general FPS claim. The final setting is restored to 1.

The swww service is active; an actual transient systemd unit using the configured `ExecSearchPath` resolved the local daemon and ran `awww-daemon 0.12.1 --version` successfully. Missing Hermes is skipped with `ConditionResult=no`, inactive and zero restarts. No user units are failed. `systemd-analyze verify` still warns when its executable check ignores the optional missing Hermes binary and the bare swww lookup; runtime lookup/skip checks are the authoritative evidence, not a claimed clean verifier pass. Both GTK4 normal/dark CSS import chains parse, Brave's forced-dark startup flag is removed, and its existing browser process was not restarted.

Final automated checks: 164 unittests passed, 24 palette cases passed, shell/Lua/native config and diff checks passed. The matrix fixture now supplies the empty companion imported by newer native GTK templates; this failure reproduced on the original checkout and the fix affects scratch only. `qmllint` retains eight existing dynamic PathAttribute member warnings (main baseline 30, active carousel baseline 47), with no new diagnostics. Independent Standards/Spec reviews confirmed their findings were resolved, including the final native idle/locker integration.

The isolated candidate is `.worktrees/audit-confirmed-fixes`. Active Quickshell is `.worktrees/rice-audit-agy-20261030` (existing selection, linked-library and styling changes preserved); active Noctalia is `.worktrees/perf-panel-20261029` (`card_borders=false` and runtime palette/user tests preserved). Both previews received only the relevant fixes. Backups: `/tmp/dotfiles-carousel-preview-before/` and `/tmp/dotfiles-noctalia-preview-before/config.toml`. Generated theme outputs and acknowledgment/rollback ownership remain unchanged. To roll back, selectively restore reviewed main edits and these preview backups, then reload; keep one idle/locker owner.

The initial sandbox/approval rejection was superseded by actual Full Access in the subsequent turn. All required live checks above were then run through the authorized terminal; no unresolved permission blocker remains.

## Latest verification checkpoint (2026-10-29)

Accent preview: the user selected stronger accents/depth. Worktree `.worktrees/accent-depth` (`feat/accent-depth`) changes only the carousel selected border (3 → 4 px) and adds an 8% primary-color overlay, with no new effect passes. `install.sh --no-state quickshell` installed this worktree for the next carousel launch; other components remain on main. To revert the preview, run `./install.sh --no-state quickshell` from the main checkout. Native qmllint reports 30 existing diagnostics versus 31 in the candidate (one additional outer-ID unqualified-access warning); this is not a clean lint pass. Live visual acceptance remains pending because Hyprland IPC is unavailable. The candidate is not merged or pushed.

On the working tree based on `8231b52`, `python3 -m unittest discover -s tests -q` passed all 121 tests (no skips reported), and `python3 tests/check_palette_matrix.py --no-desktop` exited successfully. These are offline checks, not visual or performance acceptance. `hyprctl configerrors` could not connect (`Couldn't set socket timeout (2)`); live compositor validation remains pending. Existing documentation and Noctalia runtime changes were preserved. Next: inspect the current theme/carousel implementation through the existing CodeGraph index, then measure a concrete bottleneck before changing behavior.

### Thumbnail performance baseline (2026-10-29)

Measured the unmodified `config/quickshell/wallpaper-switcher/generate-thumbs.sh` in a temporary HOME/cache with 40 synthetic 3840×2160 JPEG gradient images: first generation took 5.063 s; the median of five subsequent cached runs was 0.066 s. All 40 thumbnails were produced. Temporary data was removed; the desktop and actual wallpaper cache were not touched. This measures script elapsed time, not carousel frame rate or real photographic image decoding. Existing disk caching already avoids most repeat work, so replacing it is not justified by this measurement. Next investigate first-open thumbnail scheduling and image loading in the QML entry point; CodeGraph did not resolve `shell.qml`, so its results cannot establish QML behavior.

## Control Center and launcher update — 2026-11-15

Connectivity opens only the selected Wi-Fi, Bluetooth, or Hotspot menu, with no
combined tab strip. Right-click details remain available while the main toggle
is unavailable or pending. The media card centers artwork, title/artist and
transport controls; seek behavior is preserved. A new Power tab reads battery
charge/state/time from UPower and selects native Power Saver, Balanced or
Performance profiles, with confirmation feedback and unsupported-profile guards.
Launcher caches normalized desktop entries and category/zero-state results;
`tests/test_launcher_cache.py` checks search ranking, categories and command mode.

Live Quickshell reload and screenshots were checked. Isolated QML checks covered
exclusive connectivity loading, idle/active media layouts at 340×320 and 260×300,
and real power-profile changes followed by restoration to the initial profile.
These checks do not establish physical mouse/keyboard acceptance. Local rollback
copies remain in `config/quickshell/rice-shell/backups/` and are not published;
the previous Git revision can restore the reviewed source files.

Publication checks: all 410 unittests passed without skips, including updated
isolated Connectivity menu/Escape coverage and launcher cache/search coverage;
`python3 tests/validate.py` and `git diff --cached --check` passed.

## Legacy Noctalia runtime and recovery

### Noctalia legacy / khôi phục

Phiên bản Noctalia legacy dùng bản native C++23 v5.4.1 đã patch, có `theme.matugen_palette`;
gói upstream chưa patch không đủ cho pipeline này. Mã nguồn được quản lý ở
[noctalia-dashboard-source](https://github.com/blablabla0972/noctalia-dashboard-source),
còn patch, hướng dẫn build và launcher nằm trong
[noctalia-dashboard-redesign](https://github.com/blablabla0972/noctalia-dashboard-redesign)
(`README.md`, `DELIVERY.md`). Installer dotfiles chỉ tạo symlink cấu hình, không
build hoặc cài binary này; chuẩn bị binary và assets cùng revision trước khi cài.
Launcher `~/.local/bin/noctalia` phải export `NOCTALIA_ASSETS_DIR` tới thư mục assets
của bản build rồi `exec` binary với `"$@"`; thay đường dẫn home của máy cũ khi dựng lại.
Launcher Noctalia legacy `run-noctalia.sh` dùng
`worktrees/noctalia-upgrade-current/build-v5.4.1-matugen/noctalia` và
`worktrees/noctalia-upgrade-current/assets` trong `~/noctalia-dashboard-redesign`.
Buildtype là `release`, nên không có debug indicator trên top bar.
Kiểm tra bằng `noctalia config validate` trước khi bật autostart.
Revision source `0cfb9f8dde4a7b36ebde4627f2d7274450d5c755` (VERSION 5.4.1) đã được lưu trên nhánh
[`codex/noctalia-v5.4.1-current`](https://github.com/blablabla0972/noctalia-dashboard-source/tree/codex/noctalia-v5.4.1-current).
Dùng [historical recovery instructions](#legacy-noctalia-recovery-instructions) để lấy đúng source, build và chuẩn bị launcher;
các tài liệu v5.2.1/v5.3.0 trong repo redesign là lịch sử, không phải phiên bản hiện chạy.


### Legacy Noctalia recovery instructions

## Chuẩn bị runtime

Đây là cấu hình CachyOS/Arch với Hyprland backend Lua 0.56.2, Quickshell,
Matugen, ImageMagick, Node.js, Python >=3.11, fcitx5/Bamboo, các terminal và
font/icon tương ứng. Installer không cài package hệ thống. Wallpaper và GPU
phải được chọn theo máy đích; xem README trước khi cài snapshot `--all`.

Noctalia phải là bản native có patch `theme.matugen_palette`. Revision đã lưu:
[`0cfb9f8dde4a7b36ebde4627f2d7274450d5c755`](https://github.com/blablabla0972/noctalia-dashboard-source/commit/0cfb9f8dde4a7b36ebde4627f2d7274450d5c755),
trên nhánh `codex/noctalia-v5.4.1-current`, VERSION 5.4.1.
Theo [PACKAGING.md của revision này](https://github.com/blablabla0972/noctalia-dashboard-source/blob/0cfb9f8dde4a7b36ebde4627f2d7274450d5c755/PACKAGING.md),
cần C++23, Meson >=1.1, Ninja và các development dependencies của shell.
Cài cả `nlohmann-json` và `stb` trên Arch/CachyOS: source cần
`nlohmann/json.hpp`, `stb/stb_image_resize2.h`, `stb/stb_image_write.h`.
Máy hiện tại cung cấp chúng qua `~/noctalia-dashboard-redesign/build-deps`;
thư mục này không nằm trong clone source, nên đừng sao chép các đường dẫn
`-I/home/admin/...` hay file `.pc` có prefix tuyệt đối sang máy mới.

```sh
git clone --branch codex/noctalia-v5.4.1-current \
  https://github.com/blablabla0972/noctalia-dashboard-source.git \
  "$HOME/Projects/noctalia-runtime"
cd "$HOME/Projects/noctalia-runtime"
git checkout --detach 0cfb9f8dde4a7b36ebde4627f2d7274450d5c755
meson setup build --buildtype=release --wrap-mode=nofallback \
  -Db_ndebug=if-release -Dtests=disabled
meson compile -C build noctalia -j4
```

Nếu setup báo thiếu dependency, cài development package tương ứng trước khi
tiếp tục. Không thay bản system trong `/usr/bin`; tạo launcher user portable:

```sh
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/noctalia" <<'SH'
#!/bin/sh
runtime="$HOME/Projects/noctalia-runtime"
export NOCTALIA_ASSETS_DIR="$runtime/assets"
exec "$runtime/build/noctalia" "$@"
SH
chmod +x "$HOME/.local/bin/noctalia"
export PATH="$HOME/.local/bin:$PATH"
noctalia --version
```

## Cài dotfiles

```sh
git clone https://github.com/blablabla0972/dotfiles.git "$HOME/Projects/dotfiles"
cd "$HOME/Projects/dotfiles"
./install.sh --dry-run --no-state
./install.sh --no-state
noctalia config validate
```

`--no-state` giữ session/lock settings hiện có. Cài riêng `noctalia` không có
cờ đó chỉ khi muốn lấy state của snapshot. Các file bị thay được backup trong
`~/.config/backups/`; giữ backup cho tới khi desktop mới được kiểm tra.
Backup mới giữ nguyên đường dẫn tương đối trong HOME: ví dụ
`dotfiles-<timestamp>-<id>/.config/kitty`, `.local/bin/<script>` hoặc
`.local/state/noctalia/settings.toml`; các backup cũ không bị chuyển đổi.
Khi khôi phục, kiểm tra đúng bản backup và đường dẫn đích, bỏ riêng symlink do
installer tạo ở đích đó rồi chuyển mục backup về vị trí ban đầu. Không copy
đệ quy lên các symlink còn trỏ vào repo, vì thao tác đó có thể sửa source thay
vì khôi phục file riêng của máy.
Pipeline gọi tên tương thích `swww`/`swww-daemon`. Nếu máy mới cài `awww`,
chuẩn bị alias executable mà không ghi đè command sẵn có:

```sh
command -v swww >/dev/null || ln -s "$(command -v awww)" "$HOME/.local/bin/swww"
command -v swww-daemon >/dev/null || ln -s "$(command -v awww-daemon)" "$HOME/.local/bin/swww-daemon"
```

Mặc định installer không chọn snapshot systemd; trên máy mới, xem trước các
unit trước khi cài:

```sh
./install.sh --dry-run --no-state systemd
./install.sh --no-state systemd
```

Không bật Hermes hoặc các unit snapshot khác nếu chưa chuẩn bị runtime của chúng.
Chuẩn bị wallpaper thật trước khi đăng nhập. Sau đó đăng nhập vào phiên Hyprland
đã cấu hình; autostart sẽ mở Noctalia nếu chưa chạy và giữ chính sách khóa khi
khởi động hiện có. Đảm bảo wallpaper daemon cũng đang chạy trong phiên này,
rồi bật riêng wallpaper daemon và kiểm tra IPC trước khi chạy owner giao dịch:

```sh
systemctl --user daemon-reload
systemctl --user enable --now swww-daemon.service
noctalia msg status
hyprctl configerrors
python3 ~/.config/hypr/scripts/generate-theme.py --apply-wallpaper /path/to/wallpaper.jpg
hyprctl reload config-only
hyprctl configerrors
```

Các lệnh IPC và apply chỉ chạy trong phiên desktop sau khi compositor, Noctalia
và wallpaper daemon sẵn sàng. Không khởi động thêm shell hoặc hypridle song song.
Tài liệu build v5.2.1 trong repo redesign là lịch sử, không phải pin hiện tại.

## Bằng chứng và giới hạn

Ngày 2026-11-07: source đã được đẩy và xác nhận bằng `git ls-remote`; build
native trên máy hiện tại thành công. Setup không dùng bundle cục bộ đã tái hiện
lỗi thiếu `nlohmann_json`, vì vậy các dependency trên là bắt buộc, không phải
đã được installer cung cấp. Chưa thử cài lại trên một hệ điều hành sạch.
Áp lại wallpaper hiện tại đã nhận JSON `status=applied`, Noctalia config hợp lệ,
Hyprland reload không báo lỗi và không có user unit failed. Không ép khóa hoặc
suspend trong phiên làm việc để kiểm tra.

Cú pháp build đối chiếu với [Meson Running Meson](https://mesonbuild.com/Running-Meson.html).

## Archived COD-29 standalone strip

The active entry is rice-shell/shell.qml, which creates TopEdgeWorkspaceStrip per screen. The wrapper below had no observed in-repo, service, keybind or external script callers. It was a direct-launch diagnostic entry; restore it at its original path from the baseline if needed. This is not a replacement for the active strip and must not be launched alongside it.

Original path: config/quickshell/rice-shell/modules/cod29/standalone_strip.qml

```qml
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

ShellRoot {
    id: root

    Variants {
        model: Quickshell.screens

        delegate: Component {
            TopEdgeWorkspaceStrip {
                required property var modelData
                targetScreen: modelData
            }
        }
    }
}
```

Kitty defaults were retired in the cleanup candidate. Original config/kitty files and Matugen template remain recoverable from baseline 4cf1d390 and the isolated before snapshot; terminal detection/launch compatibility remains.
