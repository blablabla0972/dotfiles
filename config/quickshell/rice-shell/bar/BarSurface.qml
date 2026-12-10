pragma ComponentBehavior: Bound

import QtQuick
import "../theme"

Rectangle {
    id: root

    property bool raised: false
    readonly property bool light: Tokens.mode === "light"
    readonly property color foreground: light ? "#22252b" : "#f3f4f6"
    readonly property color mutedForeground: light ? "#535965" : "#bac1ce"
    readonly property color inverseForeground: light ? "#f7f8fa" : Tokens.surface

    radius: height / 2
    antialiasing: true
    border.width: 1
    border.color: light ? "#260f2038" : "#24ffffff"
    gradient: Gradient {
        GradientStop { position: 0; color: root.light ? "#f6fafbfc" : Qt.alpha(Tokens.surface_high, 0.96) }
        GradientStop { position: 1; color: root.light ? "#f1e1e5ec" : Qt.alpha(Tokens.surface_low, 0.95) }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, root.radius - 1)
        color: root.raised ? Qt.alpha(root.foreground, 0.065) : "transparent"
    }
}
