# Niri ideas for this Hyprland rice

## Findings

- Niri's default config exposes a hotkey overlay on `Mod+Shift+Slash`. This rice already has a searchable keyboard-shortcuts page in Rice Settings, so the equivalent is a bind that opens `keyboard#shortcuts` through the existing shell IPC. [Niri default config](https://github.com/niri-wm/niri/blob/7ad955d730e45ebe9eb1401e8101018522630cbb/resources/default-config.kdl#L373)

- Niri uses dynamic workspaces, named workspace routing, centered columns and preset widths. Hyprland has different layout and workspace primitives, and this rice already keeps persistent workspaces, app rules, a workspace strip and a window switcher. Porting the column model would duplicate those surfaces without preserving niri's compositor behavior. [Niri workspaces](https://niri-wm.github.io/niri/Workspaces.html), [Niri layout](https://niri-wm.github.io/niri/Configuration%3A-Layout.html)

- Niri's release binds, locked media keys and inhibit handling map cleanly to Hyprland flags. The current binds already use `locked` and `repeating` for media and brightness controls, so no second control path is needed. [Niri key bindings](https://niri-wm.github.io/niri/Configuration%3A-Key-Bindings.html), [Hyprland bind flags](https://wiki.hypr.land/Configuring/Binds/)

- Niri's systemd idle example and portal mapping are useful references, but this host already runs the packaged `hypridle` unit and an active Hyprland portal stack. Adding another idle unit or portal backend would create competing ownership. [Niri systemd setup](https://niri-wm.github.io/niri/Example-systemd-Setup.html), [Niri portals](https://github.com/niri-wm/niri/blob/7ad955d730e45ebe9eb1401e8101018522630cbb/resources/niri-portals.conf)

- Other Hyprland rice projects commonly expose a shortcut sheet or workspace overview. Reusing the existing Settings route keeps the same bindings source and avoids a second overlay implementation. [end-4/dots-hyprland](https://github.com/end-4/dots-hyprland), [JaKooLit/Hyprland-Dots](https://github.com/JaKooLit/Hyprland-Dots)

- `awesome-niri` lists session managers such as `niri-session-manager` and `nirinit`, run-or-raise via `niri-ror`, scratchpads, PIP helpers, workspace minimaps and screen-time tools. This rice already has automatic session restore, a special-workspace scratchpad, PIP rules, a workspace preview strip and a unified shell, so adding those projects would duplicate existing owners. [awesome-niri](https://github.com/niri-wm/awesome-niri/blob/e2d417cda63978fcf1495db57f368a9cfa568646/README.md)

- PWSW/NASW is the clearest remaining gap. It routes PipeWire audio by active app or window and supports Hyprland foreign-toplevel events. The current rice exposes manual sink/source selection through Audio.qml and uses native `wpctl`, but has no per-window routing policy. This is a candidate only for a multi-output workflow. [PWSW](https://github.com/ledati16/pwsw), [awesome-niri NASW entry](https://github.com/niri-wm/awesome-niri/blob/e2d417cda63978fcf1495db57f368a9cfa568646/README.md#system-integration-and-automation)

- Stasis adds media-aware and app-specific idle inhibition. The current idle path already honors D-Bus and systemd inhibitors, so Stasis would be a replacement with a larger dependency surface, not an additive optimization. Consider it only if fixed timeouts are demonstrably wrong during media or games. [Stasis](https://github.com/saltnpepper97/stasis), [hypridle.conf](../../config/hypr/hypridle.conf)

- niri-session-manager does not preserve geometry yet. Its README lists window size and placement as future work. nirinit restores workspace, output and window size, but has no absolute position because niri's compositor owns the scrollable layout. Neither project fixes exact Hyprland tile positions. [niri-session-manager](https://github.com/MTeaHead/niri-session-manager/blob/2d9ae35bb654ad0cdc5f646e5fee446bf3af083c/README.md), [nirinit](https://github.com/amaanq/nirinit/blob/8c50dbe6c803d2c8ede6f31e243ce9543802bc83/README.md)

## Change

`SUPER+SHIFT+/` now opens Rice Settings at the keyboard-shortcuts page. The bind uses the existing `qsRice` IPC path and has a description so the shortcut page can identify it.

Session restore now keeps tiled windows in a workspace that also contains a saved fullscreen window. It temporarily removes the fullscreen state, restores the tiled split geometry, then reapplies fullscreen. The old path discarded that whole workspace and produced `guard-view` followed by `no-layout`.

## Deferred

- Previous-workspace navigation is worth testing on the live Hyprland instance before adding a new binding because `SUPER+Tab` is already owned by the window switcher.
- Dynamic screencast targets, AccessKit announcements and niri's scrollable-column actions are compositor-specific and are not copied into this Hyprland config.
- A run-or-raise helper remains optional. The current launcher and app-specific binds already provide the normal entry points, so no process-matching daemon is added.

## Verification

- `python3 -m unittest tests.test_session_restore -q`, `cargo test --manifest-path rust/desktop/Cargo.toml --quiet`, Rust release build, native/Python session parity, syntax checks and `git diff --check` pass.
- The live compositor accepted `hyprctl reload config-only`, reported no config errors, and lists the new `slash` bind with description `Open keyboard shortcuts`.
- The updated restore binary is installed at `~/.local/lib/rice-shell/rust-backends/rice-desktop`; the previous binary is backed up under `~/.local/state/rice-backups/`. The running `rice-desktop.service` was left untouched.
