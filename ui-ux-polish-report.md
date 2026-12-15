# Rice Shell UI/UX polish

December 9, 2026 · `local/rice-live` · base `4cf1d39091bae5c5d4d0d34cccf6ff6d4cd71f80`

## Changes

| Batch | Path | Decision |
|---|---|---|
| 1 | `config/quickshell/rice-shell/dashboard/Dashboard.qml` | Remove the window-level Tab shortcuts so Tab and Shift+Tab traverse focus normally. Escape and drawer focus restoration are preserved. |
| 1 | `config/quickshell/rice-shell/dashboard/material/SegmentedTabs.qml` | The selected tab is the strip’s keyboard stop. Left and Right select and focus adjacent tabs while the strip has focus. The existing highlight and spring carry the change. |
| 1 | `config/quickshell/rice-shell/dashboard/BluetoothDrawer.qml` | Check that the switch animation exists before reading its running state. Its enablement, duration and Reduced Motion behavior are preserved. |
| 2 | `config/quickshell/rice-shell/dashboard/PowerMenu.qml` | Give all five actions persistent labels. Replace nested icon tiles with one card per action, use shared text, radius and spacing tokens, and wrap to two rows on narrow outputs. Retain confirmation, countdown, modal input and Reduced Motion. |
| Report | `ui-ux-polish-report.md` | Evidence, measurements and rollback. |

Dynamic Island’s geometry and spring, Dashboard’s staged loading, Launcher’s input and indexing, wallpaper transactions, modal ownership and the `narenas:8` startup setting retain their original code paths. Power Menu keeps its existing motion and removes one animated background layer per tile.

## Screenshot audit

Actual Quickshell and Hyprland captures at 1920×1080. Matched runs used the same wallpaper, terminal fixtures, paused MPRIS track, sample clipboard and notifications. Dark uses the saved live palette. Light uses the repository’s neutral Light scheme in isolated state. The captures show fixture data and current device availability.

Power Menu in Dark and Light. Baseline on top, candidate below. (local)

Control Center. Baseline Tab switches to Alerts. Candidate Tab focuses Home, Right selects Alerts, Left returns Home, and Tab advances to Close. (local)

| Surface | Dark | Light | Finding |
|---|---|---|---|
| Top Bar and compact Dynamic Island | Before (local) · After (local) | Before (local) · After (local) | Existing status grouping and compact geometry at 1920 px. At 360 px, edge groups can crowd the capsule. |
| Control Center and media transport | Before (local) · After (local) | Before (local) · After (local) | Kept staged loading, existing seek bar and transport hierarchy. Checked populated and idle states. |
| Control Center keyboard focus | Before (local) · After (local) | Before (local) · After (local) | Tab now focuses the selected tab and continues to the next control. Left and Right move between pages. |
| Wi-Fi drawer | Before (local) · After (local) | Before (local) · After (local) | Current connection and details remain distinct from nearby networks. |
| Bluetooth drawer | Before (local) · After (local) | Before (local) · After (local) | Fixed motion guard during construction. Retained paired, available and scanning states. |
| Sound drawer | Before (local) · After (local) | Before (local) · After (local) | Unavailable device state checked. Routing controls kept. |
| Hotspot drawer | Before (local) · After (local) | Before (local) · After (local) | Kept separate connection state and network settings. |
| Do Not Disturb drawer | Before (local) · After (local) | Before (local) · After (local) | Existing durations and state kept. |
| Night Light drawer | Before (local) · After (local) | Before (local) · After (local) | Existing state and controls kept. |
| Notifications | Before (local) · After (local) | Before (local) · After (local) | Retained source, title and body hierarchy, with time and dismissal aligned to the right. |
| Launcher | Before (local) · After (local) | Before (local) · After (local) | Retained selection and source grouping. No timing or model changes. |
| Launcher empty results | Before (local) · After (local) | Before (local) · After (local) | Existing empty feedback stays adjacent to the query. |
| Power Menu | Before (local) · After (local) | Before (local) · After (local) | Visible action labels, smaller icons, compact layout and one surface per tile. |
| Power Menu keyboard focus | Before (local) · After (local) | Before (local) · After (local) | Strong focus outline independent of pointer hover. |
| Clipboard | Before (local) · After (local) | Before (local) · After (local) | Kept search, category filters and per-entry hierarchy. |
| Settings | Before (local) · After (local) | Before (local) · After (local) | Kept grouped navigation, search and appearance controls. |
| Window Switcher | Before (local) · After (local) | Before (local) · After (local) | Preview and selected window outline kept. |
| Wallpaper Switcher | Before (local) · After (local) | Before (local) · After (local) | Kept selected-image proportions and fallback palette preview. |
| HyMission | Before (local) · After (local) | Before (local) · After (local) | Confirmed the active overview with three fixture windows. Retained 1:1 sizing and workspace integration. |

Power Menu width fell from 584 to 512 px and height from 136 to 104 px at 1920×1080 in its resting state. All five actions stayed labelled at 360×640. Opening the menu, moving focus, arming Shut down once, and cancelling with Escape exercised the confirmation state without triggering a power action. Narrow layout (local) · Confirmation (local) · Runnable layout and dismissal check (local)

Native Wayland checks verified focus on the current tab, arrow navigation in both directions and Tab navigation to Close in both themes. Switching pages via IPC while an earlier tab held focus also worked without QML focus warnings. Left arrow returns to Home (local)

At 800×600, Control Center uses two columns and the Wi-Fi drawer overlays the body. Narrow Control Center (local) · Narrow Wi-Fi drawer (local)

## Performance

The portal-free `rice-bench-session` harness used the snapshot and final worktree, the same 1920×1080 virtual 60 Hz output, wallpaper and `narenas:8`. Each trial warmed up with four cycles, then measured 12 openings and closings. CPU and i915 render time are Quickshell process totals. Memory is end-of-trial PSS. Latency is IPC-to-layer mapping. Frame gaps use the nested compositor’s Wayland presentation feedback.

| Scenario and version | CPU | i915 render | PSS | Median map | P95 map | P95 first presentation | P95 frame gap | Presented frames |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Dashboard before (local) | 1.12 s | 437.8 ms | 225.8 MiB | 24.7 ms | 31.8 ms | 40.2 ms | 16.87 ms | 300 |
| Dashboard final (local) | 1.11 s | 425.4 ms | 219.2 MiB | 22.4 ms | 54.1 ms | 61.3 ms | 16.85 ms | 297 |
| Power Menu before (local) | 0.48 s | 167.7 ms | 209.6 MiB | 33.5 ms | 43.4 ms | 41.7 ms | 16.99 ms | 132 |
| Power Menu final (local) | 0.46 s | 228.5 ms | 213.0 MiB | 38.1 ms | 44.1 ms | 42.0 ms | 16.81 ms | 132 |

The matched idle windows used zero sampled shell CPU ticks and zero i915 render time over four seconds. The repeated Home run settled the earlier GPU discrepancy. A fresh baseline rose from 234 to 438 ms as well, with 425 ms measured on the matched candidate. Power Menu GPU totals varied by trial. The matched candidate used 61 ms more across 12.5 seconds, about 0.49 percentage points of render-engine duty. The earlier final candidate used 197 ms against 209 ms in its comparator. Frame gaps stayed near one refresh interval. The matched Home tail was slower while its median improved, and an earlier release replay had faster tail timings. These short samples showed no consistent performance regression.

Harness (local) · Driver (local) · Earlier baseline Home (local) · Earlier release Home (local) · Earlier baseline Power (local) · Earlier release Power (local)

## Regression results

| Check | Result |
|---|---|
| Untouched baseline | 448 of 449 passed. Bluetooth fake-adapter fixture exposed a pre-existing null animation dereference. Log (local) |
| Batch 1 | 78 passed across Bluetooth, Dashboard motion, Control Center and modal ownership. Final keyboard revision also passed a focused 38-test run and both native theme checks. Log (local) · Keyboard follow-up (local) |
| Batch 2 | 5 passed across modal ownership, motion preference and glass resources. Narrow Power Menu and Escape sequence passed in native Wayland. Log (local) |
| Full 1 | 449 of 449 passed in 130.127 s, plus 24 palette cases and repository validation. Log (local) |
| Full 2 | 449 of 449 passed in 128.601 s, plus 24 palette cases and repository validation. Log (local) |
| Native compositor | eDP-1 at 144.005 Hz. Three Dashboard reversals before and after service restart with horizontal geometry and input release checked. The deployed log records Power Menu, Launcher, allocator and compositor diagnostics. Baseline (local) · Deployed (local) |
| Rollback rehearsal | Exact bytes, mode and file mtime restored for all touched originals. Guard refused a later edit to a touched file. Unrelated later changes survived rollback. |

## Coverage limits

- Nested capture used one virtual 60 Hz output on the real GPU. The 144 Hz live compositor check covered layer mapping, input release and geometry. Physical frame pacing, mixed-DPI and physical multi-monitor behavior were outside this comparison.
- Audio routing and portal actions were unavailable in the isolated session. Wi-Fi, pairing, hotspot activation, wallpaper application and system power actions were left in their original states. Power confirmation was armed and cancelled. Settings used the nested compositor’s placement rules.
- At 360 px, Top Bar groups can crowd Dynamic Island. The capsule geometry was kept as requested. The populated media controls, existing drawer heights and Liquid Glass backing remain intact.

## Backup and rollback

Private verified backup at `${RICE_UI_BACKUP:?Set RICE_UI_BACKUP to the local backup directory}`. The manifest records SHA-256 for every regular file and records symlink targets, file modes, ownership, extended attributes and file mtimes for the 576 captured paths. The backup includes tracked, untracked and ignored paths, the raw Git index, original branch and HEAD. The isolated worktree’s initial Git status matched the live checkout. Original files and Git index were verified independently of the candidate.

```sh
python3 "${RICE_UI_BACKUP:?Set RICE_UI_BACKUP to the local backup directory}/rollback.py" verify &&
python3 "${RICE_UI_BACKUP:?Set RICE_UI_BACKUP to the local backup directory}/rollback.py" rollback &&
systemctl --user restart rice-shell.service
```

Rollback applies only the approved deployment paths. It restores the original QML bytes and metadata and removes this report if it still matches the deployed copy. It checks branch, HEAD, staged entries and each affected file before mutation. If any affected path has later changes, it stops before touching the other paths. Unrelated later files and edits remain in place. Displaced files are retained in the private backup. Inspect the reported path and reconcile later edits before retrying.
