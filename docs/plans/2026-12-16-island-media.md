# Rice Dynamic Island Implementation Plan

**Goal** — Match the approved cover tint, seek preview and button hints without changing global Rice styling.

**Architecture** — The Island owns its preview and input lifetime. Keep Media as the sole playback owner, preserve reduced motion and efficiency settings, and exercise the real Qt controls in isolation.

**Verification** — Qt Quick, Quickshell, Python unittest, Qt Test and an isolated Hyprland session.

---

1. Snapshot the current live `config/quickshell/rice-shell/island/Island.qml` and render the original compact, expanded and pinned states. Verify `python3 -m unittest discover -s tests -p 'test_island*.py' -q`.
2. Cover the palette fallback, track switch and inactive case in an isolated fixture. Apply the artwork color to the existing shelf and waveform in `Island.qml`. Check dark, light and no-cover renders.
3. Exercise hover, drag, cancel and keyboard paths in `tests/test_dashboard_motion.py`. Integrate the timeline, keep-alive and action feedback in `Island.qml`. Check that changing the player or track never commits a stale seek.
4. Run `bash tests/run_headless.sh full`, inspect renders, check the diff against the snapshot, then apply only the verified Island changes to the active checkout. Confirm that the shell loads and check `hyprctl configerrors`. Record rollback and test results.
