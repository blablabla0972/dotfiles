# Wallpaper preview and palette research

## Current local contract

`config/quickshell/wallpaper-switcher/preview-palette.py` accepts `--request-id`,
`--mode dark|light`, and one wallpaper path. It snapshots the source, runs
`matugen image ... --dry-run --json hex`, extracts
`colors.primary[mode].color`, derives five swatches with
`config/rice/theme/derive_tokens.py`, and prints one JSON object. The helper
uses a SHA-256 cache key containing the image bytes, Matugen executable
identity, mode, config, and neutral palette. Existing tests require the exact
argument order, isolated XDG directories, bounded timeout, atomic cache writes,
and no source-file mutation.

The existing `rust/theme` binary already contains the same neutral token and
`wallpaper_accent` logic, plus Matugen transaction code. A preview port should
therefore be a subcommand in `rice-theme`, reusing those functions, rather than
another Rust crate.

## Primary-source comparisons

| Project | Relevant implementation | Decision for this port |
| --- | --- | --- |
| [InioX/matugen `src/cache.rs`](https://github.com/InioX/matugen/blob/main/src/cache.rs) | Caches image-derived JSON under a project cache directory. The cache is serialized with `serde_json`, keyed by source image hash, and loaded before regeneration. | Keep the local stronger key because it also invalidates on Matugen binary/config/neutral changes. Use `serde_json` and a temporary file plus rename for writes. |
| [InioX/matugen `src/util/arguments.rs`](https://github.com/InioX/matugen/blob/main/src/util/arguments.rs) | The CLI exposes `--mode`, `--dry-run`, `--quiet`, `--source-color-index`, and JSON color output. | Preserve the Python helper's exact Matugen argument vector. Do not invoke Matugen with live config or wallpaper side effects. |
| [InioX/matugen `src/color/color.rs`](https://github.com/InioX/matugen/blob/main/src/color/color.rs) | Matugen's image path is represented as a typed source and its output colors are serialized through Rust data structures. | Parse only the required `colors.primary.<mode>.color` field with `serde`, then validate strict `#RRGGBB` before deriving swatches. |
| [explosion-mental/wallust `src/backends/kmeans.rs`](https://github.com/explosion-mental/wallust/blob/4ac85e0cfa06a261755c4362f27ff3c089035c3f/src/backends/kmeans.rs) | A Rust-native palette backend separates image sampling from palette formatting and supports deterministic backend selection. | Do not add a second image quantizer. Matugen remains the compatibility backend, while the Rust process owns validation, caching, and JSON framing. |
| [explosion-mental/wallust `src/cache.rs`](https://github.com/explosion-mental/wallust/blob/4ac85e0cfa06a261755c4362f27ff3c089035c3f/src/cache.rs) | Cache writes are ordinary serialized records tied to image-derived state. | Retain atomic writes and bounded cache retention already required by local tests. |

## Port plan

1. Add a `preview` mode to `rust/theme/src/main.rs` with the current flags and
   one positional wallpaper path. Keep `--json` output as the sole stdout
   record and return non-zero with a concise stderr message for invalid input,
   Matugen failures, malformed JSON, or timeout.
2. Snapshot the wallpaper into a private temporary directory before invoking
   Matugen. Write a minimal config containing `config.wallpaper.set = false`
   and an empty `templates` table. Set all three XDG directories to that
   directory so a preview cannot touch the live theme state.
3. Reuse `load_scheme` and `wallpaper_accent` from `rice-theme`. Emit schema
   version `1` and the exact swatch order `accent_focus`, `accent`,
   `surface_low`, `surface`, `text_primary`.
4. Implement the existing cache key and JSON schema in Rust. Use a bounded
   `8 KiB` cache record check, `create_new` temporary files, `sync_all`, and
   `rename`. Cache failures remain non-fatal.
5. Change `config/quickshell/wallpaper-switcher/shell.qml` to call
   `rice-theme preview ...`; retain the Python command as a fallback only if
   the Rust binary is absent during rollout.

## Verification

- Port the current `PreviewHelperTests` cases from
  `tests/test_carousel.py` or add equivalent Rust unit tests for argument
  order, malformed Matugen JSON, timeout, cache hit, source replacement during
  snapshot, and path names containing spaces, semicolons, Unicode, and shell
  syntax characters.
- Run `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D
  warnings`, targeted preview tests, and the existing carousel test file.
- Run one live preview through the wallpaper switcher's normal QML entry point
  and verify that the live `rice-theme` outputs and current wallpaper are
  unchanged.

## Scope decision

The upstream projects provide palette extraction and cache patterns, but no
drop-in implementation of this repository's five-swatch schema, neutral token
contract, or QML request-id protocol. Porting only the preview helper into the
existing `rice-theme` binary minimizes new code and keeps one source of truth
for color validation and contrast logic.
