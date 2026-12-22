pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "material"

ItemDelegate {
    id: action
    required property string glyph
    property bool opensPage: true
    property alias arrowName: arrow.objectName
    Layout.fillWidth: true
    implicitHeight: Tokens.rowHeight
    leftPadding: Tokens.spaceSm
    rightPadding: Tokens.spaceMd
    hoverEnabled: true
    Accessible.name: text
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click(); }
    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) click(); }
    HoverHandler { cursorShape: action.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }

    contentItem: RowLayout {
        spacing: 10
        Text {
            text: action.glyph
            font.family: Tokens.iconFamily
            font.pixelSize: 16
            color: action.hovered ? Tokens.menuText : Tokens.menuMuted
            Layout.preferredWidth: 20
            horizontalAlignment: Text.AlignHCenter
            Accessible.ignored: true
        }
        Text {
            Layout.fillWidth: true
            text: action.text
            textFormat: Text.PlainText
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            color: action.enabled ? Tokens.menuText : Tokens.menuMuted
            elide: Text.ElideRight
        }
        Text {
            id: arrow
            visible: action.opensPage
            text: "›"
            font.pixelSize: 18
            color: Tokens.menuMuted
            Accessible.ignored: true
        }
    }
    background: Rectangle {
        radius: Tokens.controlRadius
        color: action.down ? Tokens.pressedFill : action.hovered && action.enabled ? Tokens.menuHover : "transparent"
        border.width: action.visualFocus ? 2 : 0
        border.color: Tokens.focus_ring
        Behavior on color {
            enabled: !Tokens.reduceMotion
            ColorAnimation { duration: Tokens.fastMotion }
        }
    }
}
