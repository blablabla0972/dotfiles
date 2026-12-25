# Rust migration map

Workspace: `/home/admin/Projects/dotfiles-live` with evidence in `/home/admin/.t3/scratch/rice-live-phase0-20261220`
Audit resumed on 2026-12-22. The four native binaries are present in the live checkout and installed runtime. The published live configuration is `main` at the final commit recorded on GitHub.

## Scope

| Wave | Unit | Source | State | Baseline | Main risks |
| --- | --- | --- | --- | --- | --- |
| 1 | telemetry | `config/quickshell/rice-shell/dashboard/telemetry.py` | native binary verified privately | watch-summary 3.65 MiB PSS, 11.96 MiB SwapPSS, 0.0167% CPU over 60 s. `--processes` median 29.420 ms, P95 31.561 ms over 12 cold runs | `/proc` parsing, numeric rounding, platform and D-Bus power snapshots, signal and cadence behavior |
| 2 | clipboard | `config/quickshell/clipboard-history/clipboard.py` | native binary verified privately | live capture-watch parent plus watcher 0.705 MiB PSS, 9.777 MiB SwapPSS. `capture-store` median 46.609 ms, P95 54.276 ms. `list` median 43.939 ms, P95 45.581 ms | Unix socket handshake, fcntl locks, wl-paste callback token, cliphist wire format and pause persistence |
| 3 | universal search | `config/quickshell/rice-shell/launcher/universal_search.py` plus imported `local_file_policy.py` | native binary verified privately | lock-state median 39.631 ms, P95 47.774 ms. stream median 49.448 ms, P95 61.158 ms. quick-look median 41.130 ms, P95 44.086 ms. Warm stream median 5.287 ms | path identity and revalidation, Vietnamese normalization, sensitive regexes, fd/plocate limits, archive/media previews, optional Gio application lookup |
| 4 | hotspot | `config/quickshell/rice-shell/services/hotspot_backend.py` | native binary privately parity-tested and installed after explicit cutover approval | live 0.468 MiB PSS, 17.285 MiB SwapPSS, 0% CPU over 10 s. `worth-it` says only a larger port, with a 1.30x ceiling in the synthetic pure-function workload | GLib Gio D-Bus to zbus, NetworkManager variants and signals, permissions, owner changes, activation confirmation, 150 ms coalescing, radio and station edge cases |

## Phase 0 evidence

- `rust-anything doctor` reports version 6.3.0 and all required checks green. Optional language runtimes are irrelevant.
- Smoke baseline ran 60 tests with 2 skips and no failures.
- Focused baseline ran 122 tests with 5 skips and no failures across the eight requested files. The clipboard, launcher clipboard, launcher files, quicklook, session privacy, and media files had no failures. Existing skips remain dependency-gated.
- `rust-anything analyze --whole-app` found four units, 2 ready and 2 caution, with `gi` as an unknown dependency. The launcher imports `local_file_policy.py`, which remains part of its compatibility surface.
- `rust-anything worth-it` classified telemetry, clipboard, and launcher subprocess workloads as `keep-the-original` because child-process waits dominate. Hotspot synthetic pure-function work returned `only-a-larger-port` with a 1.30x ceiling. These results support long-lived Rust workers and batching, not a one-function PyO3 bridge.

## Out of scope

The QML and Hyprland implementation remain out of scope except for the seven approved QML Process call sites and the single Hyprland clipboard autostart command authorized during live cutover. The 15 QML JavaScript pragma libraries, `generate-theme.py`, `session-restore.py`, `src/cod29`, `config/quickshell/rice-shell/settings`, and unrelated modified or generated files remain untouched.

## Verification evidence

- Cargo release profile is stripped symbols, thin LTO, `opt-level = "s"`, one codegen unit, and `CARGO_BUILD_JOBS=4`. Release sizes are telemetry 528,280 bytes, clipboard 506,608 bytes, launcher 2,275,240 bytes, and hotspot 3,667,856 bytes.
- `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace --all-targets`, and release build pass in `rust/`.
- `python3 tests/run_tests.py smoke` passes 60 tests with 2 skips. The focused substitute harness passes 122 tests with 5 skips in both Python fallback and native substitution modes.
- Private deterministic replay passes telemetry 6/6, clipboard 239/239, launcher 14/14, and hotspot NetworkManager parity 46/46. Private fixture PSS changes are telemetry 21.29 to 2.17 MiB, clipboard 11.78 to 0.88 MiB, and launcher 12.26 to 2.79 MiB. SwapPSS is 0 in the private fixture for both sides.
- Cold-start median/P95 in milliseconds over 10 runs are telemetry `32.12/34.92` to `8.55/8.80`, clipboard capture-store `72.83/78.81` to `23.24/24.41`, clipboard list `46.03/51.80` to `2.06/2.39`, launcher lock-state `44.32/46.14` to `2.56/2.83`, and launcher quick-look `42.85/43.65` to `2.40/2.53`.

The repository-wide ledger is clear because the user-approved waiver, attestation, and evidence-backed binding records remain in place. Those decisions do not substitute for native unit gates. App replay was refreshed to 319 deterministic cases with explicit normalizers for numeric telemetry, process lists and uptime; the front door passes 319/319 with zero fallbacks.

## Strict verification

Verified in a clean clone of `4826aeb`. Stock rust-anything 6.3.0 replays the reference and the locked Rust releases. Its `gate` rejects `kind: "standalone"` on all four `rust-anything/bridge@1` manifests. The separate standalone build at `266387063a4681b14ee30afc45a4e66916e29ea3` accepts that schema. Both tools report version 6.3.0.

| Unit | Stock app replay, locked Rust | Standalone gate |
| --- | --- | --- |
| Telemetry | 319/319 | PASS |
| Clipboard | 239/239 | PASS |
| Universal search | 14/14 | PASS |
| Hotspot | 3/3 | PASS |

Each standalone gate builds its own release and checks formatting, clippy, tests, unsafe use and recorded behavior. The tool warns about per-crate lockfiles. Cargo uses the committed workspace `rust/Cargo.lock` and `--locked` succeeds. The standalone result covers recorded CLI cases only. The tool reports function-level comparison and fresh inputs as unknown. The existing waiver and attestation ledger is unchanged.

Run in a disposable clone because recording and gate commands write reports. Keep stock `rust-anything` on PATH and set `RUST_ANYTHING` to the absolute path of the standalone gate executable. The latter is a local extension of [upstream](https://github.com/erkamyaman/rust-anything) at `89a2e48ea31c517938e549da7e54c1bda4f5aa6b`. The tested executable has SHA-256 `edf4056f45c7ca1bfd5b5330a3f90f3c52497ffaf1cfd3588974e26de0901a20`.

```sh
python3 -B rust/check-native.py
cargo build --locked --manifest-path rust/app/Cargo.toml
rust-anything app replay . --build rust/app/target/debug/rice-backends
rust-anything obligations . --check --json
```

The runner accepts individual crate names `telemetry`, `clipboard`, `launcher`, `hotspot`. Use it for clipboard and hotspot to keep the live watcher and system bus isolated. Clipboard and launcher re-record in local `proof` directories and check every digest against the committed baseline. Hotspot uses a private NetworkManager fixture on a temporary D-Bus socket. Dependencies include cliphist, Python D-Bus and GLib bindings, dbus-daemon, and the Rust toolchain. The installed Clipboard and Launcher binaries differ bytewise from the fresh build. Both sets passed all 575 cases. No live executable was replaced.

## Live cutover receipt

- Installed stripped binaries and wrappers in `/home/admin/.local/lib/rice-shell/rust-backends/`. The wrapper defaults to native Rust and honors `RICE_RUST_BACKENDS=0` for immediate Python fallback.
- Updated the existing live Process invocations for telemetry, clipboard, launcher, session privacy and hotspot, plus the Hyprland `capture-watch` autostart command. Original Python files remain in place.
- Backup roots are `/home/admin/.local/state/rice-backups/rust-backends-20261221T101437Z` and `/home/admin/.local/state/rice-backups/rust-qml-cutover-20261221T101752Z`.
- `rice-shell.service` was restarted once after explicit cutover approval and returned `status=ok`. Existing telemetry and hotspot children are native Rust. The pre-existing Python capture watcher was replaced by the transient `rice-clipboard-rust.service`, which is active under the user manager. The Hyprland autostart command starts the Rust watcher on the next login.
- The clipboard watcher now runs in the transient `rice-clipboard-rust.service` cgroup. Capture remains paused. SIGTERM and SIGINT cleanup removes the Unix socket and reaps the `wl-paste` child.
- The installed release hashes match `rust/target/release`. The clipboard binary was rebuilt after the signal-cleanup fix and backed up before installation.

## Post-cutover verification

- Cargo `fmt`, `clippy --workspace --all-targets -- -D warnings`, workspace tests, and release build all returned zero. The release hashes match the installed `.bin` files.
- `python3 tests/run_tests.py smoke` returned zero with 60 tests and 2 skips. The eight requested focused files and `test_autostart_ownership.py` all returned zero after making the QML Process selection fixture-safe.
- `/usr/lib/qt6/bin/qmllint` with the installed Quickshell import path returned zero for all changed QML files. The unqualified system `qmllint` command is the Qt 5 wrapper and returned 255 without diagnostics.
- `rust-anything obligations . --check --json` has no uncovered cases, families, wildcards or unregistered fallbacks; the ledger contains 386 approved waivers and 6 approved attestations. App replay passes 319/319 with fallback rate 0%. Native standalone unit gates pass as recorded above, and historical PyO3 receipts remain separate from production binaries.
- `rice-shell.service` is active, IPC reports `ok`, Hyprland reports no config errors, and no target Python daemon is resident.

## 2026-12-22 desktop audit

- Live native processes are telemetry, hotspot and clipboard only. Persistent PSS / SwapPSS are telemetry `0.479 / 0.465 MiB`, hotspot `2.488 / 0.492 MiB`, clipboard `0.582 / 0 MiB`, with zero measured CPU over 10 seconds and wakeup proxies of 4, 2 and 0.
- Twenty-run cold-start medians for Rust versus Python are telemetry `7.131 / 29.944 ms`, clipboard status `1.362 / 42.730 ms`, launcher lock-state `3.937 / 45.965 ms`, and hotspot status `92.968 / 195.811 ms`. Sampled peak PSS is Rust `1.266 / 0.438 / 2.469 / 2.003 MiB` and Python `8.309 / 11.845 / 12.745 / 25.445 MiB` in the same workload order. SwapPSS was zero in these isolated cold starts.
- `rust-anything 6.3.0` documents `app record` and `app replay` as the whole-program workflow for standalone rewrites. The standalone extension and stock CLI results are separated above. Independent one-case app replays pass telemetry, clipboard, launcher and hotspot with `1/1` each.

## Desktop service

Build the locked Rust workspace and install the backends and Hyprland user
units with the installer, as described in [RESTORE](../docs/RESTORE.md):

    ./install.sh --dry-run --no-state hypr
    ./install.sh --no-state hypr

Rice Shell subscribes to the private socket for notifications, theme file changes, and launcher requests. BlueZ, MPRIS, and power controls use D-Bus. Audio uses WirePlumber's wpctl. Screenshot capture keeps Grim, Slurp, and Satty. Notification replies stay within the socket and target the sending app.

For video wallpapers install mpvpaper on PATH or beside rice-desktop. The wallpaper picker still applies image palettes through rice-theme.

    ~/.local/lib/rice-shell/rust-backends/rice-desktop call wallpaper video /absolute/path/to/video.mp4
    ~/.local/lib/rice-shell/rust-backends/rice-desktop call wallpaper stop-video

Set RICE_DESKTOP_BACKEND=0 in the user manager and restart rice-shell.service to use the existing QML controls. The integration check runs against a private D-Bus session.

    dbus-run-session -- python3 -B rust/desktop/check.py rust/target/release/rice-desktop

Implementation references cover [BlueZ ObjectManager](https://github.com/bluez/bluer/blob/master/bluer/src/adapter.rs), [notification replacement and actions](https://github.com/quickshell-mirror/quickshell/blob/master/src/services/notifications/notification.cpp), [MPRIS control](https://github.com/greshake/i3status-rust/blob/master/src/blocks/music.rs), [inotify](https://github.com/notify-rs/notify/blob/main/notify/src/inotify.rs), [Wayland screenshot capture](https://github.com/waycrate/wayshot), and [video wallpaper lifecycle](https://github.com/GhostNaN/mpvpaper).

## 2026-12-23 user-session cutover

| Entry point | Rust backend |
| --- | --- |
| Wallpaper picker preview | `rice-theme preview`, with isolated Matugen execution and bounded cache |
| File tray, screenshot and recording receipts | `rice-desktop file-tray` and `capture-result` |
| Laptop controls and MPRIS tracks | `rice-desktop laptop-controls` and `media-queue` |
| Rice Settings | `rice-desktop preferences`, `window-layout`, and `displays` |
| Calendar | `rice-desktop calendar` through the installed libical-glib 4.0 recurrence engine |
| Session snapshots | `rice-desktop session-capture`, `session-checkpoint`, and `session-save` |

The user service selects supported commands from the installed binary. The current
session snapshot and settings formats are shared with the Python helpers. Python
still handles window restoration at login and checkpoints that need unfinished
login recovery. `udiskie` remains the external removable-drive daemon.

The installer places `rice-desktop` and `rice-theme.bin` in
`~/.local/lib/rice-shell/rust-backends`. The Python command paths remain available
with `RICE_RUST_BACKENDS=0`. The installer backs up replaced backends under
`${XDG_STATE_HOME:-$HOME/.local/state}/rice-backups/`.

Native checks exercised file tray references, capture validation and edit copies,
preferences restore and import/export, MPRIS owner changes on a private bus,
display confirmation and timeout rollback with a simulated compositor, calendar
recurrence changes across DST, and session snapshot compatibility.

    RICE_TEST_DESKTOP_BINARY="$PWD/rust/target/release/rice-desktop" python3 -B tests/run_tests.py full
    python3 -B rust/desktop/check-session.py rust/target/release/rice-desktop

See the GitHub comparisons for [wallpaper preview](research-wallpaper-preview.md),
[file tray and capture](research-tray-capture.md), [controls and settings](research-controls-settings.md),
[display recovery](research-displays-astra.md), and the
[libical-glib recurrence API](https://github.com/libical/libical/blob/4.1/src/libical-glib/api/i-cal-component.xml).
