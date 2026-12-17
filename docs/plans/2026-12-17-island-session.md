# Island Session Implementation Plan

**Goal** — Make the five session choices legible and safe to navigate, expose them from Control Center and distinguish muted sound from zero volume.

**Architecture** — Keep routing and open-window data in `config/quickshell/rice-shell/shell.qml`, transient state in `dashboard/PowerMenu.qml` and presentation in Island. Exercise production QML with the existing Qt harness and replace session commands in tests.

**Tech Stack** — Quickshell, Qt Quick, Hyprland, Python unittest, Qt Test.

## 1. Selection and confirmation

- [x] Extend `tests/test_dashboard_motion.py` and check that numeric selection, directional navigation, cancellation on focus change and window context fail on the old menu.
- [x] In `config/quickshell/rice-shell/dashboard/PowerMenu.qml` make 1–5 select only. Preserve neutral re-entry. Show single focus, Esc and Enter guidance, stable countdown space and accessible names. In `shell.qml` bind the count only while the menu is open.
- [x] Run `python3 tests/run_tests.py performance` and verify that no real process handles test actions. Inspect light, dark, narrow and reduced-motion states.

## 2. Control Center

- [x] In the same Qt harness exercise the Control Center power button and confirm the old dashboard has no such action.
- [x] Forward `requestPowerMenu` from `config/quickshell/rice-shell/dashboard/Dashboard.qml` through `island/Island.qml` to `shell.qml` and call `root.togglePowerMenu(modelData)`. Keep responsive header actions usable.
- [x] Run `python3 tests/run_tests.py smoke` and the Qt harness. Confirm the menu replaces the dashboard and Esc releases focus.

## 3. Audio feedback

- [x] In the Qt harness compare silent, muted, boosted, brightness and microphone events before and after the change.
- [x] Bind mute feedback in `config/quickshell/rice-shell/island/Island.qml` to the existing volume event and mute state. Check both inline and compact presentations.
- [x] Run `python3 tests/run_tests.py performance` and `tests/run_headless.sh full`. Review only the differences from the original snapshot, apply the verified files, check IPC, panel rendering and `hyprctl configerrors`, record evidence and request normal shutdown.

## Verification on 2026-12-17

- Both runs of `tests/run_headless.sh full` passed syntax validation, 24 Matugen renders and 881 of 884 test cases. Three skipped cases passed separately. The literal launcher argument and recorder finalizer tests used the user systemd manager with temporary scripts. The native drag cancellation test used Hyprland 0.57.2 nested in headless labwc.
- The 60 smoke tests and 59 Qt motion tests passed. Real controls with mock commands covered five actions, stale and repeated key events, focus, unavailable actions, timeout, session preparation and recovery. The 464 × 173 menu keeps its size during confirmation. Checked dark, light, reduced motion, and widths of 320 and 234 logical pixels.
- In nested Hyprland, a single virtual keyboard with symbol resolution sent Super+Alt+C, 5, Enter, Left and Escape. The menu opened neutral, armed Shut down, cancelled on navigation and closed. Super+X and a pointer click on the Control Center power button opened the same neutral menu. Closing a test window changed the counter from one to zero. Simulated audio signals produced Muted, 0% and 125%.
- On the locked 1920 × 1080 desktop, Rice Shell reloaded without a restart. The live binding remained Super+Alt+C, IPC status was ok and `hyprctl configerrors` was empty. Two IPC open/close cycles changed the Island layer height from 46 to 211 and back to 46. The outside-click layer disappeared before the animation buffer shrank. The lock remained active throughout. Physical keyboard input and additional physical monitors were not tested.
