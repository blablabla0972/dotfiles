# Development guide

See [README](../README.md) and [RESTORE](RESTORE.md) for Rice Shell installation and recovery.

## Architecture and owners

| Area | Entry point / owner |
| --- | --- |
| Installation | `install.sh`, `wt-prep.sh`; config/ → ~/.config, root/ → individual configs, bin/ → ~/.local/bin |
| Session | `config/hypr/hyprland.lua` → `config/*.lua`; bindings in binds.lua; UWSM and rice-shell.service → scripts/start-rice-shell.sh; Safe Mode unit |
| Rice Shell | `config/quickshell/rice-shell/shell.qml`: IPC, screen routing, modal ownership |
| UI | under rice-shell: bar/Bar.qml, island/Island.qml + IslandState.js, dashboard/Dashboard.qml + drawers, launcher/Launcher.qml, settings/SettingsHost.qml |
| Services | rice-shell/services/ + qmldir: shared desktop state, ThemeCommandQueue, telemetry, media, audio; preserve lifecycle/validation |
| Theme / motion | config/rice/theme/neutral.json, rice-shell/theme/Tokens.qml and MotionPreference.qml; GlassSurface.qml and dashboard/material/ |
| Theme transaction | config/hypr/scripts/generate-theme.py; config/matugen/config.toml and templates; config/rice/theme/derive_tokens.py |
| Wallpaper / clipboard | config/quickshell/wallpaper-switcher/shell.qml + ApplyState.js; clipboard-history/shell.qml fallback and rice-shell/overlays/ClipboardHistory.qml |
| Native COD-29 | CMakeLists.txt, src/cod29/, include/cod29/, tools/cod29/; shell.qml creates modules/cod29/TopEdgeWorkspaceStrip.qml; start-rice-shell.sh selects compatible plugin |
| Tests | tests/run_tests.py, tests/suite_profiles.py, tests/validate.py, tests/check_palette_matrix.py |

The root CMake build is for COD-29, not the QML shell. When explicitly requested,
build in a separate directory with headers matching Hyprland and json-c:
`cmake -S . -B /path/to/isolated-build` then
`cmake --build /path/to/isolated-build --target cod29_top_edge_drag`.
Keep test builds separate from the live checkout’s `build/` directory.

## Conventions and safe verification

- Use a fresh isolated worktree/copy; preserve modified and untracked input.
  Resolve live symlinks first. Do not install, reload or restart without permission.
  wt-prep.sh copies machine wallpaper/GPU inputs into a newly created worktree only.
- Generate theme outputs via generate-theme.py, not by hand (hypr/colors.conf,
  hypr/rice-theme.lua, rice/theme/matugen.json, application palettes and Micro).
  Preserve the transaction owner, cache keys, acknowledgments and rollback.
  Wallpaper/GPU are host-specific. Cache lives under XDG_CACHE_HOME; adaptive state
  and snapshots under XDG_STATE_HOME/desktop-wallpaper.
- A successful cache write retains the newest 128 Matugen output records
  and 256 wallpaper preview records in their respective cache directories.
  Thumbnail generation clears interrupted temporary files under its cache lock.
- For changes to shaders only, rebuild bundled shader with qsb and update its
  URL revision; do not rebuild otherwise. Keep MotionPreference and accessibility.
- Run targeted tests, then full; inspect the exact task diff and report skipped
  native tests separately. No package bootstrap, global formatter or type checker.
  CI uses .github/workflows/validate.yml; hosted CI may skip native dependencies.
- `python3 tests/validate.py` checks tracked source syntax (not full QML type checking).
  `python3 -m unittest discover -s tests -p 'test_carousel.py' -q` is an example
  focused check. Use the Qt-compatible Quickshell selected by the runner.
- Native compositor/preview operations require explicit authorization; offline
  tests do not establish live visual, input, multi-monitor or performance acceptance.
  See RESTORE for authorized deployment and rollback procedure.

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
  fallback copies only certified integer arithmetic when `qalc` is absent.
  Favorites, recent
  apps and calculation history use `Quickshell.stateDir/launcher.json`.
  `:clear recents` and `:clear calculator history` clear the respective list.
  Set `RICE_LAUNCHER_MRU=0` or `RICE_LAUNCHER_CALC_HISTORY=0` before starting
  Quickshell to disable tracking. Use `RICE_LAUNCHER_REDUCED_MOTION=1` for instant transitions.

Ordinary apps, terminal commands and desktop actions with a command array
use `systemd-run --user --service-type=exec` with the supplied working directory.
When service registration fails the fallback acknowledges local exec, but the
child may remain in the shell cgroup. A timeout never retries the same command.
D-Bus-only activation supplies no start acknowledgment and does not update recents.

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
also need cliphist, wl-clipboard, setpriv (util-linux) and an actual Wayland session. Offscreen tests do not certify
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

To run Wayland tests away from the current session, use
`tests/run_headless.sh full` with Sway, dbus-run-session, wl-clipboard,
cliphist, grim and wtype on PATH. Set `RICE_TEST_QUICKSHELL` to the absolute
path of a compatible executable if necessary. The runner creates temporary
HOME and XDG directories, a private session bus and a headless Sway output.
It enables the isolated clipboard, glass and wallpaper picker fixtures. The
picker test adds and disables a second virtual output. The runner clears
WAYLAND_SOCKET before starting any clients. It does not provide a
user systemd manager or a physical display. Report skipped tests separately.
This isolates the desktop session but does not sandbox arbitrary code.

For animation work, first run smoke, then the motion class
(`python3 tests/run_tests.py performance`), then full twice. The motion test
executes production QML springs, Dashboard layout, materials, banner stack
and media controls with mocked hardware state. Only the scratch Wayland
window/mask boundary is adapted for QTest; physical compositor acceptance
requires the explicit compositor profile. The latter does not inject
mouse/keyboard events, compare rendered pixels, or measure GPU frame
intervals.

When adding motion coverage, prefer observable property transitions over
fixed waits near timer deadlines. Sample intermediate opacity/geometry only
while the animation is actually in progress; assert its start, intermediate
trajectory, final state and input ownership. For dwell/grace tests, assert
the real timer is armed and its interval is correct, observe its expiry and
measure elapsed time with the frame-clock tolerance. Do not increase a
production animation duration or alter a service contract merely to satisfy
a test harness. Set `DASHBOARD_MOTION_EVIDENCE=/tmp/rice-motion.json` to keep
the native QTest snapshots and QML stderr for review.

## Rice Live Activities

Hover over the compact Island to preview activities. Scroll or use Tab and Shift+Tab to switch between them. Pinning keeps a single centered card, with no calendar or shortcut bar. In Focus, select a duration using the ruler or arrow keys. Moving away from a preview or pressing Escape restores the normal priority order.

In the expanded player, hover over a transport button for its action or over the timeline for a timestamp. Drag to scrub and release to seek. Switching tracks or players cancels a pending seek and restores the current playback position. With Island shelf enabled, a small in-memory sample of the current cover colors the waveform and playback controls. Missing or neutral artwork and efficiency mode use the default accent. Reduced motion keeps a static tint and disables cover rotation.

Drag horizontally by more than 36 logical pixels to tuck a running activity into a single icon. Drag again to restore it, or click to expand. With two activities and enough room, click the smaller circle to open the secondary one. Start, pause, resume or end Stopwatch in the Island. Stopwatch uses the Focus visibility preference and survives a configuration reload. Use + for a split, or label one with `qs ipc --pid PID call rice stopwatchSplit "Bài A"`. The latest 32 splits are kept. A full process restart clears the stopwatch by default. Set `RICE_PERSIST_STOPWATCH=1` in the shell service environment to restore it within the same boot from XDG_RUNTIME_DIR.

Use Launcher’s `focus` or `timer` query for 15, 25, 45 and 60 minute presets. Enter `focus 25`, `:timer 45` or a whole number from 1 to 180 minutes. Pause, resume and end from the expanded capsule. A timer uses Linux boot time and survives Quickshell config reload. Restarting the process clears it. Desktop Shell → Dynamic Island preferences persist in the existing Settings store and participate in Settings backup and restore.

### Producer IPC

Target the intended instance with `qs ipc --pid PID call rice METHOD`. The four native methods return JSON strings.

| Method | Input | Semantics |
| --- | --- | --- |
| `activityStart(payload: string)` | `id`, `generation`, `kind`, `title` and optional `source`, `subtitle`, `progress`, `ttlMs`, `monitor` | Start at revision 0 and status `running`. |
| `activityUpdate(payload: string)` | `id`, `generation`, `revision` and any of `title`, `subtitle`, `progress`, `ttlMs`, `status` | Refresh heartbeat and fields. Set status to `paused` or `running`. |
| `activityEnd(payload: string)` | `id`, `generation`, `revision`, `status` and optional `subtitle` | End as `completed`, `failed` or `cancelled`. |
| `activityList()` | None | Return `{"ok":true,"activities":[…]}`. |

Writes return `ok`, `id`, `generation`, `revision`, `status` and `expiresAt` on success or `{"ok":false,"error":"…"}` on rejection. IDs use 1–64 ASCII letters, digits, dot, underscore or hyphen and start with a letter or digit. `media`, `focus`, `stopwatch` and `recording` are reserved. Use Unix milliseconds at start for the generation and strictly increasing positive integer revisions. A generation may start up to 60 seconds after its timestamp, or up to 5 seconds early for clock skew. Use a new generation for a new run. Complete or expire the previous run before reusing an ID. TTL and rate limits use elapsed boot time. Replay checks retain all closed generations for 65 seconds, then the most recent 256 identities to cover wall-clock corrections within a shell process.

Allowed kinds are `build`, `download`, `upload`, `transfer` and `task`. Progress is a fraction from 0 to 1, or `null` when the producer has no reliable total. Omit a field on update to keep its value. TTL defaults to 60 seconds and accepts 5–300 seconds. Send a fresh revision before TTL expires to keep the activity alive for up to two hours. Terminal feedback remains for four seconds. The registry accepts up to 16 visible external records, 256 tracked start records/replay entries and 256 writes per second. The UI publishes external changes at most 10 times per second. Inputs are limited to 4,096 UTF-16 code units, titles to 120, subtitles to 240, and labels to 48. Specify an existing output or leave it unset to use the initially focused output. When it disappears, ownership falls back to the first available output by name.

Producers supply display text and numbers only. The payload has no execution, URL, markup, action or priority fields. Producer labels are informational. Access to Quickshell’s local IPC socket defines the trust boundary. Use a producer-specific ID because clients sharing the same socket can also read or update existing external records.

Examples from a producer, with `rice_pid` set to the desired shell PID.

```sh
generation=$(date +%s%3N)
qs ipc --pid "$rice_pid" call rice activityStart \
  "{\"id\":\"build-app\",\"generation\":$generation,\"kind\":\"build\",\"title\":\"Building app\",\"progress\":null}"
# Completion callback from the build command
qs ipc --pid "$rice_pid" call rice activityEnd \
  "{\"id\":\"build-app\",\"generation\":$generation,\"revision\":1,\"status\":\"completed\"}"
```

For a download producer, use kind `download` and publish `bytes_received / total_bytes` on progress callbacks when the response reports a total. For a file transfer, use kind `transfer` and publish `bytes_sent / total_bytes` from the transfer API. A heartbeat can consist of only `id`, `generation` and `revision`. For dynamic JSON strings use your producer’s JSON encoder.

Focus timestamps in `activityList` are milliseconds since boot. External timestamps use Unix milliseconds. Recording and focus entries use system-controlled capabilities. A recording’s output and destination come from the confirmed recorder invocation. The bar’s capture indicators cover active PipeWire links from recognized hardware microphone, camera and Hyprland portal sources.

### Command and callback producers

Use the repository's executable directly during development; the existing
installer already supports linking it as rice-activity when deployment is
explicitly authorized.

```sh
bin/rice-activity run --kind build --title "Compile solution" -- g++ -O2 main.cpp -o main
bin/rice-activity run --kind task --title "Stress test" -- ./stress.sh
bin/rice-activity run --kind task --title "Coding session" -- codex
bin/rice-activity run --kind task --title "Coding task" -- codex exec "Run tests"
bin/rice-activity run --kind download --title "Download archive" -- curl -LO https://example.org/archive
bin/rice-activity run --kind download --title "Download archive" -- wget https://example.org/archive
bin/rice-activity list
```

The wrapper inherits the command's standard streams and terminal, executes it
once, and publishes only the explicit kind/title and lifecycle. It does not
read argv for display text, inspect Codex transcripts, parse terminal output,
change hooks, or invent percentages. A command without a known total uses
null progress, including generic curl/wget and Codex runs. Exit zero is
completed, nonzero is failed, and a caught interruption or signal exit is
cancelled. IPC failure is best-effort and does not change the child's result.
The wrapper uses a 60-second TTL, monotonic 20-second heartbeats and strictly
increasing revisions. After a failed IPC write it stops publishing; the
registry expires any remaining row. SIGKILL cannot publish a terminal update;
TTL handles cleanup. Ordinary noninteractive cancellation signals the child
process group and reaps the child; interactive commands retain their original
terminal job group. Terminal Ctrl+C is delivered once to the command, which may
handle it and continue (for example, interrupting a Codex response). A direct
signal to the wrapper still requests cancellation. As with normal shell
execution, detached descendants and a forcibly killed wrapper cannot be
guaranteed to terminate.

The default target is the MainPID and InvocationID of rice-shell.service,
checked against the process start time in /proc. A restarted service is
never rediscovered by an in-flight run. For isolated fixtures only, pass
--pid PID before the subcommand; the process start time still pins identity.
Each systemctl/qs call has a one-second timeout.

For real progress, use the send subcommands instead of wrapping the same
activity twice. They read one JSON object from stdin, write the IPC reply to
stdout and exit nonzero on rejection. A successful send start adds an
instance token to its reply; pass --instance TOKEN before send update/end
to keep the same target even across separate CLI calls. The producer owns
the activity ID, generation, revisions, heartbeat and progress cadence.
Never put credentials, command arguments, URLs with tokens, or prompts in
display fields. Unknown fields, invalid numeric values and overlong UTF-16
fields are rejected; control characters in display strings become spaces.

Example callback (Python stdlib), reusable for a stress test's passed/total
cases or a download API's received/total bytes. Call update on actual
progress or on a timer at least every 20 seconds. Heartbeats may omit progress;
the callback sends progress only when at least one second has elapsed since
the previous write. Unknown or zero totals remain null. Finish explicitly
with completed, failed or cancelled. This is producer-side pacing: send is a
stateless transport and does not rate-limit independent CLI invocations.

```python
import json, subprocess, time, uuid

cli = ["bin/rice-activity"]
identity = {"id": "job-" + uuid.uuid4().hex,
            "generation": time.time_ns() // 1_000_000}
revision, last = 0, time.monotonic()

def send(action, fields, instance=None):
    args = cli + (["--instance", instance] if instance else [])
    try:
        result = subprocess.run(args + ["send", action],
                                input=json.dumps({**identity, **fields}),
                                text=True, capture_output=True, timeout=4)
        if result.returncode == 0:
            return json.loads(result.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return {}

instance = send("start", {"kind": "task", "title": "Stress test"}).get("instance")

def update(done, total):
    global revision, last, instance
    now = time.monotonic()
    if not instance or now - last < 1:
        return
    last = now
    revision += 1
    if not send("update", {"revision": revision,
                           "progress": min(1, max(0, done / total)) if total else None}, instance):
        instance = None

def finish(status):
    if instance:
        send("end", {"revision": revision + 1, "status": status}, instance)
```

For a download use kind download and received/total bytes; for a stress test
use completed/total cases. Do not parse human-readable output to guess
progress. Optional Ninja and Codex JSON adapters are intentionally omitted;
generic run already covers their lifecycle.

## Automatic Do Not Disturb

Notifications Settings offers two opt-in preferences (both off by default):
During Focus Timer and During fullscreen. Only a running Focus Timer or the
focused Hyprland client's internal fullscreen mode 2/3 activates its reason;
maximize (mode 1), a paused timer, or an unavailable client do not. When enabled,
Hyprland focus and fullscreen events refresh the client via `hyprctl -j activewindow`.

DesktopControls owns effective DND, combining manual/timed DND and active
unoverridden reasons. Turning DND off anywhere overrides only current automatic
reasons until each ends; a later reason may activate DND again. Timed expiry
clears manual DND only. On reload, ShellPresentation's `PersistentProperties`
retains primitive values, which ShellRoot copies into DesktopControls before
context reconciliation. Critical
notifications bypass automatic-only DND, but not manual DND or Island modal
suppression. All notifications still enter history; ending DND does not replay
suppressed banners. The existing IPC desktopState also reports dndReason.
