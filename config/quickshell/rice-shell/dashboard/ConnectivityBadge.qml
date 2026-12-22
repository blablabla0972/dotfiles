pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "material"
import "../theme" as Shell

Rectangle {
    id: badge
    required property string glyph
    required property bool powered
    Layout.preferredWidth: 34
    Layout.preferredHeight: 34
    radius: 17
    color: powered ? Qt.alpha(Shell.Tokens.info, 0.17) : Tokens.menuHover
    Text {
        anchors.centerIn: parent
        text: badge.glyph
        font.family: Tokens.iconFamily
        font.pixelSize: 19
        color: badge.powered ? Shell.Tokens.info : Tokens.menuMuted
        Accessible.ignored: true
    }
}
