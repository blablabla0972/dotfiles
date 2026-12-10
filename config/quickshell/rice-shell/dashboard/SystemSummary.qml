pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "material"
import "../services"

Rectangle {
    id: root
    implicitHeight: 142
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine
    signal detailsRequested()

    QuickSettingAction {
        anchors.fill: parent
        cornerRadius: Tokens.cardRadius
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Open system monitor")
        onInvoked: root.detailsRequested()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceSm

        RowLayout {
            Layout.fillWidth: true

            Text {
                Layout.fillWidth: true
                text: qsTr("System")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSection
                font.weight: Font.DemiBold
                color: Tokens.text_primary
            }

            Text {
                text: "󰅂"
                font.family: Tokens.iconFamily
                color: Tokens.text_secondary
                Accessible.ignored: true
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spaceSm

            Repeater {
                model: [
                    { label: qsTr("CPU"), key: "cpu_pct", icon: "󰻠" },
                    { label: qsTr("RAM"), key: "ram_pct", icon: "󰍛" },
                    { label: qsTr("Disk"), key: "disk_pct", icon: "󰋊" }
                ]

                Rectangle {
                    id: metric
                    required property var modelData
                    readonly property var value: SystemTelemetry.sample[modelData.key]
                    readonly property bool available: SystemTelemetry.sampleHealthy && SystemTelemetry.validPercent(value)
                    readonly property color meterColor: available && value >= 85 ? Tokens.danger : Tokens.accent

                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    radius: Tokens.controlRadius
                    color: Tokens.panelFill

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceSm
                        spacing: Tokens.spaceXs
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceXs

                            Text {
                                text: metric.modelData.icon
                                color: Tokens.text_secondary
                                font.family: Tokens.iconFamily
                                font.pixelSize: 13
                                Accessible.ignored: true
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: metric.modelData.label
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                color: Tokens.text_secondary
                                elide: Text.ElideRight
                                Accessible.ignored: true
                            }
                        }

                        Text {
                            Layout.fillHeight: true
                            verticalAlignment: Text.AlignVCenter
                            text: metric.available ? Math.round(metric.value) + "%" : "—"
                            font.family: Tokens.fontFamily
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Tokens.textTitle
                            font.weight: Font.DemiBold
                            color: Tokens.text_primary
                            Accessible.name: metric.modelData.label + ": " + (metric.available ? text : qsTr("Unavailable"))
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 4
                            color: Tokens.trackFill
                            radius: 2

                            Rectangle {
                                width: metric.available ? parent.width * metric.value / 100 : 0
                                height: parent.height
                                radius: parent.radius
                                color: metric.meterColor
                            }
                        }
                    }
                }
            }
        }
    }
}
