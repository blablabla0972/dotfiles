# Control Center media redesign Implementation Plan

> **For Antigravity:** REQUIRED WORKFLOW: Use `.agent/workflows/execute-plan.md` to execute this plan in single-flow mode.

**Goal:** Give the Control Center media card a spacious reference-inspired split layout inside its existing Home slot while preserving the grid, MPRIS controls, and accessibility behavior.

**Architecture:** Keep the dashboard frame and Home grid unchanged. Change only `PlayerCard.qml`'s internal layout and presentation, reusing the current tokens, controls, seek implementation, and service API. Do not add a new component or dependency.

**Tech Stack:** Quickshell, Qt Quick/QML, Qt Quick Layouts, existing Python `unittest` and tracked-source validator.

---

### Task 1: Lock the approved media-card layout contract

**Files:**
- Modify: `config/quickshell/rice-shell/dashboard/PlayerCard.qml:15-603`
- Test: `tests/test_dashboard_home_redesign.py:35-53`
- Test: `tests/test_dashboard_control_motion.py:19-235`

**Step 1: Add source contracts for the layout states**

Extend the focused home redesign test with assertions for the approved two-column breakpoint, bounded artwork maximum, and the existing transport/seek contracts. Add native QML checks in `test_dashboard_control_motion.py` for stacked narrow sections and left-artwork/right-controls wide placement. Keep source contracts for static relationships and native checks for actual layout geometry.

**Step 2: Run the focused test and confirm the new contract fails**

Run:

```bash
python3 -m unittest tests.test_dashboard_home_redesign -q
```

Expected: FAIL only on the new layout contract.

**Step 3: Implement the minimum QML layout change**

Keep all media service calls and seek handlers. Change only the card composition so artwork, metadata, seek, transport, and footer occupy deliberate regions in the existing slot. Use one column below the media breakpoint, cap artwork near 220 px, and keep optional controls capability/state gated.

**Step 4: Run the focused media and QML contract tests**

Run:

```bash
python3 -m unittest tests.test_dashboard_home_redesign tests.test_dashboard_control_center tests.test_media_queue_qml -q
```

Expected: PASS, or only the repository's pre-existing optional `qml6` skip. A failure involving a changed object name, accessible label, or seek capability is a regression.

**Step 5: Commit the geometry change**

git add config/quickshell/rice-shell/dashboard/PlayerCard.qml tests/test_dashboard_home_redesign.py
git commit -m "feat: redesign control center media card"
```

### Task 2: Validate the isolated rice change

**Files:**
- Inspect: `config/quickshell/rice-shell/dashboard/Home.qml`
- Inspect: `config/quickshell/rice-shell/dashboard/PlayerCard.qml`

**Step 1: Run the tracked-source validator**

Run:

```bash
python3 tests/validate.py 2>&1 | grep -E '(^ERROR|^FAIL|Traceback|AssertionError)' || true
```

Expected: no error lines. Preserve any unrelated pre-existing failures in the final report.

**Step 2: Run the focused dashboard suite with failures only**

Run:

```bash
python3 -m unittest discover -s tests -p 'test_dashboard*.py' -q 2>&1 | grep -E '(^ERROR|^FAIL|Traceback|FAILED|Ran )' || true
```

Expected: no new failures. Passing-test output stays suppressed.

**Step 3: Preview only from the isolated worktree when authorized**

Use the repository's documented isolated command:

```bash
qs -p config/quickshell/rice-shell
```

Check a wide desktop, a 1280 logical-width desktop, a narrow viewport, empty media, long title, missing artwork, and reduced-motion mode. Stop the isolated instance after inspection. Do not install, reload, or alter live symlinks.

**Step 4: Review the final diff**

Run:

```bash
git diff --check HEAD~2..HEAD
git status --short
```

Expected: only the approved PlayerCard and focused test changes are committed. Keep unrelated dirty files out of the commits.
