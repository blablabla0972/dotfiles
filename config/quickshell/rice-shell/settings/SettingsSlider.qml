pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "../theme"
import "Registry.js" as Registry

Slider {
    id: slider
    implicitWidth: 164
    implicitHeight: 40
    hoverEnabled: true
    padding: 0
    leftPadding: 3
    rightPadding: 3

    background: Rectangle {
        x: slider.leftPadding
        y: slider.topPadding + (slider.availableHeight - height) / 2
        width: slider.availableWidth
        height: 6
        radius: height / 2
        color: Qt.tint(Tokens.cardFill, Qt.alpha(Tokens.text_primary, Tokens.dark ? 0.38 : 0.5))
        opacity: slider.enabled ? 1 : 0.55

        Rectangle {
            anchors.left: slider.mirrored ? undefined : parent.left
            anchors.right: slider.mirrored ? parent.right : undefined
            width: parent.width * slider.position
            height: parent.height
            radius: parent.radius
            color: Tokens.accent
        }
    }

    handle: Rectangle {
        x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
        y: slider.topPadding + (slider.availableHeight - height) / 2
        implicitWidth: slider.pressed || slider.hovered ? 20 : 18
        implicitHeight: implicitWidth
        radius: width / 2
        color: slider.enabled ? Tokens.accent : Tokens.outline
        border.width: 1
        border.color: Tokens.cardFill
        Rectangle {
            anchors.fill: parent
            anchors.margins: -3
            radius: width / 2
            visible: slider.visualFocus
            color: "transparent"
            border.width: 2
            border.color: Registry.readable(Tokens.focus_ring, Tokens.cardFill, 3)
        }
    }
}
