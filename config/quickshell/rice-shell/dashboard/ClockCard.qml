pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import "material"

Rectangle {
    id: root

    implicitWidth: 280
    implicitHeight: 84
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Shape {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 1
        width: 104
        height: 44
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeWidth: -1
            fillColor: Qt.alpha(Tokens.text_secondary, 0.07)
            startX: 0
            startY: 44

            PathCubic { control1X: 48; control1Y: 44; control2X: 55; control2Y: 0; x: 104; y: 0 }
            PathLine { x: 104; y: 28 }
            PathQuad { controlX: 104; controlY: 44; x: 88; y: 44 }
            PathLine { x: 0; y: 44 }
        }

        ShapePath {
            strokeWidth: -1
            fillColor: Qt.alpha(Tokens.text_secondary, 0.09)
            startX: 33
            startY: 44

            PathCubic { control1X: 61; control1Y: 44; control2X: 73; control2Y: 16; x: 104; y: 16 }
            PathLine { x: 104; y: 28 }
            PathQuad { controlX: 104; controlY: 44; x: 88; y: 44 }
            PathLine { x: 33; y: 44 }
        }
    }

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Tokens.spaceLg
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            // Keep 24-hour time in every locale, including en_US.
            text: Qt.formatDateTime(clock.date, "hh:mm")
            font.pixelSize: 38
            font.weight: Font.DemiBold
            font.family: Tokens.fontFamily
            font.features: { "tnum": 1 }
            color: Tokens.text_primary
            textFormat: Text.PlainText
        }

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: Qt.locale().toString(clock.date, "dddd, d MMMM yyyy")
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Font.Medium
            color: Tokens.text_secondary
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
    }
}
