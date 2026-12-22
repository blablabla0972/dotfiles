# Pentad settings and launcher review

Reviewed `maxxxbond/pentad` at commit `d4bee6eb39182872a76b89997ae98c2f527b34b1`.

## Settings

- `quickshell/shell/SettingsWindow.qml` uses a centered floating surface with a scrim.
- The settings card caps at 1200 by 780 pixels and leaves a 16 pixel outer margin.
- The sidebar is a tonal band with a 240 pixel expanded width and a compact breakpoint near 720 pixels.
- The sidebar search uses `/` as its direct focus shortcut.
- Selected navigation uses a filled accent pill with rounded corners.

Rice Shell now uses the centered 1200 by 780 layout, a rounded card with a scrim, the 240 pixel sidebar, the 720 pixel breakpoint, the `/` search shortcut, and the accent selection treatment. Existing routes, preference persistence, and native settings controls remain unchanged.

## Launcher

- `quickshell/shell/SpotlightHost.qml` places the launcher near the upper eighth of the screen.
- The search capsule is 56 pixels tall and the main surface caps at 800 pixels wide.
- Search focus is restored immediately when the launcher opens.
- `Ctrl+N` and `Ctrl+P` are used by Pentad for list movement, while Rice Shell keeps its existing `Ctrl+P` favorite action for compatibility.

Rice Shell now uses the 800 pixel Spotlight width, the 56 pixel search header, the upper-screen placement, and Pentad's broader search hint. Empty search shows up to six suggested app tiles, while typed searches keep the compact grouped rows and existing app, file, action, preview, and calculator providers.

## Sources

- [Pentad settings window](https://github.com/maxxxbond/pentad/blob/d4bee6eb39182872a76b89997ae98c2f527b34b1/quickshell/shell/SettingsWindow.qml)
- [Pentad settings sidebar](https://github.com/maxxxbond/pentad/blob/d4bee6eb39182872a76b89997ae98c2f527b34b1/quickshell/features/settings/SettingsSidebar.qml)
- [Pentad launcher](https://github.com/maxxxbond/pentad/blob/d4bee6eb39182872a76b89997ae98c2f527b34b1/quickshell/shell/SpotlightHost.qml)
