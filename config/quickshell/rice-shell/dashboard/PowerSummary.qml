pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import "material"
import "../services"
import "../island" as Island

Rectangle {
    id: root
    implicitHeight: Math.max(58, content.implicitHeight + Tokens.spaceMd)
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine
    readonly property var battery: SystemTelemetry.battery
    readonly property bool hasBattery: SystemTelemetry.hasBattery
    readonly property int charge: SystemTelemetry.charge
    readonly property string powerMode: SystemTelemetry.profile === PowerProfile.PowerSaver ? qsTr("Power saver")
        : SystemTelemetry.profile === PowerProfile.Performance ? qsTr("Performance")
        : SystemTelemetry.profile === PowerProfile.Balanced ? qsTr("Balanced") : qsTr("Power mode unavailable")
    readonly property string status: !hasBattery ? qsTr("No battery detected")
        : battery.state === UPowerDeviceState.Charging ? qsTr("Charging")
        : battery.state === UPowerDeviceState.FullyCharged ? qsTr("Fully charged")
        : SystemTelemetry.usingBattery ? qsTr("On battery") : qsTr("Plugged in")
    signal detailsRequested()

    RowLayout {
        id: content
        anchors.fill: parent
        anchors.margins: Tokens.spaceSm
        anchors.leftMargin: Tokens.spaceMd
        anchors.topMargin: Tokens.spaceMd / 2
        anchors.bottomMargin: anchors.topMargin
        spacing: Tokens.spaceSm

        Text {
            text: SystemTelemetry.usingBattery ? "󰁹" : "󰂄"
            font.family: Tokens.iconFamily
            font.pixelSize: 26
            color: root.hasBattery && SystemTelemetry.usingBattery && root.charge <= 20 ? Tokens.danger : Tokens.accent
            Accessible.ignored: true
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 2

            Text {
                Layout.fillWidth: true
                text: root.hasBattery ? root.charge + "%" : qsTr("Power")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Font.DemiBold
                color: Tokens.text_primary
                Accessible.name: root.hasBattery ? qsTr("Battery %1%").arg(root.charge) : text
            }
            Text {
                Layout.fillWidth: true
                text: root.status + " · " + root.powerMode
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_secondary
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }

        Island.IslandButton {
            themeColors: Tokens
            text: qsTr("Open power settings")
            glyph: "󰅂"
            onClicked: root.detailsRequested()
        }
    }
}
