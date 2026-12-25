# File tray and capture receipt backend research

## Scope

The current helpers are `config/quickshell/rice-shell/services/file_tray.py` and `capture_result.py`. QML starts them as short-lived JSON-line workers from `FileTray.qml` and `CaptureResults.qml`. The Rust port must preserve those JSON contracts or keep a compatibility shim while the QML entry points migrate.

## Upstream references

- COSMIC Files models local locations as `PathBuf`, canonicalizes paths before use, distinguishes local and network locations, and scans filesystem entries through typed helpers. This supports using `PathBuf`, `std::fs::canonicalize`, `symlink_metadata`/`metadata`, and explicit regular-file/directory checks in the tray backend. [COSMIC Files `location.rs`](https://github.com/pop-os/cosmic-files/blob/master/src/location.rs)
- COSMIC Files keeps MIME application lookup and icon selection in a dedicated cache instead of invoking a shell command for every row. The tray can retain the existing lightweight `mime_guess` behavior initially, with a later cache only if profiling shows repeated refresh cost. [COSMIC Files `mime_app.rs`](https://github.com/pop-os/cosmic-files/blob/master/src/mime_app.rs)
- Satty's configuration is strongly typed with serde and preserves command-line overrides for output filename, copy command, and enter/escape actions. The capture backend should continue passing explicit `--output-filename`, `--copy-command`, and action flags so the installed Satty version remains the source of editor behavior. [Satty `configuration.rs`](https://github.com/Satty-org/Satty/blob/main/src/configuration.rs)
- The Niri/Satty integration uses `grim` for capture, `wl-copy` for clipboard output, and Satty's save/copy actions. This matches the current Rust capture workflow and means a full native PNG editor is unnecessary for this backend. [niri-screenshot-satty README](https://github.com/Counta/niri-screenshot-satty/blob/main/README.md)
- Satty is itself a Rust application with a dedicated notification module and configuration layer. It is a useful reference for bounded editor process handling, but Rice Shell should continue treating Satty as an external process and validate its output file after exit. [Satty `notification.rs`](https://github.com/Satty-org/Satty/blob/main/src/notification.rs)

## Existing compatibility contract

### File tray

`file_tray.py` accepts one JSON object per line and returns one JSON object with the same `revision`. Operations are `add`, `remove`, `pin`, `clear`, `refresh`, `open`, `reveal`, `copy-uri`, `drag`, `open-reference`, and `reveal-reference`.

The security behavior is part of the contract. Keep the following when porting:

- Accept only absolute local `file:` URLs with empty or `localhost` authority.
- Canonicalize through the existing allowed-root and exclusion policy before every action.
- Bind each reference to `st_dev:st_ino` and reject identity or version changes.
- Keep limits at 128 total references and 32 pinned references.
- Store pinned state at `$XDG_STATE_HOME/rice-file-tray/pinned.json` with mode `0600`.
- Write pinned JSON through a temporary file, `fsync`, and atomic rename while holding an exclusive lock on the state directory.
- Never delete a source file. `open` and `reveal` return an `xdg-open` command to the QML process. `copy-uri` writes `text/uri-list` through `wl-copy`.

The smallest migration is a Rust worker preserving the existing stdin/stdout protocol. `FileTray.qml` can then change only `command` from Python to the installed Rust binary. The existing tests in `tests/test_file_tray.py` and `tests/test_file_tray_drag.py` already exercise the protocol, path revalidation, state corruption, limits, and drag URI behavior and should be run unchanged against the Rust worker.

### Capture receipts

`capture_result.py` has two entry points. `emit` validates a screenshot/recording path, obtains the `rice-shell.service` PID, and sends `captureResult` through Quickshell IPC. `work` accepts `ingest`, `check`, `pin`, and `edit` requests from `CaptureResults.qml`.

Receipt compatibility requirements:

- Exact fields are `captureId`, `kind`, `path`, `originPath`, `identity`, `monitor`, and `status`.
- `captureId` is limited to 64 safe ASCII characters. `kind` is `screenshot` or `recording`.
- Successful files must be local regular files with the expected `.png` or `.mkv` suffix and a matching identity. Failed receipts are allowed only for recordings.
- PNG pinning must validate the PNG signature, dimensions, and byte limit, then revalidate identity after reading.
- Editing copies the validated PNG into a private runtime temporary directory, runs Satty, and creates a new sibling file with an atomic staged copy. The original is never overwritten.
- Every action rechecks exclusions, canonical path, regular-file type, suffix, nonzero size, and file version.

`CaptureResults.qml` owns queueing, privacy gating, deduplication, and drawer state. A Rust worker should remain stateless per request and return the same `{ok, error, row, image, path}` shapes. `emit` can be migrated into the existing `rice-desktop capture` command after the IPC transport is exposed, but the first safe step is a Rust compatibility worker plus a direct replacement of the QML command. The current `rust/desktop/src/capture.rs` already publishes PNGs and invokes the receipt emitter, so it should call the Rust receipt implementation once the worker contract is stable.

## Minimal port sequence

1. Extract the shared local-file policy into a Rust module used by both workers. Keep the current roots, hidden-name rules, exclusions, `st_dev:st_ino` identity, and version format byte-for-byte compatible where possible.
2. Add a `rice-file-tray` Rust binary or subcommand that implements the JSON-line protocol and atomic pinned-state writer. Run the existing Python file-tray tests against it through an environment-selected backend path before switching QML.
3. Add a `rice-capture-result` Rust binary or subcommand for `work`. Use `std::process::Command` for Satty and `wl-copy`, private `tempfile` directories, bounded reads, and post-read metadata checks.
4. Change only `FileTray.qml` and `CaptureResults.qml` worker commands after protocol tests pass. Leave the Python helpers as rollback shims until the live smoke checks pass.
5. Port `emit` into the Rust desktop daemon after verifying Quickshell IPC invocation and recording failure receipts. Remove the Python path only after the screenshot workflow tests and live capture receipt check pass.

## Verification

- Existing tests: `tests/test_file_tray.py`, `tests/test_file_tray_drag.py`, `tests/test_capture_result.py`, and `tests/test_screenshot_workflow.py`.
- Rust checks: `cargo fmt --check`, targeted `cargo test`, and `cargo clippy -- -D warnings` for the workspace.
- Live checks: add a file, pin/unpin, drag URI, mutate and replace the file, emit a screenshot receipt, preview, pin the PNG, edit through Satty, and verify exclusion/lock behavior.

## Decision

Porting is worthwhile because both helpers are security-sensitive, process-heavy JSON workers already surrounded by Rust infrastructure. Keep external tools (`xdg-open`, `wl-copy`, `grim`, `slurp`, and Satty) and the current QML state machine. Rewriting the UI or implementing a file manager/editor in Rust would add scope without improving the existing contract.
