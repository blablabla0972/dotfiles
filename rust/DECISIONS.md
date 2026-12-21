# Rust backend migration decisions

Phase 0 records proposals. They become accepted only after user approval.

## ADR-001: Isolated workspace
Status: proposed (2026-12-20)

Context: `local/rice-live` has 193 modified and 102 untracked entries and is symlinked into the live desktop configuration.
Decision: Work only in `/home/admin/.t3/scratch/rice-live-phase0-20261220`, a byte-preserving snapshot. The live checkout remains untouched. No install, reload, reset, or service restart is part of this plan.
Consequences: The snapshot includes dirty and untracked input. Any later cutover needs an explicit user approval and a reviewed patch.

## ADR-002: Scope and compatibility bar
Status: proposed (2026-12-20)

Context: Four subprocess backends are candidates. QML, QML JavaScript, Hyprland Lua, the COD-29 plugin, theme/session scripts, and settings are out of scope.
Decision: Port only telemetry, clipboard history, universal search, and the hotspot backend. Preserve CLI arguments, stdin and stdout JSON bytes, stderr, exit status, SIGTERM and SIGINT behavior, file and socket locking, environment handling, subprocess effects, and edge cases. The original Python files remain as fallback and reference.
Consequences: Recorded differences are bugs in the port. No case or test may be changed to make a port pass.

## ADR-003: Rust workspace and binary shape
Status: proposed (2026-12-20)

Context: PyO3 would retain a resident CPython interpreter, which conflicts with the 8 GB RAM goal.
Decision: Use a Rust workspace under `rust/` with standalone binary crates for each backend and a small `rust/app` front door only where the whole-app workflow needs it. Use rust-anything unit bridges and app replay. Do not use PyO3 or any embedded Python runtime.
Consequences: Each binary owns its process lifetime and signal handling. A front door or wrapper must pass through all unported behavior to the original without changing its contract.

## ADR-004: Installation and fallback switch
Status: proposed (2026-12-20)

Context: QML Process commands currently name Python scripts directly. A cutover must be reversible without editing QML again.
Decision: Install stripped release binaries below `~/.local/lib/rice-shell/rust-backends/`, with stable per-backend front-door wrappers at the same path. The wrapper selects Rust when `RICE_RUST_BACKENDS=1` and executes the original Python script when `RICE_RUST_BACKENDS=0`. The default before explicit cutover remains Python. No wrapper or QML change is enabled in Phase 0.
Consequences: Setting `RICE_RUST_BACKENDS=0` reverts immediately through the existing Process environment. The fallback path must be tested after every wave.

## ADR-005: Release profile and build safety
Status: proposed (2026-12-20)

Context: The machine has 8 GB RAM and active swap.
Decision: Use release builds with symbol stripping, thin LTO, one codegen unit where needed for deterministic size, and `opt-level = "s"` as the size and speed balance. Every Rust compile uses `CARGO_BUILD_JOBS=4`.
Consequences: Report stripped binary size and build settings with every wave. Do not compile in the live checkout.

## ADR-006: Wave order and checkpoints
Status: proposed (2026-12-20)

Context: Telemetry and clipboard are small standard-library services. Launcher has a shared file-policy dependency. Hotspot has a large GLib Gio D-Bus surface.
Decision: Wave 1 telemetry, Wave 2 clipboard, Wave 3 universal search, Wave 4 hotspot only after Waves 1–3 show measured real-world gains. Stop after each wave for approval. Do not touch the live setup before explicit cutover approval.
Consequences: Hotspot remains Python until the earlier gains are demonstrated and its D-Bus design is reviewed.

## ADR-007: Equivalence and verification
Status: proposed (2026-12-20)

Context: These backends are subprocess APIs consumed by QML.
Decision: Require rust-anything recorded cases and strict diff and gate results, app replay where applicable, repository tests, cargo fmt check, clippy with warnings denied, cargo test, and identical-workload benchmarks. No weaken flags, edited cases, deleted tests, or known-diff acceptances are allowed.
Consequences: A wave is incomplete until all requested checks pass and the exact changed files, commands, numbers, and residual risks are reported.

## ADR-008: Hotspot D-Bus strategy
Status: proposed (2026-12-20)

Context: `hotspot_backend.py` uses GLib Gio proxies, NetworkManager variants, owner-change signals, a GLib event loop, delayed coalescing, and activation confirmation rules. The candidate Rust replacement is zbus.
Decision: Treat zbus as a separate research and replay risk. Preserve NetworkManager object paths, interfaces, signatures, variants, signal filtering, 150 ms coalescing, permission behavior, and lost-reply semantics exactly. Do not port or cut over this unit until Waves 1–3 demonstrate gains and a dedicated zbus compatibility review passes.
Consequences: A smaller Rust hotspot port that drops Gio behavior is unacceptable. The original remains the fallback.

## ADR-009: Waive 386 obligations
Status: accepted (2026-12-21)
Context: no recorded case exercises 386 obligations: `error:config/hypr/scripts/generate-theme.py#(module):sys.exit(main())`, `error:config/hypr/scripts/generate-theme.py#Snapshot.__init__:raise RuntimeError(f'Expected file, found directory: {path}'`, `error:config/hypr/scripts/generate-theme.py#Snapshot.mark_pending:raise RuntimeError(f'Unresolved theme transaction: {self.pen`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise TransactionError(f'Cannot recover {pending}: {error}',`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError('Invalid appearance setting')`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError('Invalid transaction marker')`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError('Previous wallpaper link changed')`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError('Previous wallpaper missing. Apply an exist`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError('Unrecognized theme snapshot')`, `error:config/hypr/scripts/generate-theme.py#Snapshot.recover_pending:raise ValueError(f'Invalid backup entry: {name}')` and 376 more, listed in rust/obligations-decisions.toml
Decision: waived, because Explicitly out of scope per the approved migration architecture: theme generation, session restore, and Rice Shell settings remain Python reference code.
Consequences: `app lift` no longer stops on them, and nothing proves the lifted program reproduces them; delete the entry from the decisions file to make them block again

## ADR-010: Attest 6 families: export, command, flag, route, env, error-path
Status: accepted (2026-12-21)
Context: the ledger cannot prove these families complete (`export`: partial, 427 listed, 2 not listed; `command`: partial, 3 listed, 14 not listed; `flag`: partial, 19 listed, 14 not listed; `route`: unknown, 0 listed, 6 not listed; `env`: partial, 20 listed, 18 not listed; `error-path`: partial, 333 listed, 2 not listed)
Decision: attested by a person, because Approved by the user on 2026-12-21. Detector families are attested against the recorded passing cases for the four in-scope native backends and the explicitly out-of-scope Python reference files remain covered by ADR-009.
Consequences: `app lift` accepts the families as they are listed today; the attestation stops holding as soon as the ledger of any of them changes, and a new one is then needed

## ADR-011 — Verification scope and runtime isolation (2026-12-21)

The approved binding ledger is retained for the user-approved obligations decision. Its entries are separate from the four backend workflow proofs and do not turn a unit gate green. ADR-009 and ADR-010 are unchanged. Only an evidenced, passing case may justify a new binding. The monorepo inventory includes unrelated utilities. Keep its results separate from the four backend workflows.

The four runtime binaries must be independent of CPython. The Python verifier uses the temporary scaffold generated by rust-anything 6.3.0 only while comparing functions. The CLI handles system I/O. Validate that the unit sources match the actual backend code and that the lifted and release executables have no interpreter dependency. Keep the switch outside of the lifted code.

`rust-anything 6.3.0` has no standalone-binary unit bridge. Its Python bridge is `pyo3`, and `gate` rejects crates without a generated manifest. Therefore the native crates cannot honestly be reported as unit-gated under the current tool contract. The exact proof-copy receipts are documented in MAP.md and are kept separate from the current native binaries.


## ADR-012: Explicit live cutover
Status: accepted (2026-12-21)

The user approved applying the compiled native backends to the current machine. Release binaries and front-door wrappers were installed under `~/.local/lib/rice-shell/rust-backends`. The QML Process commands and the Hyprland clipboard autostart call now invoke those wrappers. The wrappers default to Rust and use `RICE_RUST_BACKENDS=0` to invoke the unchanged Python originals. A backup was made before each live-file edit. After the user requested immediate application, `rice-shell.service` was restarted once to load the QML changes and returned healthy.

Hotspot remains a compatibility risk because rust-anything 6.3.0 cannot strict-gate the standalone binary. The private zbus parity result and existing native process checks are recorded in MAP.md.
