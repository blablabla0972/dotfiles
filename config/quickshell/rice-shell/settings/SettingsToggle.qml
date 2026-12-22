pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "../theme"
import "Registry.js" as Registry

Switch {
    id: toggle
    // Keep the control visually steady while its preference write is in flight.
    property bool pending: false
    implicitHeight: 42
    // Keep the pointer hitbox as wide as the indicator. Without this, a
    // textless Switch can collapse to a few pixels while its indicator paints
    // outside the clickable item.
    implicitWidth: Math.max(indicator?.implicitWidth ?? 0, contentItem?.implicitWidth ?? 0)
        + (text.length ? spacing : 0) + leftPadding + rightPadding
    hoverEnabled: true
    // Mouse clicks should not move the keyboard focus ring or disturb the row.
    focusPolicy: Qt.TabFocus
    spacing: Tokens.spaceMd
    padding: Tokens.spaceXs

    indicator: Rectangle {
        x: toggle.text.length
            ? (toggle.mirrored ? toggle.width - width - toggle.rightPadding : toggle.leftPadding)
            : (toggle.mirrored ? toggle.leftPadding : toggle.width - width - toggle.rightPadding)
        y: (toggle.height - height) / 2
        implicitWidth: 44
        implicitHeight: 24
        radius: height / 2
        color: toggle.checked ? Tokens.accent
            : Qt.tint(Tokens.cardFill, Qt.alpha(Tokens.text_primary, Tokens.dark ? 0.40 : 0.52))
        opacity: toggle.enabled || toggle.pending ? 1 : 0.48
        border.color: toggle.enabled && toggle.hovered ? Tokens.panelLine : "transparent"

        Rectangle {
            anchors.fill: parent
            anchors.margins: -3
            visible: toggle.visualFocus
            radius: height / 2
            color: "transparent"
            border.width: 2
            border.color: Registry.readable(Tokens.focus_ring, Tokens.surface, 3)
        }

        Rectangle {
            x: toggle.checked !== toggle.mirrored ? parent.width - width - 3 : 3
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            height: 18
            radius: height / 2
            color: Registry.readable(toggle.checked ? Tokens.on_accent : Qt.color("white"), parent.color, 3)
        }
    }

    contentItem: Label {
        leftPadding: text.length && !toggle.mirrored ? toggle.indicator.width + toggle.spacing : 0
        rightPadding: text.length && toggle.mirrored ? toggle.indicator.width + toggle.spacing : 0
        text: toggle.text
        verticalAlignment: Text.AlignVCenter
        color: Registry.readable(Tokens.text_primary, Tokens.surface_low, 4.5)
    }
}
