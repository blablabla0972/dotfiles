pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Templates as T
import "../theme"

T.AbstractButton {
    id: control
    property var themeColors: Tokens
    property color accent: themeColors.accent
    property string glyph: text
    property bool prominent: false
    property bool highlighted: false
    property color restingFill: "transparent"
    property string glyphObjectName: ""
    property real glyphHorizontalOffset: 0
    implicitWidth: Math.max(implicitHeight, label.implicitWidth + leftPadding + rightPadding)
    implicitHeight: 30
    horizontalPadding: 6
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    opacity: enabled ? 1 : 0.4
    font.family: glyph === text || glyph.length > 2 ? control.themeColors.fontFamily : control.themeColors.iconFamily
    font.pixelSize: 15
    Accessible.name: text
    readonly property real targetPressScale: !Tokens.reduceMotion && down ? 0.94 : 1
    property real pressScale: targetPressScale
    Behavior on pressScale {
        enabled: !Tokens.reduceMotion
        onEnabledChanged: if (!enabled && animation?.running)
            control.pressScale = Qt.binding(() => control.targetPressScale)
        NumberAnimation {
            duration: control.down ? Tokens.pressMotion : Tokens.fastMotion
            easing.type: Easing.OutCubic
        }
    }

    background: Rectangle {
        scale: control.pressScale
        radius: height / 2
        color: control.prominent ? Qt.tint(control.accent, Qt.alpha(control.themeColors.on_accent,
                control.down ? 0.18 : control.hovered ? 0.09 : 0))
            : control.down ? control.themeColors.pressedFill
            : control.hovered ? control.themeColors.hoverFill
            : control.highlighted ? control.themeColors.selectedFill : control.restingFill
        border.width: control.visualFocus ? 2 : 0
        border.color: control.prominent ? control.themeColors.on_accent : control.themeColors.focus_ring
        Behavior on color {
            enabled: !Tokens.reduceMotion
            ColorAnimation { duration: control.down ? Tokens.pressMotion : Tokens.fastMotion }
        }
    }
    contentItem: Text {
        id: label
        objectName: control.glyphObjectName
        text: control.glyph
        transform: Translate { x: control.glyphHorizontalOffset }
        scale: control.pressScale
        textFormat: Text.PlainText
        font: control.font
        color: control.prominent ? control.themeColors.on_accent
            : control.highlighted || control.hovered ? control.accent : control.themeColors.text_primary
        Behavior on color {
            enabled: !Tokens.reduceMotion
            ColorAnimation { duration: control.down ? Tokens.pressMotion : Tokens.fastMotion }
        }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        Accessible.ignored: true
    }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
}
