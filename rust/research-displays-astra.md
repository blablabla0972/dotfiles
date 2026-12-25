# Display backend research (GPT-6.3 Astra)

## Current contract

`settings/displays.py` treats `hyprctl -j monitors` as a JSON array and validates unique monitor `name` values. A preview records a 24-hex token, Hyprland instance signature, topology and target EDID identity, old/new Lua rules, and SHA-256 revisions. It applies an ephemeral rule with `hyprctl -r eval 'hl.monitor({...})'`, polls until the monitor matches, then arms a `systemd-run --user` timer. `keep`, `revert`, `recover`, topology changes, session changes, timeout, config errors, and revision conflicts are explicit state transitions. Persistent output is the sorted ASCII `hl.monitor(...)` journal `hypr-overrides.lua`; pending state is `display-preview.json`.

`DisplayInventory.qml` is a read-only presentation of `Registry.displayLayouts(monitors)`. It exposes output selection, refresh, resolution, refresh rate, scale, position, VRR and orientation. It does not own rollback or mutate monitor state.

`tests/test_display_recovery.py` covers preview confirmation, timeout rollback, unconfirmed rollback retaining the journal for retry, external topology/display changes, Lua startup rule validation, and atomic/conflict-safe persistence patterns.

## Primary IPC evidence

Hyprland’s official wiki documents `hyprctl -j monitors` for JSON monitor inventory and `hyprctl eval '<Lua>'`, which returns `ok` or an error. The `r` flag forces state refresh after commands. The same wiki documents the raw socket contract as `[flags]/command args` on `.socket.sock`, with `j/monitors` as the JSON equivalent, and warns that connections are synchronous and must be closed.

* Sources: [hyprctl documentation](https://github.com/hyprwm/hyprland-wiki/blob/main/content/configuring/core/advanced-configuration/using-hyprctl.md), [IPC documentation](https://github.com/hyprwm/hyprland-wiki/blob/main/content/ipc/_index.md).

Exact commands used by the Python backend are therefore:

```text
hyprctl -j monitors
hyprctl configerrors
hyprctl -r reload                 # expected stdout: ok
hyprctl -r eval 'hl.monitor({...})' # expected stdout: ok
```

The monitor JSON fields relied upon are `name`, `make`, `model`, `serial`, `width`, `height`, `refreshRate`, `scale`, `x`, `y`, `transform`, `disabled`, `dpmsStatus`, `mirrorOf`, `vrr`, `currentFormat`, `colorManagementPreset`, `sdrBrightness`, `sdrSaturation`, and `availableModes`. These field names are compatibility assumptions and must be integration-tested against the deployed Hyprland version.

## GitHub comparison

[`ngamber/hypr-persist`](https://github.com/ngamber/hypr-persist) is a Rust daemon for application/session persistence. Its README and `Cargo.toml` show Tokio, Serde/JSON, Clap, signal handling, and mock IPC tests. Its command contract is `save [name]`, `restore [name]`, `list`, `delete <name>`, `resolve <class>`, and `status`. It does not implement monitor preview, EDID identity, transactional config revisions, or rollback. It is useful evidence for async daemon structure and testable IPC boundaries, not a drop-in display implementation.

The repository name `hyprland-rs/hypr-persist` currently resolves via GitHub search to no repository. The active matching project is `ngamber/hypr-persist`; this distinction should be recorded before adopting it as a dependency.

## Portability decision

Exact parity is **not safe as a direct port yet**. The workspace is a Cargo virtual workspace with members `telemetry`, `clipboard`, `launcher`, `hotspot`, `io`, `theme`, and `desktop`, and no display backend member. The behavior can be ported safely as a new small member only after pinning the Hyprland JSON schema and preserving the existing journal/lock/revision protocol. Replacing it with `hypr-persist` would lose required transactional semantics.

Required dependencies for a minimal Rust member are `serde` with derive, `serde_json`, and standard-library process/filesystem/time primitives. Add `sha2` only if parity requires the current SHA-256 revision format. Tokio, Clap, and signal-hook are optional. `systemd-run` remains an external runtime contract. A direct Unix socket client is optional because `hyprctl` already supplies the documented command interface.

## Minimal migration sequence

1. Add one `display` Cargo member and model only the validated monitor fields, rules, pending journal, and result JSON.
2. Implement bounded `hyprctl` execution with captured stdout, timeout, size limit, UTF-8/JSON validation, and exact `ok` checks.
3. Port `topology`, identity, mode/scale validation, and `matches` unchanged in meaning. Keep ASCII deterministic rule serialization.
4. Port `begin`, `verify_rule`, `revert`, and `execute` as one state machine. Preserve create-only pending writes, directory fsync, lock ordering, revision conflict checks, session/topology guards, and journal retention after failed recovery.
5. Keep the existing CLI JSON contracts, including `{"status":"preview","token":...}`, `kept`, `reverted`, `idle`, and `{"status":"error","reason":...}`.
6. Run the existing recovery tests through a subprocess-compatible Rust harness, then add a live-Hyprland integration test for `-j monitors`, `-r eval`, reload, config errors, and connector rename. Only then switch the Quickshell caller to the Rust executable.
