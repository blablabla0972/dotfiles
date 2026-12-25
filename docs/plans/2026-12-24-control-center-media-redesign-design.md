# Control Center media redesign

## Approved direction

The user approved expanding the Control Center frame while keeping the Home grid unchanged. The media card should use the extra width to mirror the reference image's clean left/right split without inventing playback data. The card remains an Operate surface. Playback, seeking, queue access, player selection, shuffle, repeat, and accessibility behavior stay intact.

## Layout

- Keep the dashboard frame and `Home.qml`'s existing column topology unchanged. The media card must use its complete current slot without reordering neighboring cards.
- Structure `PlayerCard.qml` as a responsive two-region layout. The left region owns artwork and a vinyl treatment. The right region owns metadata, seek, transport, and footer status.
- Use a roughly 36/64 split at comfortable widths. Below the media-card minimum width, collapse to one column instead of forcing text or controls into narrow cells.
- Preserve the existing card gradient, tokens, artwork fallback, and motion preferences. Avoid a second visual identity inside the dashboard.

## Content and interaction

1. A compact `NOW PLAYING` label with queue and player-selection controls when their capabilities or state require them.
2. Track title and artist, with a two-line title cap and elision.
3. The existing keyboard-accessible waveform seek control with current and total time labels.
4. Centered transport controls. Play/pause remains prominent. Previous, next, shuffle, and repeat remain capability-gated.
5. A footer showing the active player identity and playing/paused state.

Queue and player selection may leave the primary row at narrow widths, but their functions remain reachable through the existing controls. The empty state remains unchanged. No synthetic `Up next`, bitrate, audio quality, or audio visualization data is added.

## Responsive and accessibility contract

- Artwork is bounded by card width and a maximum near 220 px.
- The two-column media layout is used only when it has enough width for readable metadata and controls. Narrow cards use one column.
- Existing `Accessible.name`, slider role, keyboard seek keys, focus styling, and button labels remain valid after layout changes.
- Status color never carries the only playing/paused signal. Text remains present in the footer.
- Reduced-motion behavior and existing token-based spacing continue to control transitions.

## Scope and files

- `config/quickshell/rice-shell/dashboard/PlayerCard.qml` owns the media composition and responsive breakpoint.
- `config/quickshell/rice-shell/dashboard/Home.qml` is inspected for slot behavior and remains unchanged.
- Existing dashboard and media tests are updated only for the approved geometry and QML contracts. `test_dashboard_control_motion.py` covers both wide and narrow layout placement. No new dependency, service, export, or data source is needed.

## Verification

Run the focused dashboard geometry and media tests, the tracked-file validator, and the relevant QML load checks. Inspect narrow and wide layouts in an isolated Quickshell preview if live preview authorization is available. Do not reload or install the live rice as part of this change.
