pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../theme"
import "IslandState.js" as IslandState

Item {
    id: week

    property date today: new Date()
    readonly property var dates: IslandState.weekOf(today)
    objectName: "islandWeek"

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 1
        height: Math.max(0, parent.height - 52)
        color: Qt.alpha(Tokens.text_primary, 0.14)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 18
        anchors.rightMargin: 20
        anchors.topMargin: 16
        anchors.bottomMargin: 18
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: Qt.locale().toString(week.today, "MMMM")
                font.family: Tokens.fontFamily
                font.weight: Font.DemiBold
                font.pixelSize: Tokens.textSection
                elide: Text.ElideRight
                color: Tokens.text_primary
                Accessible.role: Accessible.Heading
            }
            Text {
                text: Qt.formatDate(week.today, "yyyy")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_secondary
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 1
            Repeater {
                model: week.dates
                Column {
                    id: day
                    required property date modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 6
                    readonly property bool current: modelData.getDay() === week.today.getDay()
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Qt.locale().toString(modelData, Locale.LongFormat)
                    Text {
                        width: day.width
                        horizontalAlignment: Text.AlignHCenter
                        text: Qt.locale().toString(day.modelData, "ddd")
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 9
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        color: day.current ? Tokens.accent : Tokens.text_secondary
                        Accessible.ignored: true
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 26
                        height: 26
                        radius: 13
                        color: day.current ? Tokens.accent : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: day.modelData.getDate()
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: day.current ? Font.Bold : Font.Medium
                            color: day.current ? Tokens.on_accent : Tokens.text_primary
                            Accessible.ignored: true
                        }
                    }
                }
            }
        }
        Text {
            Layout.fillWidth: true
            text: Qt.locale().toString(week.today, "dddd, d MMM")
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
            elide: Text.ElideRight
        }
    }
}
