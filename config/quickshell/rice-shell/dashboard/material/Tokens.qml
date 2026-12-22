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

    readonly property var variant: Shell.Tokens.dashboardColors ?? ({})
    readonly property color background: variant.background ?? Shell.Tokens.background
    readonly property color surface_low: variant.surface_low ?? Shell.Tokens.surface_low
    readonly property color surface: variant.surface ?? Shell.Tokens.surface
    readonly property color surface_high: variant.surface_high ?? Shell.Tokens.surface_high
    readonly property color text_primary: variant.text_primary ?? Shell.Tokens.text_primary
    readonly property color text_secondary: variant.text_secondary ?? Shell.Tokens.text_secondary
    readonly property color outline: variant.outline ?? Shell.Tokens.outline
    readonly property color accent: variant.accent ?? Shell.Tokens.accent
    readonly property color on_accent: variant.on_accent ?? Shell.Tokens.on_accent
    readonly property color focus_ring: variant.focus_ring ?? Shell.Tokens.focus_ring
    readonly property color danger: variant.danger ?? Shell.Tokens.danger
    readonly property color warning: variant.warning ?? Shell.Tokens.warning
    readonly property color scrim: variant.scrim ?? Shell.Tokens.scrim

    readonly property color panelFill: surface
    readonly property color cardFill: surface_high
    readonly property color dashboardCard: cardFill
    readonly property color cardLine: variant.cardLine ?? (light ? "#170b203c" : "#1affffff")
    readonly property color panelLine: Qt.tint(panelFill, Qt.alpha(outline, 0.44))
    readonly property color hoverFill: Qt.tint(panelFill, Qt.alpha(text_primary, 0.08))
    readonly property color pressedFill: Qt.tint(panelFill, Qt.alpha(text_primary, 0.15))
    readonly property color selectedFill: Qt.tint(panelFill, Qt.alpha(accent, 0.18))
    readonly property color trackFill: variant.trackFill ?? (light ? "#dfe3e8" : "#0b0b0b")
    readonly property color segmentFill: variant.segmentFill ?? (light ? "#fcfdfe" : "#202020")
    readonly property color segmentTop: variant.segmentTop ?? (light ? "#ffffff" : "#2c2c2c")

    // Keep the outer tint legible over both extremes even with blur disabled.
    readonly property color glassTint: variant.glassTint ?? (light ? "#eef1f6" : "#030303")
    readonly property real panelOpacity: Shell.Tokens.dashboardOpacity ?? (light ? 0.88 : 0.94)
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

    readonly property string fontFamily: Shell.Tokens.fontFamily
    readonly property string iconFamily: Shell.Tokens.iconFamily
    readonly property int textSmall: Shell.Tokens.textSmall
    readonly property int textBody: Shell.Tokens.textBody
    readonly property int textSection: Shell.Tokens.textSection
    readonly property int textTitle: Shell.Tokens.textTitle
    readonly property int spaceXs: Shell.Tokens.spaceXs
    readonly property int spaceSm: Shell.Tokens.spaceSm
    readonly property int spaceMd: Shell.Tokens.spaceMd
    readonly property int spaceLg: Shell.Tokens.spaceLg
    readonly property int rowHeight: Shell.Tokens.rowHeight
    readonly property bool reduceMotion: Shell.Tokens.reduceMotion
    readonly property int pressMotion: Shell.Tokens.pressMotion
    readonly property int fastMotion: Shell.Tokens.fastMotion
    readonly property int popupEnterMotion: Shell.Tokens.popupEnterMotion
    readonly property int popupExitMotion: Shell.Tokens.popupExitMotion

    function reloadTheme(): void { Shell.Tokens.reloadTheme(); }
}
