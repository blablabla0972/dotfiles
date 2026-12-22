pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "../theme"
import "Registry.js" as Registry

TextField {
    id: field

    property bool search: false
    implicitHeight: Tokens.rowHeight + 2
    leftPadding: search ? 34 : Tokens.spaceMd
    rightPadding: Tokens.spaceMd
    selectByMouse: true
    hoverEnabled: true
    color: Registry.readable(Tokens.text_primary, fill.color, 4.5)
    placeholderTextColor: Registry.readable(Tokens.text_secondary, fill.color, 4.5)
    background: Rectangle {
        id: fill
        color: Tokens.dark ? Tokens.panelFill : Tokens.cardFill
        radius: Tokens.controlRadius
        border.width: field.activeFocus ? 2 : 1
        border.color: field.activeFocus ? Registry.readable(Tokens.focus_ring, color, 3)
            : field.hovered ? Tokens.outline : Tokens.panelLine

        SettingsIcon {
            visible: field.search
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            name: "search"
            color: field.placeholderTextColor
        }
    }
}
