# Launcher Optimization Implementation Plan

> **For Antigravity:** REQUIRED WORKFLOW: Use `.agent/workflows/execute-plan.md` to execute this plan in single-flow mode.

**Goal:** Make the current Quickshell launcher faster to scan and more predictable without changing its visual world or adding dependencies.

**Architecture:** Keep provider and view boundaries intact. Preserve the existing search scorer, keep zero-state MRU ordering stable, and leave the existing Ctrl-K action shortcut intact. Use the existing focus token to make the selected row easier to scan.

**Tech Stack:** Quickshell 0.3.1, Qt QML, JavaScript, Node.js self-check.

---

### Task 1: Lock ranking and suggestion behavior with a focused self-check

**Files:**
- Create: `config/quickshell/rice-shell/launcher/LauncherSearch.test.mjs`

**Step 1:** Write a small Node test that evaluates `LauncherSearch.js` in a VM and checks exact, prefix, and recency-aware query ranking.

**Step 2:** Run `node config/quickshell/rice-shell/launcher/LauncherSearch.test.mjs` and confirm it fails only if the expected ranking contract is absent.

### Task 2: Preserve MRU order in zero-state suggestions

**Files:**
- Modify: `config/quickshell/rice-shell/launcher/Launcher.qml:249-267`

**Step 1:** Remove the frequency sort that reorders the already-MRU `store.recents` list.

**Step 2:** Run the self-check and inspect the diff for unrelated changes.

### Task 3: Improve selected-row affordance

**Files:**
- Modify: `config/quickshell/rice-shell/launcher/Launcher.qml:1363-1372`

**Step 1:** Use `Tokens.accent_focus` for the selected-row border while preserving the existing fill, motion, and Ctrl-K action shortcut.

**Step 2:** Run `qmllint` and the Node self-check.

### Task 4: Runtime verification

**Files:**
- Verify: `config/quickshell/rice-shell/launcher/Launcher.qml`
- Verify: `config/quickshell/rice-shell/launcher/LauncherSearch.js`

**Step 1:** Restart the active rice-shell Quickshell config in foreground mode long enough to capture stderr.

**Step 2:** Report only errors and warnings, then inspect the final diff and existing uncommitted files.
