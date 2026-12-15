# Liquid Glass rendering performance

Measured on 9 December 2026 (Vietnam time) on the live `local/rice-live` checkout based on `4cf1d39`. CachyOS, Hyprland 0.57.2, Quickshell 0.3.2, Qt 6.12.1, Mesa 26.3.1, Core i5-11400H, Intel UHD Tiger Lake GT1, 8 GB RAM. The built-in eDP-1 display ran at 1920 × 1080 and 144.005 Hz. Qt Quick used its OpenGL RHI on the Intel GPU.

The deployed changes reduced Quickshell render-engine time by **14.2%** during the repeated Dashboard sequence on eDP-1, from **866.9 to 743.7 ms** per trial. Opening P95/P99 were 6.95/13.89 ms in both versions. Opening missed refresh slots fell from 22 to 17 over 12 openings. The full six-phase sequence recorded 62 versus 64 missed slots, so the measurements establish reduced render cost and comparable overall pacing. The graphics trace also verified the removal of a duplicate 944 × 640 wallpaper allocation and its framebuffer copy. The sampled capsule center stayed within 1 px during closing and reversal.

## Pipeline audit

| Path | Observed behavior |
| --- | --- |
| Dashboard and Dynamic Island | The live Island passes `wallpaperStrength: 0`. The fill and frame come from the existing QML rectangle, Hyprland's blur and the rim shader. The shader samples the decoded wallpaper once per fragment where the bevel has a positive refraction weight. For a full-size dashboard the draw quad also covered a large interior below the reflection where the fragment shader discarded pixels. |
| Wallpaper strip and frosted body | The strip helper has a null source on the live Island. Its nine-tap body and three-tap chromatic bevel remain available for a nonzero wallpaper weight. The separate frosted-body fixture exercised both. |
| Wallpaper source | The live direct sampler uses a revisioned file URL and asynchronous decoding. The capture showed one padded 944 × 640 upload into a 2048 × 1024 Qt texture atlas for the current photograph. Qt then allocated a standalone 944 × 640 RGBA texture and attached an FBO to copy the atlas entry out. The wallpaper path and hash continue to drive invalidation when a transaction replaces the file. |
| Other GlassSurface callers | Tray context menu, Connectivity Center, desktop-control drawer, Power Menu, Window Switcher and Clipboard History use the default rim and tint without an active wallpaper sampler. Their activation stays owned by the respective popup, drawer or dialog. |
| Top bar and Launcher | The bar uses a gradient and compositor popup blur. Launcher uses a tinted rounded rectangle, a rectangular shadow and its own Hyprland blur layer. Both are outside the GlassSurface shader. |
| Compositor and buffers | The tracked `rice-island` and `rice-launcher` blur rules already use xray. A fullscreen dismissal surface accounts for separate DMA-BUFs on Dashboard opening. Client fragment savings and compositor GPU time are measured independently. |
| State and binding activity | Surface size, radius, origin and panel weight follow the current morph. The live Island's wallpaper-hover shader input is inactive. The idle fixture submitted zero pixel commits in every measured A/B run after settling. The corresponding live process used 0.084 ms of render-engine time in 30.06 s before any edits. |

The original `.qsb` rebuilt byte-for-byte from the checked-out fragment shader with Qt Shader Baker 6.12.1. The pack contains SPIR-V, GLSL ES 100 / GLSL 120 / GLSL 150, HLSL and MSL. Conditional paths were inspected against the actual QML callers. Shader size or static texture instruction count alone cannot attribute GPU time.

## Implemented changes

All implementation paths below are relative to `config/quickshell/rice-shell/theme/`.

| File | Change |
| --- | --- |
| `GlassSurface.qml` | Selects a 4 × 1 mesh with a custom vertex shader for the wallpaper-refraction-only path. The single draw stays active during both expansion and contraction. It retains the default quad for other callers. |
| `glass-rim.vert` and `glass-rim.vert.qsb` | Generates matching outer and inner contours with continuous texture coordinates. Small capsules collapse the cutout to a point. The inner contour starts after the maximum corner/rim inset and below the top reflection, where the existing fragment shader would discard. For a 1040 × 552 panel with a 32 px radius, the cutout covers about 59% of the expanded shader quad. |
| `glass-rim.frag` and `glass-rim.frag.qsb` | Use Qt's supplied atlas sub-rectangle for the direct wallpaper sampler. The existing clamped UV, bevel, blend and colour calculations stay in use. The QML URL revision is 9. Both deployed shader packs matched fresh builds byte for byte. |

The active configuration symlink already resolved to the requested checkout. Candidate tests used byte copies of the active dirty tree so the prior Dynamic Island, Dashboard and telemetry work was included. Deployment checked the three pre-existing file hashes and replaced only the five theme files above.

## Measurements

`drm-engine-render` was sampled from each process's `/proc/PID/fdinfo` and deduplicated by DRM client ID. CPU values are process CPU time. PSS comes from `smaps_rollup` and resident graphics memory comes from the i915 client counter. Graphics memory in that counter is shared system memory. The GL allocation probe intercepts Qt's resolved OpenGL functions. It ran separately from the presentation measurements. [Linux DRM accounting](https://docs.kernel.org/gpu/drm-usage-stats.html) · [Qt ShaderEffect texture atlases](https://doc.qt.io/qt-6/qml-qtquick-shadereffect.html)

The isolated native shell ran the existing Island, Dashboard and spring on eDP-1. The preloaded Wayland probe associates `wp_presentation` feedback with buffer commits and counts gaps from hardware presentation sequences. Opening windows cover up to 450 ms after each trigger, shortened by the next trigger. Steady drawing continuously morphs a full-size GlassSurface for 780 animation steps, using identical geometry and visual parameters in each trial. The live two-output IPC checks measure compositor mapping and input release, including IPC overhead. [Wayland presentation feedback](https://wayland.app/protocols/presentation-time)

### eDP-1 Dashboard sequence, two trials each

Each trial includes 3 cycles with normal opening and closing, a close interrupted by reopening, a reopen near buffer release and a rapid close. Table values use the mean of the two trials unless otherwise indicated.

| Metric | Baseline | Deployed shaders |
| --- | ---: | ---: |
| Quickshell render engine per trial | 866.9 ms | **743.7 ms** |
| Quickshell CPU per trial | 1,670 ms | 1,585 ms |
| Hyprland render engine per trial | 3,728.5 ms | 3,698.8 ms |
| Hyprland CPU per trial | 980 ms | 960 ms |
| Quickshell PSS median range | 204.2–204.5 MiB | 203.9–208.6 MiB |
| Quickshell PSS peak range | 209.2–209.9 MiB | 209.5–214.5 MiB |
| DRM resident memory peak range | 94.1–96.0 MiB | 86.9–92.1 MiB |
| DMA-BUF allocations per trial, compact / dismissal / expanded | 22 / 24 / 18 | 22 / 24 / 18 |
| Idle renders and measured render-engine time in fixture idle windows | 0 commits, 0 ms | 0 commits, 0 ms |

| Phase | P95 baseline → deployed | P99 baseline → deployed | Missed refresh slots baseline → deployed |
| --- | ---: | ---: | ---: |
| Open | 6.95 → 6.95 ms | 13.89 → 13.89 ms | 22 → 17 |
| Normal close | 6.95 → 6.95 ms | 13.89 → 13.89 ms | 14 → 15 |
| Close before reversal | 13.89 → 13.89 ms | 20.84 → 20.83 ms | 11 → 13 |
| Reopen during close | 6.95 → 6.95 ms | 13.89 → 13.89 ms | 7 → 9 |
| Reopen near release | 13.89 → 13.89 ms | 20.83 → 20.83 ms | 7 → 6 |
| Rapid close | 6.95 → 6.95 ms | 6.95 → 13.89 ms | 1 → 4 |

Median trigger-to-first-presented commit was 17.40 → 17.97 ms for opening and 16.37 → 16.97 ms for normal close. The first presented commit can still carry the compact capsule. The 6.944 ms hardware period is the target, with multi-refresh gaps remaining in some short and reversed transitions.

### Steady glass and allocation attribution

In two matched bare-panel trials on eDP-1, the mesh alone reduced Quickshell render time from 599.5 to 396.5 ms on average for roughly 780 applied animation steps per trial. P95 and P99 were 6.95 ms and missed slots were zero in both versions. CPU averaged 325 → 340 ms. This fixture isolates the mesh; the repeated Dashboard sequence above evaluates both deployed changes together.

| Texture diagnostic | Baseline | Deployed shaders |
| --- | ---: | ---: |
| Observed GL image allocations | 4 | 3 |
| Observed texture sub-image uploads | 7 | 7 |
| FBO attachments for wallpaper extraction | 1 | 0 |
| Duplicate 944 × 640 RGBA wallpaper storage | 2.30 MiB of texels | 0 |
| Peak DRM resident bytes reported by the driver | 45.47 MiB | 42.35 MiB |

The probe saw padding uploads to the atlas in both runs. It saw no extra image allocations during the steady morph after the initial wallpaper upload. Actual allocations can be rounded up by the driver.

### Live interaction

The six-cycle two-output workload covered Dashboard open, input release, rapid re-open, Launcher open, hover capture, Escape and Power Menu open/close. Median Dashboard layer mapping was **28.40 → 29.97 ms**. Median dismissal-layer release was **22.80 → 20.60 ms**. Median Launcher layer mapping was **51.93 → 46.98 ms**. These measurements include the shell IPC and compositor polling. Launcher and compositor CPU can vary with desktop state, and these spot latency differences do not establish an independent Launcher speedup.

On the real live service with both panels closed and only eDP-1 connected, the 30-second sample took **0.084 → 0.000 ms** of Quickshell render-engine time and **10 → 0 ms** of process CPU time at tick resolution. End-of-window PSS was **306.2 → 303.5 MiB**. The two idle samples indicate low activity at both points, with their small differences subject to system activity and sampling resolution.

## Visual and functional verification

The GPU-rendered visual fixture sampled 11 settled or representative in-flight geometries in each of three states. The states were Dark with the original wallpaper, Dark after an atomic wallpaper replacement plus hash change, and Light. It checked the same active shader for the panel, an explicit wallpaper body surface and a generic rim-only surface. Palette and wallpaper changes exercised the actual `FileView` watcher in an isolated XDG configuration. The wallpaper and theme transactions used scratch copies. The virtual output was removed at the end of the live tests.

- **Controlled screenshots.** Of the 33 pairs for the deployed shaders, 17 were pixel-identical. Across all 33 pairs, 132 pixels changed, with a maximum difference of 1/255 in any channel. The 1040 × 552 Dark and Light states were included, along with pre-expansion, contraction and reversal geometry. The atlas-only control differed by seven pixels at the same maximum. The wallpaper replacement changed the bevel sampling in both versions, and the following Light phase used the new wallpaper hash.
- **Actual shell captures.** The settled Launcher and the Launcher with hover were pixel-identical between versions. The hover capture differed from the settled capture, confirming the hover rendered. The live Dashboard screenshots differed within the content area. The controlled screenshots are the comparison for the material itself. Captures are in `capture-base/`, `capture-mesh-atlas/` and the `actual-*` PNGs under the run directory.
- **Closing geometry.** The compositor crop detected the capsule-center marker in 451 baseline frames and 478 candidate frames across normal closing, short reversal and reopen near release. All detected markers were at x=959 on the 1920 px test output. The capture cadence is lower than the hardware presentation probe, so this is a sampled visual check. The physical presentation fixture requested a 1622 px span throughout. After reload, the live eDP-1 layer reported x=248 and width=1622 at rest and returned to height=46. The production layer also passed the same open/close and reversal assertions on the virtual output.
- **Two outputs.** The physical output stayed at 144.005 Hz. Dashboard and Launcher dispatched to the focused virtual output at scales 1 and 1.25. The physical output did not acquire the virtual Dashboard's dismissal layer. The virtual output was removed and eDP-1 was again the sole focused output.
- **Tests and reload.** The 13 focused tests passed, including 144 Hz spring progression, interrupted morph, drawer offset, input mask, reduced motion, Home staging and idle telemetry. Full runs executed 398 tests before and after with the same 58 failures and 7 errors by identity. Baseline failures include missing Quickshell plugins in some fixtures. The repo validator also reports the existing invalid value in `config/matugen/templates/alacritty.toml`. All changed text files passed whitespace checks. The file watcher reloaded Quickshell, IPC became ready on PID 1204, and the unit remained active with zero restarts. Hyprland reported no config errors. The post-reload log showed no new shader, QML reference, type or binding-loop errors.

## Experiments and limits

- The early GLSL exit preserved the captured pixels and reduced mean client render time modestly in its A/B series. Ordinary-close missed slots rose from 20 to 58 and the interactive P99 was less stable. This variant was rejected.
- Four separate ShaderEffects trimmed the same transparent interior. They consumed 1,480–1,573 ms of client render time in the long sequence and 3,400–3,870 ms of client CPU time, versus 1,683–1,778 ms GPU and 2,990–3,140 ms CPU in the first three baselines. The additional draw items and binding work made the multi-pass approach a poor trade-off.
- Precomputing wallpaper blur would add a cache for an inactive live body path. The active bevel needs the sharp wallpaper. Render-scale reductions, permanently retained layer buffers, global GPU setting changes and compositor blur changes were excluded by the visual and geometry requirements.
- Background activity varied across trials. Compare client and compositor numbers separately. Aggregate client GPU time includes scene-graph work outside the glass draw. PSS includes QML, allocator and graphics-driver state. The OpenGL trace counts the allocation APIs observed by the probe, and the Wayland probe counts DMA-BUF create requests. Neither is a driver-wide allocation inventory.
- One physical 144 Hz output was available. The second output was virtual. Its presentation feedback lacked hardware sequence values, so frame-pacing claims refer only to eDP-1. Synthetic frame rendering isolates the material cost. A long compositor workload, a second physical display and exhaustive combinations of colour management and scaling remain unmeasured.

## Reproduce and roll back

Raw logs, captures, baselines and probe code are in `${RICE_RUN_DIR:?Set RICE_RUN_DIR to the local benchmark directory}` on the device. Re-run from the existing Wayland session while panels are closed and the hardware refresh is 144 Hz. Use an isolated copy of the dirty checkout so its local untracked shaders and prior animation fixes are included. The probes add tracing overhead, which is equal within an A/B series.

```bash
run="${RICE_RUN_DIR:?Set RICE_RUN_DIR to the local benchmark directory}"
python3 "$run/analyze.py" final-base-1,final-base-2 final-combined-1,final-combined-2
python3 "$run/analyze.py" steady-base-1,steady-base-2 steady-mesh-1,steady-mesh-2
rg '^GLALLOC' "$run/diag-base.log" "$run/diag-combined.log"
```

The physical benchmark command is `RICE_BENCH_OUTPUT=eDP-1 python3 "$run/measure.py" LABEL TREE`. Use `empty-base` and `final-mesh-atlas` as the matching trees. Use a fresh virtual output named `rice-glass-bench` for `visual.py base mesh-atlas` and the IPC smoke script. The trials recorded in this report are preserved under their original labels.

To rebuild the assets from the repository's theme directory, run the following with Qt Shader Baker 6.12.1.

```bash
/usr/lib/qt6/bin/qsb --qt6 -b -o glass-rim.vert.qsb glass-rim.vert
/usr/lib/qt6/bin/qsb --qt6 -o glass-rim.frag.qsb glass-rim.frag
```

The guarded rollback is `python3 "$run/apply.py" mesh-atlas rollback`. It first compares the current theme files to the deployed bytes and restores the saved copies only if they match. Rollback removes the two new vertex files. Use the existing Rice Shell IPC to reload after a rollback if the normal file watcher has not already reloaded.
