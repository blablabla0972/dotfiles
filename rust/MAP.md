# Rust migration map

Workspace: `/home/admin/.t3/scratch/rice-live-phase0-20261220`
Codex resumed at 08:43 UTC on 2026-12-21. The four native candidates and their verification are isolated. Live cutover was explicitly approved on 2026-12-21 after the isolated verification. The live checkout was edited only at the listed QML Process and Hyprland autostart call sites. The Rust sources remain in this isolated workspace.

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

## Strict verification blocker

The four production crates are standalone binaries and intentionally do not carry PyO3 bridge manifests. `rust-anything 6.3.0` has no standalone-binary unit bridge; its accepted Python bridge kind is `pyo3`, while an attempted `kind = "binary"` manifest is rejected by the schema. The production runtime remains CPython-free. Temporary verifier-only PyO3 receipts were rerun in isolated copies: telemetry 130/130 with a fixed `/proc/stat` fixture, clipboard 16/16, launcher 90/90 and hotspot 695/695. These are verifier receipts, not claims that production binaries are PyO3-based.

For auditability, isolated proof copies of the historical PyO3 scaffolds still pass their own recorded unit checks. Their exact results are telemetry 130/130 diff and gate, clipboard 16/16, launcher 90/90, and hotspot 695/695 with strict comparisons. These are function-bridge receipts, not evidence that the current standalone binaries passed a unit gate. The current native binaries were checked by Cargo, private subprocess substitution, deterministic replay, and private D-Bus parity instead.

## Live cutover receipt

- Installed stripped binaries and wrappers in `/home/admin/.local/lib/rice-shell/rust-backends/`. The wrapper defaults to native Rust and honors `RICE_RUST_BACKENDS=0` for immediate Python fallback.
- Updated the existing live Process invocations for telemetry, clipboard, launcher, session privacy and hotspot, plus the Hyprland `capture-watch` autostart command. Original Python files remain in place.
- Backup roots are `/home/admin/.local/state/rice-backups/rust-backends-20261221T101437Z` and `/home/admin/.local/state/rice-backups/rust-qml-cutover-20261221T101752Z`.
- `rice-shell.service` was restarted once after explicit cutover approval and returned `status=ok`. Existing telemetry and hotspot children are native Rust. The pre-existing Python capture watcher was replaced by the transient `rice-clipboard-rust.service`, which is active under the user manager. The Hyprland autostart command starts the Rust watcher on the next login.
- Live guard after cutover: HEAD remains `1c0b686a3c5a6717fa74e22035a6033868a91cd0`. The pre-existing dirty status was preserved.

## Post-cutover verification

- Cargo `fmt`, `clippy --workspace --all-targets -- -D warnings`, workspace tests, and release build all returned zero. The release hashes match the installed `.bin` files.
- `python3 tests/run_tests.py smoke` returned zero with 60 tests and 2 skips. The eight requested focused files and `test_autostart_ownership.py` all returned zero after making the QML Process selection fixture-safe.
- `/usr/lib/qt6/bin/qmllint` with the installed Quickshell import path returned zero for all changed QML files. The unqualified system `qmllint` command is the Qt 5 wrapper and returned 255 without diagnostics.
- `rust-anything obligations . --check --json` has no uncovered cases, families, wildcards or unregistered fallbacks; the ledger contains 386 approved waivers and 6 approved attestations. App replay passes 319/319 with fallback rate 0%. Production unit gates remain unavailable for standalone crates by the 6.3.0 tool contract; verifier-only PyO3 receipts are recorded above and kept separate from production binaries.
- `rice-shell.service` is active, IPC reports `ok`, Hyprland reports no config errors, and no target Python daemon is resident.
