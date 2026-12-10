pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../theme"

Item {
    id: group

    default property alias rows: body.data
    required property color surface
    required property color rule
    Layout.fillWidth: true
    implicitHeight: body.implicitHeight

    Rectangle {
        anchors.fill: parent
        radius: Tokens.cardRadius
        color: group.surface
        border.color: group.rule
    }
    ColumnLayout {
        id: body
        anchors.fill: parent
        spacing: 0
    }
}
