pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import "../../theme" as Shell

QtObject {
    id: root

    readonly property string mode: Shell.Tokens.mode
    readonly property bool light: mode === "light"
    readonly property var parsedData: Shell.Tokens.parsedData
    readonly property bool isValid: Shell.Tokens.isValid
    readonly property bool hasWallpaperAccent: isValid && Shell.Tokens.parsedData.colors?.accent_focus !== undefined

    readonly property color background: light ? "#e7e9ed" : Shell.Tokens.background
    readonly property color surface_low: light ? "#eef0f3" : Shell.Tokens.surface_low
    readonly property color surface: light ? "#f2f3f5" : Shell.Tokens.surface
    readonly property color surface_high: light ? "#fbfcfd" : Shell.Tokens.surface_high
    readonly property color text_primary: light ? "#22252b" : Shell.Tokens.text_primary
    readonly property color text_secondary: light ? "#4c515a" : Shell.Tokens.text_secondary
    readonly property color outline: light ? "#aeb4be" : Shell.Tokens.outline
    readonly property color accent: light ? "#395877" : Shell.Tokens.accent
    readonly property color on_accent: light ? "#ffffff" : Shell.Tokens.on_accent
    readonly property color focus_ring: light ? "#315d87" : Shell.Tokens.focus_ring
    readonly property color danger: light ? "#962633" : "#ffacad"
    readonly property color warning: light ? "#70430f" : "#f3bf78"
    readonly property color scrim: light ? "#08090b" : Shell.Tokens.scrim

    readonly property color panelFill: surface
    readonly property color cardFill: surface_high
    readonly property color dashboardCard: cardFill
    readonly property color cardLine: light ? "#170b203c" : "#1affffff"
    readonly property color panelLine: Qt.tint(panelFill, Qt.alpha(outline, 0.44))
    readonly property color hoverFill: Qt.tint(panelFill, Qt.alpha(text_primary, 0.08))
    readonly property color pressedFill: Qt.tint(panelFill, Qt.alpha(text_primary, 0.15))
    readonly property color selectedFill: Qt.tint(panelFill, Qt.alpha(accent, 0.18))
    readonly property color trackFill: light ? "#dfe3e8" : "#0b0b0b"
    readonly property color segmentFill: light ? "#fcfdfe" : "#202020"
    readonly property color segmentTop: light ? "#ffffff" : "#2c2c2c"

    // Keep the outer tint legible over both extremes even with blur disabled.
    readonly property color glassTint: light ? "#eef1f6" : "#030303"
    readonly property real panelOpacity: light ? 0.88 : 0.94
    readonly property real panelRadius: 22
    readonly property real cardRadius: 16
    readonly property real controlRadius: 11
    readonly property real glassRimAccentWeight: 0.13
    readonly property color statusAccent: hasWallpaperAccent
        ? Qt.tint(accent, Qt.alpha(Shell.Tokens.accent, 0.28)) : accent

    readonly property color menuSurfaceTop: surface_high
    readonly property color menuText: text_primary
    readonly property color menuMuted: text_secondary
    readonly property color menuLine: panelLine
    readonly property color menuHover: hoverFill
    readonly property color menuSelected: selectedFill
    readonly property color menuAccent: accent
    readonly property color menuSwitch: accent

    readonly property string fontFamily: "Noto Sans"
    readonly property string iconFamily: "JetBrainsMono Nerd Font"
    readonly property int textSmall: 12
    readonly property int textBody: 13
    readonly property int textSection: 14
    readonly property int textTitle: 20
    readonly property int spaceXs: 4
    readonly property int spaceSm: 8
    readonly property int spaceMd: 12
    readonly property int spaceLg: 16
    readonly property int rowHeight: 36
    readonly property bool reduceMotion: Shell.Tokens.reduceMotion
    readonly property int pressMotion: Shell.Tokens.pressMotion
    readonly property int fastMotion: Shell.Tokens.fastMotion
    readonly property int popupEnterMotion: Shell.Tokens.popupEnterMotion
    readonly property int popupExitMotion: Shell.Tokens.popupExitMotion

    function reloadTheme(): void { Shell.Tokens.reloadTheme(); }
}
