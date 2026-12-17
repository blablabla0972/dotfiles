# Island Session Menu Design

**Goal**
Improve the Super + Alt + C session menu without replacing the existing Island visual world, while borrowing clear navigation and direct session actions observed in Glyph, and explicit mute feedback from Supershell.

**Scope**
Keep five actions in the existing Island power menu. They are Lock, Sleep, Log out, Restart, and Shut down. Add visible keyboard guidance, number shortcuts 1–5, arrow navigation, Enter activation, and Esc dismissal. Keep the current capability checks and confirmation timeout for destructive session actions. A pending destructive action is cancelled when the user changes selection or presses Esc. Show the current open-window count as compact supporting context. Add a Control Center entry point that opens the same menu and preserve the existing Super + Alt + C binding. Keep the existing session-restore preparation and failure recovery.

**Visual direction**
Use the current Rice tokens, spacing, icons, and Island geometry. Selection gets one unambiguous focus treatment, while confirmation uses the existing danger treatment and a concise countdown. The menu remains a compact modal surface, avoiding a full-screen replacement. Keyboard hints are secondary text with sufficient contrast and hide no action labels.

**Data flow and safety**
ShellRoot.togglePowerMenu() remains the single owner of opening, modal dismissal, and the Control Center entry point. dashboard/PowerMenu.qml owns focus, action selection, capability probing, confirmation state, and process execution. Hyprland.toplevels.values supplies the open-window count without adding a new service. Lock and sleep remain one-step actions. Log out, restart, and shut down require a second activation within five seconds. No real destructive command is run during tests. Tests exercise QML/source behavior and use the existing headless profile where available.

**Verification**
Run the targeted Island and modal tests, then the repository validation profile. Run hyprctl configerrors and inspect active bindings in the live session. Verify that the shell source parses and the IPC target exposes togglePowerMenu. Visual acceptance is limited to the current Wayland session and a source-level/headless fallback if the live surface cannot be safely reloaded.

**Out of scope**
Do not replace the Rice theme, change unrelated dirty files, add a new power service, or run a real shutdown, reboot, or sleep action as part of verification.

## Reference decisions

- [Glyph Power](https://github.com/Nebelung-cloud/glyph-rice/blob/1a9b537e3137457fe4d6eb528b5f223d6c719c54/config/quickshell/glyph/power/Power.qml) pairs one distinct selection with keyboard hints and a window count. Keep the count and directional navigation. Opening Rice starts with neutral focus so Return cannot turn off the computer. Maintain the user's compact, wallpaper-aware Island instead of introducing the fullscreen design or a separate session center.
- [Glyph Quick](https://github.com/Nebelung-cloud/glyph-rice/blob/1a9b537e3137457fe4d6eb528b5f223d6c719c54/config/quickshell/glyph/quick/Quick.qml) routes a power button to the shell. Use the existing Rice modal owner so keyboard, launcher and Control Center agree on focus, display and clipboard guards.
- [Supershell OverlayState](https://github.com/d1rshan/supershell/blob/f24b3a571b9955d1efc67204d00525c94cc61864/quickshell/services/OverlayState.qml) clears transient selection on close. Give the Rice confirmation one owner, a fixed deadline and reset it on navigation. The hold-Super model would interfere with existing shortcuts.
- [Supershell Osd](https://github.com/d1rshan/supershell/blob/f24b3a571b9955d1efc67204d00525c94cc61864/quickshell/popups/Osd.qml) keeps a separate muted state. Preserve Rice's amplified volume readout and add the explicit Muted label to the capsule and inline feedback. Keep brightness and microphone independent. Reuse the existing shell audio service.
