pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../island" as Island
import "material"

Island.IslandButton {
    id: action
    themeColors: Tokens
    property string symbol: ""
    property string labelText: text
    implicitHeight: 30
    horizontalPadding: 11
    implicitWidth: Math.max(implicitHeight, actionContent.implicitWidth + leftPadding + rightPadding)
    background: Rectangle {
        radius: height / 2
        scale: action.pressScale
        color: action.highlighted ? Tokens.selectedFill
            : action.down ? Tokens.pressedFill
            : action.hovered ? Tokens.hoverFill : Tokens.surface
        border.width: 1
        border.color: action.visualFocus ? Tokens.focus_ring
            : action.highlighted ? Qt.alpha(Tokens.accent, 0.38) : Tokens.cardLine
        Behavior on color {
            enabled: !Tokens.reduceMotion
            ColorAnimation { duration: action.down ? Tokens.pressMotion : Tokens.fastMotion }
        }
    }
    contentItem: RowLayout {
        id: actionContent
        spacing: 7
        Text {
            visible: action.symbol.length > 0
            text: action.symbol
            font.family: Tokens.iconFamily
            font.pixelSize: 14
            color: action.highlighted ? Tokens.accent : Tokens.text_secondary
            Accessible.ignored: true
        }
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: action.labelText.length > 0
            text: action.labelText
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            font.weight: Font.Medium
            color: action.highlighted ? Tokens.accent : Tokens.text_primary
            Accessible.ignored: true
        }
    }
}
