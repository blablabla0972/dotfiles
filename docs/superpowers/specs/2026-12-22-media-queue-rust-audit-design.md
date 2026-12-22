# Media Queue Rust Audit Design

**Date:** 2026-12-22  
**Repository:** `/home/admin/Projects/dotfiles-live`  
**Scope:** Phase 1 audit follow-up for `config/quickshell/rice-shell/services/media_queue.py` only.

## Intent

Determine whether replacing the long-lived MPRIS TrackList helper with a small Rust binary produces a measurable benefit on an 8 GB Linux desktop. The decision is evidence-gated: no native port or runtime integration ships unless the same private D-Bus fixture shows a clear win in resident memory and/or cold-start latency without changing the JSON protocol, D-Bus behavior, subprocess lifetime, signal handling, or error semantics.

## Goals

- Measure Python baseline and Rust candidate under the same private `dbus-run-session` fixture.
- Cover `probe` cold start, `watch` steady-state PSS/SwapPSS, first response latency, burst coalescing, action latency, owner replacement, read-only/unadvertised TrackList behavior, missing service, malformed stdin, EOF, SIGTERM, and process cleanup.
- Preserve the existing stdout JSON line protocol consumed by `MediaQueueProbe.qml` and `MediaQueueDrawer.qml`.
- Keep a Python fallback selected by `RICE_RUST_BACKENDS=0` or a missing native binary.
- Use the existing `zbus` dependency/patterns already present in `rust/hotspot`, not add a second D-Bus stack.
- Leave all other audited candidates in Python unless independent measurements later show a benefit.

## Non-goals

- Do not port `generate-theme.py`, `session-restore.py`, settings helpers, `file_tray.py`, `capture_result.py`, or `laptop_controls.py` in this change.
- Do not change QML presentation or MPRIS selection policy.
- Do not touch a real media player, clipboard, NetworkManager, or user files.
- Do not restart `rice-shell.service`, deploy binaries, or enable a backend before all verification and explicit cutover approval.
- Do not hard-code fixture recordings or run Python from Rust.

## Anti-goals

- No scalar Rust rewrite that only moves the same per-request Python spawn cost.
- No relaxed parity, accepted diffs, edited recordings, or behavior changes to make tests pass.
- No replacement of exact error codes, owner-change handling, 80 ms refresh coalescing, or the 200-track cap with approximate behavior.
- No new resident daemon unless measurements show that its lifetime and memory are better than the current drawer-scoped process.

## Current evidence

The audited candidates were profiled read-only. Focused tests passed: 131 theme/session tests and 47 services/settings tests with 10 existing environment-gated skips. Current media fixture baseline, measured in a private `dbus-run-session` using `tests/media_queue_provider.py`:

- Python `probe`: median **79.6 ms**, P95 **85.4 ms** over 10 cold subprocesses.
- Python `watch`: first JSON response **66.9 ms**.
- Python `watch` steady-state PSS **17.7 MiB**, SwapPSS **0**.
- A provider burst produced two D-Bus reads and a second burst inside the coalescing interval produced no extra response.
- Python module import baseline was approximately **19.7 MiB PSS** and **74.6 ms CPU** in an isolated process.

These values are directional, fixture-only baselines, not production claims.

## Approaches

### A. Benchmark gate only (recommended)

Build a private Rust prototype or benchmark harness around the existing `zbus` 5.x dependency and compare it against Python without changing production files. If Rust does not reduce watcher PSS by a meaningful margin or does not reduce cold probe latency after including process startup, record `SKIP` and keep Python.

**Trade-off:** no production change if the gain is absent; the least risky and cheapest path.

### B. Port `media_queue.py` as a drawer-scoped standalone binary

Create `rust/media-queue` with `probe BUS_NAME` and `watch BUS_NAME OWNER`, preserving the line protocol. Add a small wrapper/selector and QML command substitution only after parity and benchmark pass.

**Trade-off:** likely lower interpreter overhead, but D-Bus marshalling, owner-change races, and signal filtering are compatibility-sensitive. It still pays one cold process per probe, so only the long-lived watcher may show a worthwhile memory win.

### C. Keep one resident queue service for the shell

Replace drawer-scoped processes with one resident Rust worker and route queue requests over a local IPC channel.

**Trade-off:** potentially avoids repeated cold starts, but adds lifecycle, lock, socket, and failure-recovery complexity plus permanent idle memory. Rejected unless A and B show that process startup dominates enough to justify it.

**Recommendation:** A first, then B only if the measured threshold is met. C is out of scope for this unit.

## Proposed benchmark and acceptance gate

Use only the existing private provider fixture under `dbus-run-session` and temporary `HOME`/XDG paths. Run each workload at least 20 times after one warm-up, report median and P95:

1. `probe` against an available editable player.
2. `probe` against missing and unsupported players.
3. `watch` startup and first reply.
4. `watch` steady-state PSS/SwapPSS after 2 seconds idle.
5. One 20-signal burst; count provider metadata reads and helper replies.
6. `remove` and `goto` actions with owner/track revalidation.
7. owner replacement while metadata is delayed.
8. malformed JSON, oversized line, EOF, SIGTERM, and child cleanup.

A Rust candidate is worth integration only if:

- all fixture parity cases match exactly, including error strings and response fields;
- PSS improves by at least **20%** for the long-lived watcher, or cold `probe` median improves by at least **25%** including process crossing;
- CPU is not worse by more than **10%** for the same workload;
- no extra D-Bus reads occur during burst coalescing;
- no child process remains after EOF/SIGTERM/owner replacement;
- the existing QML protocol remains unchanged and Python fallback passes.

If thresholds are not met:

```text
SKIP: giữ nguyên vì Rust không đem lại lợi ích đo được cho media queue.
```

Thresholds are an audit decision for this design, not a license to weaken parity. Any mismatch stops the port.

## Verification and integration boundary

If and only if the benchmark gate passes, the implementation plan must use one Rust crate/binary, fixture parity tests, a stable selector under `RICE_BACKEND_DIR`, `RICE_RUST_BACKENDS=0` fallback, native/missing-binary/fallback tests, malformed/empty/Unicode input checks, SIGTERM/SIGINT cleanup checks, and the full repository Rust verification commands from the user request. Deployment and service restart remain excluded until separately authorized.

## Resolved benchmark decisions

The builder check identified several details. They are resolved here from the existing repository contract and the user's required verification process:

- **Parity:** stdout must remain byte-for-byte compatible for the existing response shapes, including field values and error strings. The fixture also parses every response and checks object structure, so formatting-only changes cannot hide a semantic mismatch.
- **Build and isolation:** benchmark the same standalone release binary intended for integration, built with the workspace release profile and `CARGO_BUILD_JOBS=4`. Python and Rust run against the same private `dbus-run-session` fixture with temporary HOME/XDG paths. Cold-start measurements include process creation and the helper-to-stdout crossing.
- **Measurements:** sample `/proc/<pid>/smaps_rollup` for RSS/PSS/SwapPSS after the watcher settles for two seconds. CPU is the helper's user+system CPU time for the workload; direct descendants are included if a candidate creates any. Report median and P95 over at least 20 repetitions after one warm-up.
- **CPU gate:** every workload must stay within the 10% regression limit using medians; a memory or latency win does not override a CPU regression on another workload. Any parity mismatch or failed cleanup case rejects integration.
- **Cleanup boundary:** the fixture provider and media-queue helper are the measured process tree. QML is not launched by the benchmark; existing QML integration tests separately verify that the parent stops the helper when the drawer closes.
- **Verification commands:** use the exact Rust workspace fmt, clippy, test, release-build, and related integration commands specified in the user request. No weaker flags or skipped checks.

## Builder decisions left open

- Exact `zbus` API shape and whether generated proxies are unnecessary for this small interface.
- Exact fixture harness layout and measurement script location.
- Whether the benchmark can be implemented entirely outside production source files.
- Exact binary name, wrapper shape, and QML selector details if the gate passes.

These remain implementation details that do not change the evidence gate or the non-goals above.
