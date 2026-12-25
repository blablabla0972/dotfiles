# Installer research

Cargo's upstream repository documents workspace builds through the Cargo command
line and lockfile. This installer uses the repository workspace manifest with
`cargo build --locked --release`, then validates the produced executables before
moving any installed backend.

- [rust-lang/cargo](https://github.com/rust-lang/cargo) at the upstream `HEAD`
  observed on 2026-12-23. The workspace manifest and lockfile are the build
  inputs, while `target/release` contains release artifacts.
- The install step stages all six artifacts in the destination directory and
  keeps the prior files under `XDG_STATE_HOME/rice-backups` until the run
  completes. A failed replacement restores those files through the installer
  rollback trap.
