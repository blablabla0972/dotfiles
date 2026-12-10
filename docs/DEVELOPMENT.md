# Development guide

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

This repository versions a CachyOS/Hyprland desktop setup; it is primarily configuration and shell/Python/JavaScript scripts rather than a packaged application. Start with the repository map and live-file safety rules in [`../AGENTS.md`](../AGENTS.md). User-facing machine and install notes are in [`../README.md`](../README.md).

## Setup and install

### Thumbnail performance baseline (2026-10-29)

Measured the unmodified `config/quickshell/wallpaper-switcher/generate-thumbs.sh` in a temporary HOME/cache with 40 synthetic 3840×2160 JPEG gradient images: first generation took 5.063 s; the median of five subsequent cached runs was 0.066 s. All 40 thumbnails were produced. Temporary data was removed; the desktop and actual wallpaper cache were not touched. This measures script elapsed time, not carousel frame rate or real photographic image decoding. Existing disk caching already avoids most repeat work, so replacing it is not justified by this measurement. Next investigate first-open thumbnail scheduling and image loading in the QML entry point; CodeGraph did not resolve `shell.qml`, so its results cannot establish QML behavior.

Clone the repository, enter its root, and inspect the installer's planned links before installing:

```bash
# Replace OWNER with this repository's GitHub account or organization.
git clone https://github.com/OWNER/dotfiles.git ~/Projects/dotfiles
cd ~/Projects/dotfiles
./install.sh --dry-run
./install.sh --no-state
```

Replace `OWNER` with the repository's GitHub owner. The default installer links the live desktop subset and backs up replaced targets in `~/.config/backups/`. `--all` includes snapshot/systemd configuration; a selected `noctalia` target or `--all` may link `state/noctalia/settings.toml`. Use `--no-state` when the machine's saved Noctalia session should be retained. Installation changes symlinks, so preview its output and select components deliberately.

The repository does not pin or bootstrap operating-system packages. Tests use Python's standard `unittest`; some integration tests detect external programs such as Matugen, ImageMagick, Node.js, Lua, Quickshell, or Noctalia and skip when unavailable. Check test output for skips on a new machine.

## Tests and checks

Validate every tracked Bash, Python, TOML and JSON file with the same
dependency-free command used by CI:

```bash
python3 tests/validate.py
```

The validator ignores symlinks rather than following repository links to
machine-specific targets. It checks Bash syntax with `bash -n`; it is not a
shell linter or formatter.

Run the full suite from the repository root:

```bash
python3 -m unittest discover -s tests -q
```

Run the isolated palette/template matrix:

```bash
python3 tests/check_palette_matrix.py --no-desktop
```

The tests cover installer safety, theme synchronization and rollback, token derivation, cached Matugen rendering, wallpaper-picker state and helpers, plus palette contrast. The matrix renders 12 palette fixtures in dark and light modes into temporary directories and checks native templates without changing the desktop. Run one module while iterating with, for example, `python3 -m unittest discover -s tests -p 'test_carousel.py' -q`.

For changed shell scripts, check shell syntax:

```bash
bash -n install.sh wt-prep.sh \
  config/quickshell/wallpaper-switcher/apply-wallpaper.sh \
  config/quickshell/wallpaper-switcher/generate-thumbs.sh
```

Before handing off a change, review `git diff --check`, `git diff`, and `git status --short`. There is no root build, lint, format, or typecheck command. Do not report those checks as passing unless a project tool is added and actually run.

GitHub Actions runs `.github/workflows/validate.yml` on pushes, pull requests
and manual dispatch. The job uses a clean HOME, read-only repository
permissions, Python 3.12, jq, Lua and Node. Hosted runners normally lack the
patched Noctalia, Matugen, ImageMagick 7, Quickshell and Qt development stack,
so tests that require those programs report skips. The palette matrix step also
prints an explicit skip unless all native dependencies are present. Run the
matrix on this configured host before handing off theme or template changes;
CI success alone is not native or visual acceptance.

On the configured desktop session, reload only the component you changed. Existing commands are `hyprctl reload config-only`, `noctalia msg config-reload`, and `noctalia msg color-palette-reload`; check compositor diagnostics with `hyprctl configerrors` and validate Noctalia configuration with `noctalia config validate`. Run relevant commands from the live session. A successful offline suite does not establish that a live theme, focus behavior, display scale, or lock screen was visually tested.

## Project conventions and file ownership

- `config/` contents usually become `~/.config/<name>` symlinks; `root/` contains individual config files, `state/` contains app state, and `bin/` contains user utilities. Not every snapshot is installed by default; `install.sh` is authoritative for selector behavior.
- The Hyprland configuration uses Lua modules under `config/hypr/config/`. Keep bindings and desktop behavior in their owning module and preserve existing Noctalia integration.
- `config/rice/theme/neutral.json` defines Dark/Light surfaces, text, semantic colors and material opacities. `config/hypr/scripts/generate-theme.py` publishes the selected mode to the shell, Hyprland and app templates. Matugen supplies only the wallpaper focus candidate. To refresh the current wallpaper's theme after an edit, run the generator with `--theme-mode-changed --mode dark` or `--theme-mode-changed --mode light`.
- `GlassSurface.qml` frosts the bar and compact Island using a narrow wallpaper strip. It keeps a clear refractive rim and light ink in both modes. Expanded panels use Hyprland backdrop blur. From the shell's `theme/` directory, rebuild the bundled shader after editing it with `qsb --qt6 -o glass-rim.frag.qsb glass-rim.frag` and bump its URL revision in `GlassSurface.qml` to refresh a running shell.
- The wallpaper picker lives in `config/quickshell/wallpaper-switcher/`; its QML delegates apply/preview state to `ApplyState.js` and its helper scripts. Keep the existing single transaction owner, JSON acknowledgment, cache keys, and rollback behavior intact.
- Generated/host-specific files include the Matugen outputs `config/hypr/colors.conf`, `config/hypr/noctalia.lua`, `config/noctalia/palettes/matugen.json`, and `config/micro/colorschemes/adaptive.micro`; `config/hypr/current_wallpaper` and `config/hypr/gpu/` are machine-specific; `state/noctalia/settings.toml` is runtime-written. Theme caches are disposable under `XDG_CACHE_HOME`; transaction/adaptive state and snapshots are under `XDG_STATE_HOME` (default `~/.local/state`). Check `.gitignore` and `git status` for the current checkout rather than assuming every runtime file is ignored.
- Preserve user changes, ignored machine data, and unrelated untracked files. Do not use broad staging (`git add -A`) for a desktop snapshot; stage only reviewed task files.
- Commit subjects in recent history use short prefixes such as `fix:`, `perf:`, and `docs:`; keep commits focused if a commit is requested.

## Worktree, preview, and completion

Use `git worktree` for isolated desktop/config changes. `wt-prep.sh` copies host-specific wallpaper/GPU inputs into a prepared worktree and removes its existing destinations first; use it only on a new worktree. Review `./install.sh --dry-run --no-state <changed-components>` before preview, then install only those components with `--no-state`. The installer records backups. Do not apply snapshot/systemd components unless requested.

Before declaring work done:

1. Confirm the diff is limited to requested source and documentation; do not include generated outputs or unrelated machine files.
2. Run the relevant focused tests and the full suite when behavior changes; run the palette matrix when touching colors/templates. Report skips and external tools that were unavailable.
3. For live configuration changes, validate the affected native configuration and compositor errors when available. Distinguish that result from screenshot, monitor, input, lock, or performance checks that were not performed.
4. State changed files, verification results, rollback/ownership details, and unresolved questions. Do not claim full visual or hardware acceptance from isolated tests.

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

## Unified launcher

- Search matches Vietnamese names with or without diacritics. Tab cycles
  desktop categories. Ctrl+P toggles a favorite. Alt+Enter and right-click
  open app actions. Favorites and frequency lead the compact home list.
  Choose All apps or Alt+A for the full list.
- `:volume 37` and `:brightness 60` set levels. `:dnd`, `:mic mute`,
  `:night light`, and `:awake` use the shell's existing controls. DND, Night
  Light, and Awake accept explicit `on` and `off`. Terminal commands and
  shell reload require a second activation.
- `= sqrt(4) km to m` uses `qalc` when available. Enter copies a result
  through `wl-copy` and saves it in calculator history. A bare `=` shows
  history. Enter on a history row restores the expression. The arithmetic
  fallback runs without `qalc`. Favorites, recent
  apps and calculation history use `Quickshell.stateDir/launcher.json`.
  `:clear recents` and `:clear calculator history` clear the respective list.
  Set `RICE_LAUNCHER_MRU=0` or `RICE_LAUNCHER_CALC_HISTORY=0` before starting
  Quickshell to disable tracking. Use `RICE_LAUNCHER_REDUCED_MOTION=1` for instant transitions.

Run `python3 -m unittest discover -s tests -p 'test_launcher*.py' -q` for
launcher checks. Use `qs -p config/quickshell/rice-shell` from an isolated
Wayland compositor to preview without changing desktop symlinks. Stop
that instance to roll back the isolated preview.

Upstream source references: [Vicinae](https://github.com/vicinaehq/vicinae/blob/3570314783f49b345af3cba12e7e201be6379396/src/server/src/services/root-item-manager/root-item-manager.cpp),
[Walker and Elephant](https://github.com/abenz1267/elephant/blob/a35b3b54ae8bfddaa3bae82d1409cf2d6dfebf3b/internal/providers/desktopapplications/query.go),
[Caelestia](https://github.com/caelestia-dots/shell/blob/0e6da612b9d02bd01b3c95169f0867114f5780b9/plugin/src/Caelestia/qalculator.cpp),
[Noctalia](https://github.com/noctalia-dev/noctalia/blob/2951c1ab2f5fa3b7069f0d83c50273334f78ffa7/src/launcher/app_provider.cpp).

### Regression test entry points

From the repository root:

- `python3 tests/run_tests.py smoke`: fast Island geometry, layer lifecycle,
  modal routing, idle telemetry, Home loading and launch/allocator checks.
- `python3 tests/run_tests.py full`: tracked syntax, 24 real Matugen palette
  cases, then all discoverable Python, JavaScript, Qt/QML and integration tests.
- `python3 tests/check_palette_matrix.py --no-desktop`: real rendering of 12
  synthetic wallpapers in both modes, into scratch directories only.

The runner selects a Qt-compatible Quickshell binary before fixtures change
HOME; override with `RICE_TEST_QUICKSHELL=/absolute/path/to/quickshell`.
Install Python 3.11+, Node.js, Qt 6 (qml6, qmllint, Qt Quick/Qml/Test development
libraries), compatible Quickshell, Lua/luac, Matugen, ImageMagick, C++ and
pkg-config, D-Bus tools and standard Linux utilities. Native clipboard checks
also need cliphist and an actual Wayland session. Offscreen tests do not certify
compositor frame pacing or GPU resource usage; those require separate controlled
native benchmarks. The full suite retains all existing tests and prints any
dependency skips. Do not treat a skipped native check as a pass.

### Test profiles and animation changes

Use the same runner for the following profiles:

| Profile | Scope |
| --- | --- |
| `unit` | Pure state/math, search, mocked Lua and static component contracts (no desktop). |
| `integration` | Scratch filesystem/process/IPC, offscreen native Qt pointer/key tests and isolated Quickshell component tests. |
| `wayland` | Existing session-dependent launcher store, cache, calculator and clipboard tests. Requires a compatible running Wayland session. |
| `list` | Show the discovered partition counts. New unclassified tests default to integration. |
| `smoke` | Fast regression gate before changes. |
| `full` | Syntax, Matugen and all discovered tests, including the Wayland-dependent tests. |
| `performance` | Timed offscreen Dashboard motion workload; wall-clock harness cost, not GPU frame timing. |
| `compositor` | Explicit opt-in: opens, reverses and closes the live Dashboard on the focused Hyprland output; checks real layer mapping, horizontal geometry and input-surface release/reclaim. Run on an idle desktop with no Rice modal open. |

Example: `python3 tests/run_tests.py integration`. The unit, integration and
wayland groups are disjoint and cover the full unittest discovery. The full
runner uses the selected compatible native executable for both `qs` and
`quickshell`; a generic Qt launcher cannot load Quickshell runtime modules.

For animation work, first run smoke, then the motion class
(`python3 tests/run_tests.py performance`), then full twice. The motion test
executes production QML springs, Dashboard layout, materials, banner stack
and media controls with mocked hardware state. Only the scratch Wayland
window/mask boundary is adapted for QTest; physical compositor acceptance
requires the explicit compositor profile. The latter does not inject
mouse/keyboard events, compare rendered pixels, or measure GPU frame
intervals. Consult idle-performance-report.md, liquid-glass-performance.md
and memory-performance.md for the actual controlled performance workloads.

When adding motion coverage, prefer observable property transitions over
fixed waits near timer deadlines. Sample intermediate opacity/geometry only
while the animation is actually in progress; assert its start, intermediate
trajectory, final state and input ownership. For dwell/grace tests, assert
the real timer is armed and its interval is correct, observe its expiry and
measure elapsed time with the frame-clock tolerance. Do not increase a
production animation duration or alter a service contract merely to satisfy
a test harness. Set `DASHBOARD_MOTION_EVIDENCE=/tmp/rice-motion.json` to keep
the native QTest snapshots and QML stderr for review.
