# Quickshell memory performance

Measured on 9 December 2026 on CachyOS with Hyprland 0.57.2, Quickshell 0.3.2, Qt 6.12.1, Intel Core i5-11400H, Intel UHD Tiger Lake GT1 and 8 GB RAM. The built-in display is 1920 × 1080 at 144.005 Hz. The active checkout is `~/Projects/dotfiles-live` on `local/rice-live`, based on `4cf1d39` with existing local changes.

The deployed change reduces Quickshell's automatic jemalloc arena limit from 48 to eight. With matched process ages and workloads, Quickshell used **41.6 MiB less PSS at fresh idle**, **31.4 MiB less after first use of the major interfaces** and **50.3 MiB less after 112 further interaction cycles and four minutes of idle**. The reductions were 19.0%, 11.5% and 19.5%. Warm Launcher mapping measured 41.0 → 40.9 ms median. The startup change applies to the managed Rice Shell and preserves an explicitly set `MALLOC_CONF`, including an empty value.

## Measurement method

- The initial live check found 267.0 MiB PSS in Quickshell and 300.8 MiB across the service. This process was already active and supplied the inventory. Matched results below come from fresh processes in transient user units, with a private session bus, scratch XDG paths and identical copies of the working shell. The original Dynamic Island, its Dashboard centering follow-up, Idle Performance and Liquid Glass reports informed the choice of probes and regression checks.
- The main comparison ran the full shell on a 1920 × 1080, 60 Hz, scale-1 virtual output of the live compositor. Both runs waited to process age 18 s, opened and closed Home, System, Power, Config, Notifications, the four Control Center drawers, Launcher, Power Menu, window switcher, clipboard and Settings. Both then ran 112 mixed cycles and five Dashboard close/reopen reversals, idled for 240 s, played and paused a controlled media fixture and applied a wallpaper replacement, Light palette and return to Dark. Those changes used the production file watchers in scratch. The cycle phases took 125.3 s in both runs. Extended idle began 176.4 s after IPC readiness in each run.
- The sampler read `smaps_rollup` and all PIDs in the service cgroup at 200 ms intervals. PSS apportions shared pages. USS here is private clean plus private dirty RSS. I measured physical allocation separately through cgroup `memory.current` and Intel DRM client accounting. Cgroup memory includes charged file cache, shared memory and kernel memory. DRM resident bytes include shared graphics objects, so adding them to PSS or cgroup memory would double-count some pages. The point values below use the median of the two to three seconds before each checkpoint and the peak values are the highest samples. [Linux process memory accounting](https://docs.kernel.org/filesystems/proc.html) · [DRM client accounting](https://docs.kernel.org/gpu/drm-usage-stats.html)
- The allocator probes sampled live allocations and arena stats through jemalloc. The QML and presentation traces ran separately from the main memory comparison. Both variants ran with ordinary QML garbage collection, normal allocator decay and the same swap and system THP policy. [jemalloc reference](https://jemalloc.net/jemalloc.3.html) · [Qt QML Profiling](https://doc.qt.io/qt-6/qtquick-profiling.html) · [Wayland presentation feedback](https://wayland.app/protocols/presentation-time)

## Memory by subsystem

| Subsystem | Evidence and ownership |
| --- | --- |
| Anonymous heap and allocator | At fresh idle the anonymous portion of PSS fell from 175.7 to 133.1 MiB, while file-backed PSS was 42.9 → 44.0 MiB. The Quickshell ELF directly links jemalloc. The stock binary used 48 automatic arenas on this 12-thread CPU. At the first post-use checkpoint, private RSS fell by 30.5 MiB. |
| QML, JavaScript and hidden UI | The named QML JavaScript heap mappings were 10.7 → 10.8 MiB PSS at startup and 13.9 → 12.8 MiB after first use. Those mappings cover the JS heap. QObject and binding allocations also contribute to the native heap. Dashboard tabs, drawers and Settings use conditional loaders. Dashboard Home still stages its first load over two swaps. The Launcher keeps its shared app index and its per-output shell ready. |
| Model and caches | Launcher history and calculation limits are 32 and 20. Notification history caps at 50. The clipboard retains the current list for reopen and Launcher search and bounds its preview maps. The live clipboard list had 35 entries and about 54 KB of listed text. Media artwork, icons and the Liquid Glass wallpaper source already request scaled decoding. The wallpaper picker is a separate process. |
| Graphics, Wayland and offscreen targets | The production Island and bar are output-local. The fullscreen dismissal and popup paths allocate compositor buffers while visible. The first-use DRM resident checkpoint was 106.9 → 107.2 MiB. After extended idle, it was 53.6 MiB in both runs. During the mixed cycles the highest sample was 176.0 → 182.2 MiB. Physical-output allocation and pacing traces are below. |
| File-backed maps | Qt, Mesa and other shared libraries account for much of the gap between RSS and PSS. The stock process also mapped NVIDIA userspace on this host even though the DRM render node and OpenGL renderer were Intel. A Mesa-only EGL trial saved 12.2 MiB post-use versus the short baseline. Keeping EGL vendor selection preserves the current driver discovery path. [GLVND EGL vendor discovery](https://github.com/NVIDIA/libglvnd/blob/master/src/EGL/icd_enumeration.md) |
| Service processes | The long-lived live-session children were the NetworkManager hotspot Python worker (23.3 MiB PSS), telemetry Python worker (8.8 MiB) and PipeWire metadata monitor (1.7 MiB). In both matched runs they summed to about 28 MiB at settled idle due to shared mappings. The Hotspot worker provides radio-state and operation guards to the shell and Launcher. The existing telemetry and PipeWire monitoring preserve their current timing. Short-lived children are included when present in the cgroup samples. |

### Heap retention

The separate jemalloc runs sampled the same first-use checkpoints. These values are MiB.

| Allocator metric | Fresh idle, stock → eight arenas | First-use checkpoint, stock → eight arenas |
| --- | ---: | ---: |
| Live allocated bytes | 62.9 → 62.8 | 88.1 → 87.7 |
| Active allocator pages | 74.6 → 73.2 | 108.4 → 105.7 |
| Allocator metadata | 10.3 → 7.3 | 11.5 → 7.9 |
| Allocator resident estimate | 97.9 → 88.9 | 136.7 → 134.5 |
| Dirty unused arena pages | 13.9 → 9.3 | 18.0 → 22.0 |
| Retained virtual extents | 39.5 → 22.5 | 100.7 → 44.8 |

Live-allocated bytes stayed close while the OS measured fewer private resident pages. At the long-run idle checkpoint, anonymous huge-page backing fell from 80 to 34 MiB with the original kernel policy. Sharing arenas reduces allocator metadata and makes pages available to more threads. Dirty-page reuse and the amount of THP backing vary with the workload. Retained extents in the allocator output measure virtual mappings. The PSS, USS and cgroup measurements establish the physical memory change. Native heap stacks included Mesa, image decoding, font and QML compilation paths. Symbol attribution inside stripped libraries is approximate. [jemalloc statistics](https://jemalloc.net/jemalloc.3.html)

A Qt 6.12.1 QML Profiler capture over loopback recorded 726,998 memory events, 20,354 creation ranges and 274 pixmap-cache events. It captured allocations and releases, along with object creation in Dashboard Home, Launcher, Settings, clipboard and the switcher. The uninstrumented replay supplies the longer memory-growth comparison.

## Matched measurements

All memory values are MiB. The unit columns include the Quickshell PID and its children.

| Checkpoint | PID RSS before → after | PID PSS before → after | PID USS before → after | Unit PSS before → after | Cgroup memory.current before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fresh startup, settled | 340.3 → 298.1 | 218.7 → 177.1 | 178.4 → 137.2 | 246.8 → 205.3 | 263.2 → 219.4 |
| After opening and closing major interfaces | 402.6 → 370.9 | 272.8 → 241.4 | 229.1 → 198.6 | 301.0 → 269.6 | 437.7 → 392.1 |
| After 112 cycles and reversals | 387.4 → 343.8 | 260.2 → 217.5 | 217.5 → 175.4 | 288.4 → 245.7 | 423.4 → 359.6 |
| After four minutes of idle | 385.1 → 333.8 | 257.9 → 207.6 | 215.2 → 165.5 | 286.1 → 235.8 | 390.2 → 317.0 |
| Media playing | 395.0 → 344.3 | 265.3 → 215.3 | 222.6 → 172.9 | 292.7 → 242.7 | 438.4 → 366.2 |
| Media paused | 394.2 → 343.5 | 265.3 → 215.5 | 222.4 → 173.2 | 292.7 → 242.9 | 423.2 → 350.5 |
| Light palette with replacement wallpaper | 394.7 → 346.8 | 265.7 → 218.7 | 222.9 → 176.4 | 293.9 → 246.9 | 440.3 → 368.3 |
| Final idle with original wallpaper and Dark | 389.1 → 342.8 | 260.1 → 214.7 | 217.2 → 172.4 | 288.3 → 242.9 | 407.5 → 355.0 |

The highest sampled PSS in the full replay was **285.6 → 242.9 MiB for the PID** and **315.8 → 277.0 MiB for the unit**. The maximum SwapPSS was zero for the PID and unit in both runs. The PSS medians for the first and last cycle blocks were 269.5 and 264.6 MiB before, compared with 230.6 and 224.1 MiB after. Thirty-second medians over the final idle sequence stayed within 257.8–258.0 MiB before and 207.6–212.4 MiB after. The increase on first use and subsequent plateau are consistent with initialized QML and graphics caches plus allocator retention. Longer operation can expose different workload-specific growth.

### Additional output

The comparison used one or two temporary 1080p, scale-1 outputs and sampled at the same 18-second age. The physical output remained connected to the production shell.

| Fixture outputs | Quickshell PSS stock → eight arenas | Service PSS stock → eight arenas | i915 resident stock → eight arenas |
| --- | ---: | ---: | ---: |
| One | 215.1 → 172.3 | 243.2 → 200.4 | 37.1 → 39.6 |
| Two | 226.1 → 192.9 | 254.2 → 221.0 | 56.1 → 49.5 |

Dashboard and Launcher dispatched to the second output. Power, connectivity, launcher, switcher and Island instance counts returned to one per type after that output was removed. Both configurations kept one hotspot worker, one telemetry worker and one PipeWire monitor. After exercising both outputs and removing the second, Quickshell PSS was 250.1 → 241.0 MiB. The higher post-use value includes caches warmed by the preceding interactions.

## Responsiveness and rendering

Cold means the first open on the fresh process. Warm values exclude that first open. The IPC timings include compositor mapping or the synchronous search response.

| Operation | First, ms before → after | Warm median, ms before → after | Warm P95, ms before → after |
| --- | ---: | ---: | ---: |
| Dashboard Home | 34.5 → 26.1 | 27.2 → 25.0 | 31.8 → 31.3 |
| Launcher | 47.8 → 48.3 | 41.0 → 40.9 | 52.0 → 47.1 |
| Launcher search | 34.2 → 29.2 | 30.2 → 28.6 | 36.1 → 29.9 |
| Dashboard System | 48.8 → 48.8 | 30.4 → 28.0 | 35.4 → 34.4 |
| Notifications | 32.7 → 26.8 | 29.3 → 25.6 | 33.5 → 26.3 |
| Power Menu | 30.7 → 31.0 | 30.8 → 30.7 | 31.8 → 31.0 |
| Window switcher | 50.0 → 46.5 | 44.5 → 44.4 | 48.0 → 45.2 |
| Clipboard | 43.6 → 43.4 | 44.3 → 44.2 | 56.1 → 45.7 |
| Settings | 86.5 → 100.3 | 81.7 → 81.1 | 107.8 → 82.1 |

Startup to IPC and Island mapping took 684 → 645 ms. The 125.3-second mixed phase used 9.59 → 9.11 s of Quickshell CPU and 11.91 → 11.29 s of unit CPU, or 9.50% → 9.01% of one CPU core for the unit. Client i915 render time was 2.65 → 2.86 s, equivalent to 2.12% → 2.28% render-engine duty over the phase. One physically implausible Hyprland fdinfo counter jump was excluded from its diagnostic sum. Shell counters had zero such jumps. The 240-second idle windows used 0.059 → 0.233 s of unit CPU and about 0.4 → 0.2 ms of shell render time. Playback and theme changes were short spot checks. Compositor activity varied across runs, including 0.37 → 5.19 s of Hyprland CPU during extended idle.

### Physical presentation at 144 Hz

Values use `wp_presentation` timestamps and hardware refresh sequences in windows up to 450 ms from each trigger. The Dashboard comparison pools two trials of 12 openings for each variant. The Launcher comparison uses 16 openings and closings per variant. The first presented commit can carry the compact capsule or a frame early in the reveal.

| Physical eDP-1 phase | Frame-gap P95 before → after | Frame-gap P99 before → after | Missed refresh slots before → after | Median first presentation, ms before → after |
| --- | ---: | ---: | ---: | ---: |
| Dashboard open | 6.95 → 6.95 ms | 6.95 → 6.95 ms | 17 → 12 | 31.62 → 30.63 |
| Dashboard close | 6.95 → 6.95 ms | 6.95 → 6.95 ms | 10 → 8 | 31.50 → 32.41 |
| Launcher open | 6.95 → 6.95 ms | 13.89 → 13.89 ms | 20 → 16 | 54.59 → 53.28 |
| Launcher close | 13.89 → 6.95 ms | 20.83 → 13.89 ms | 23 → 6 | 32.75 → 30.91 |

The physical Dashboard traces kept the layer width at 1622 px through the expanded and compact buffer requests. Quickshell CPU for the two Dashboard trials totaled 3.18 → 3.04 s, and render-engine time was 1.87 → 1.97 s. Launcher CPU took 1.14 → 0.99 s and render-engine time 0.271 → 0.302 s. These are process totals from short display trials. The frame-gap and median results support retaining the eight-arena setting while small measured GPU time differences remain.

## Deployment and regressions

`config/hypr/scripts/start-rice-shell.sh` sets the allocator default on the service's `run` path. The Dashboard spring, fixed horizontal Island layer, staging, input routing, QML loaders, material shaders, backend processes and theme files keep their existing implementations. Other configurations, including the wallpaper picker, still launch through their existing paths. Spawned processes can inherit the service environment, including its allocator default.

The production service restarted once and reported healthy on PID 56973 with `MALLOC_CONF=narenas:8` and zero automatic restarts. The live check opened Launcher and Power Menu, exercised three Dashboard close/reopen reversals, and verified dismissal-layer release and a return to the compact eDP-1 layer at x=248, width 1622 and height 46. The live startup journal had zero new QML reference, type, binding-loop or configuration-load errors. Hyprland reported zero configuration errors, and the temporary test outputs and units were removed.

The 29 focused startup, telemetry, Dashboard, Island input and motion, Launcher and window-switcher tests passed on both trees. The full suite ran 398 tests on each tree with the same 58 failures and 7 errors by identity. The failures include fixtures with missing Quickshell runtime plugins. The repository validator reported the same existing invalid value at line 4 of `config/matugen/templates/alacritty.toml` in both trees. The startup wrapper passed Bash syntax and the launch checks preserved unset, empty and explicit allocator settings as intended. The pre-existing working-tree entries were preserved.

For live context, the aged pre-deployment session measured 224.8 MiB PID PSS, 239.1 MiB service PSS and 29.7 MiB PID SwapPSS. The selected production build measured 198.6 MiB PID and 229.6 MiB service PSS after settling, and 221.5 MiB PID and 252.5 MiB service PSS after the live smoke test. Both post-restart snapshots had zero SwapPSS. The production snapshots represent different process histories. The matched replay provides the savings figures.

The short allocator comparison produced post-use PSS of 273.5 MiB at stock, 219.3 MiB with four arenas, 231.8 MiB with a per-process THP override and 219.3 MiB with both allocator options. The four-arena experiment reduced PSS by 27.9% at the end of extended idle, and increased Dashboard opening P99 from 6.95 to 13.88 ms in the pooled 36-opening hardware comparison. Missed slots rose from 16 to 32. In the subsequent option screen, the THP override also reached 13.89 ms P99. Eight arenas preserved the original THP policy and delivered the measured savings with more capacity for concurrent allocations.

## Reproduce and roll back

The private on-device run directory is `${RICE_RUN_DIR:?Set RICE_RUN_DIR to the local benchmark directory}`. It contains the active-tree snapshots, raw JSONL samples, allocator and QML profiles, presentation logs, test results, and the guarded copy of the original launcher. Use unique run labels for new trials.

```bash
run="${RICE_RUN_DIR:?Set RICE_RUN_DIR to the local benchmark directory}"
cd "$run"
dbus-run-session -- python3 benchmark.py repeat-before stock --extended 240 --qsg
dbus-run-session -- python3 benchmark.py repeat-after candidate --extended 240 --qsg --malloc narenas:8
python3 summarize.py repeat-before repeat-after
python3 breakdown.py repeat-before repeat-after
python3 frame-summary.py o-home-base p-home-eight q-home-base v-home-eight r-launch-base v-launch-eight
```

For a fresh presentation replay, use the logged-in Wayland session. The temporary test panels map on eDP-1 and use private state.

```bash
dbus-run-session -- python3 bench-extra.py repeat-frames-before stock --wrapper --physical --present --frames home --warm 11 --settle 5
dbus-run-session -- python3 bench-extra.py repeat-frames-after candidate --wrapper --physical --present --frames home --warm 11 --settle 5
python3 frame-summary.py repeat-frames-before repeat-frames-after
```

The main and extended measurements used one virtual output for the fixture, the duplication tests used up to two and the pacing runs used the real 144 Hz output. Hardware mixed-DPI and a second physical monitor remain unmeasured. The media workload covered a single controlled track and the settlement period lasted four minutes.

```bash
python3 "$run/deploy.py" rollback
systemctl --user restart rice-shell.service
pid="$(systemctl --user show rice-shell.service -p MainPID --value)"
quickshell ipc --pid "$pid" prop get rice status
hyprctl configerrors
```

The rollback compares the current launcher to the deployed version before restoring the byte-for-byte backup. It leaves other local edits in place.

## Prior reports

- [dynamic-island-dashboard-followup.md](https://chatgpt.com/library?file_id=libfile_cbbaed3d921c8191877346cd758082a7&account_id=personal)
- [idle-performance-report.md](https://chatgpt.com/library?file_id=libfile_90791fb09b1c8191a4e9b100173c6eb8&account_id=personal)
- [liquid-glass-performance.md](https://chatgpt.com/library?file_id=libfile_fde3_f-3470144fb70c8191acffd100b1a2707f_9362e8420de08191b91c43878c8d93fe&account_id=personal)
