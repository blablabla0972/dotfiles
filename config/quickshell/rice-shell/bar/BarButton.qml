pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Templates as T
import Quickshell
import "../theme"

T.AbstractButton {
    id: button

    property bool reduceMotion: false
    property bool glyph: false
    property bool selected: false
    property bool suppressTooltip: false
    property color tint: Tokens.text_primary
    property string label: ""
    property string textObjectName: ""

    implicitWidth: Math.max(28, caption.implicitWidth + 2 * Tokens.spaceSm)
    implicitHeight: 28
    hoverEnabled: true
    focusPolicy: Qt.TabFocus
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: button.clicked()

    background: Rectangle {
        radius: Tokens.controlRadius
        color: Qt.alpha(button.tint, button.down ? 0.10 : button.selected ? 0.08 : button.hovered ? 0.05 : 0)
        border.width: button.visualFocus ? 1 : 0
        border.color: button.tint
        Behavior on color {
            enabled: !button.reduceMotion
            ColorAnimation { duration: button.down ? Tokens.pressMotion : Tokens.fastMotion }
        }
    }

    contentItem: Text {
        id: caption
        objectName: button.textObjectName
        scale: button.down && button.glyph && !button.reduceMotion ? 0.88 : 1
        Behavior on scale {
            enabled: !button.reduceMotion
            NumberAnimation {
                duration: button.down ? Tokens.pressMotion : Tokens.fastMotion
                easing.type: Easing.OutCubic
            }
        }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: button.text
        font.family: button.glyph ? Tokens.iconFamily : Tokens.fontFamily
        font.pixelSize: button.glyph ? 15 : Tokens.textBody
        font.weight: button.glyph ? Font.Normal : Font.DemiBold
        font.features: button.glyph ? ({}) : ({ tnum: 1 })
        color: button.tint
    }

    HoverHandler { cursorShape: Qt.PointingHandCursor }

    Timer {
        id: tooltipDelay
        interval: 520
        running: button.visible && button.hovered && !button.suppressTooltip && button.label.length > 0
        onTriggered: tooltip.visible = button.hovered && !button.suppressTooltip
    }

    onHoveredChanged: if (!hovered) tooltip.visible = false
    onSuppressTooltipChanged: if (suppressTooltip) tooltip.visible = false
    onVisibleChanged: if (!visible) tooltip.visible = false

    PopupWindow {
        id: tooltip
        visible: false
        anchor.item: button
        anchor.edges: Edges.Bottom
        anchor.gravity: Edges.Bottom
        mask: Region {}
        implicitWidth: tooltipText.implicitWidth + 2 * Tokens.spaceSm
        implicitHeight: 28
        color: "transparent"

        Rectangle {
            anchors.fill: parent
            radius: Tokens.controlRadius
            color: Tokens.panelFill
            border.color: Tokens.panelLine

            Text {
                id: tooltipText
                anchors.centerIn: parent
                text: button.label
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_primary
            }
        }
    }
}
