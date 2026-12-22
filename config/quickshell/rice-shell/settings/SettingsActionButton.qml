pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "Registry.js" as Registry

Button {
    id: action
    // A disabled preference action remains visually stable during its save.
    property bool pending: false
    property bool primary: false
    property string iconName
    readonly property color ink: Registry.readable(primary && enabled ? Tokens.on_accent : Tokens.text_primary,
        actionFill.color, 4.5)
    implicitHeight: Tokens.rowHeight + 2
    leftPadding: Tokens.spaceMd
    rightPadding: Tokens.spaceMd
    hoverEnabled: true
    contentItem: Item {
        implicitWidth: content.implicitWidth
        implicitHeight: content.implicitHeight

        RowLayout {
            id: content
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width)
            spacing: Tokens.spaceSm
            opacity: action.enabled || action.pending ? 1 : 0.6

            SettingsIcon {
                visible: action.iconName.length > 0
                name: action.iconName
                color: action.ink
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
            }
            Label {
                Layout.fillWidth: true
                text: action.text
                elide: Text.ElideRight
                font.pixelSize: Tokens.textBody
                font.weight: Font.DemiBold
                color: action.ink
            }
        }
    }
    background: Rectangle {
        id: actionFill
        radius: Tokens.controlRadius
        color: action.primary && action.enabled
            ? Qt.tint(Tokens.accent, Qt.alpha(Tokens.on_accent, action.down ? 0.18 : action.hovered ? 0.08 : 0))
            : action.down ? Tokens.pressedFill : action.hovered ? Tokens.hoverFill : Tokens.panelFill
        border.width: action.visualFocus ? 2 : 1
        border.color: action.visualFocus ? Registry.readable(Tokens.focus_ring, color, 3) : Tokens.panelLine
    }
}
