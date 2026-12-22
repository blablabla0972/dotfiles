pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell.Services.UPower
import "material"
import "../services"

Item {
    id: root
    implicitWidth: 860
    implicitHeight: powerGrid.implicitHeight
    readonly property bool stacked: width < 620
    readonly property var battery: SystemTelemetry.battery
    readonly property var laptopBatteries: !hasBattery ? [] : UPower.devices.values.filter(device =>
        device.ready && device.isLaptopBattery && device.isPresent)
    readonly property var healthDevice: laptopBatteries.length === 1 ? laptopBatteries[0] : battery
    readonly property bool hasBattery: SystemTelemetry.hasBattery
    readonly property bool charging: hasBattery && battery.state === UPowerDeviceState.Charging
    readonly property int charge: SystemTelemetry.charge
    readonly property color chargeColor: SystemTelemetry.usingBattery && charge <= 20 ? Tokens.danger : Tokens.accent
    readonly property color cardColor: Tokens.dashboardCard
    readonly property string batteryStatus: !hasBattery ? qsTr("No battery detected")
        : charging ? qsTr("Charging")
        : battery.state === UPowerDeviceState.FullyCharged ? qsTr("Fully charged")
        : battery.state === UPowerDeviceState.PendingCharge ? qsTr("Plugged in · Not charging")
        : SystemTelemetry.usingBattery ? qsTr("On battery") : qsTr("Plugged in")
    readonly property string estimate: {
        if (!hasBattery) return qsTr("Power modes are still available on AC power.");
        const seconds = charging ? battery.timeToFull : battery.timeToEmpty;
        if (seconds <= 0) return qsTr("Estimating battery time…");
        const minutes = Math.max(1, Math.round(seconds / 60));
        const time = minutes >= 60
            ? qsTr("%1h %2m").arg(Math.floor(minutes / 60)).arg(minutes % 60)
            : qsTr("%1 min").arg(minutes);
        return charging ? qsTr("About %1 until full").arg(time) : qsTr("About %1 remaining").arg(time);
    }
    property int pendingProfile: -1
    property string profileError: ""

    function selectProfile(profile: int): void {
        if (pendingProfile !== -1 || SystemTelemetry.profile < 0 || profile === SystemTelemetry.profile) return;
        if (profile === PowerProfile.Performance && !SystemTelemetry.hasPerformanceProfile) return;
        profileError = "";
        pendingProfile = profile;
        profileTimeout.restart();
        SystemTelemetry.setProfile(profile);
    }

    Connections {
        target: SystemTelemetry
        function onProfileChanged(): void {
            if (root.pendingProfile === SystemTelemetry.profile) {
                root.pendingProfile = -1;
                profileTimeout.stop();
            }
        }
    }
    Timer {
        id: profileTimeout
        interval: 5000
        onTriggered: {
            if (root.pendingProfile !== SystemTelemetry.profile)
                root.profileError = qsTr("Could not change power mode. Please try again.");
            root.pendingProfile = -1;
        }
    }

    GridLayout {
        id: powerGrid
        anchors.fill: parent
        columns: root.stacked ? 1 : 2
        columnSpacing: Tokens.spaceMd
        rowSpacing: Tokens.spaceMd

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: batteryContent.implicitHeight + 2 * Tokens.spaceLg
            Layout.preferredWidth: root.width * 0.45
            Layout.preferredHeight: 320
            radius: Tokens.panelRadius
            color: root.cardColor

            ColumnLayout {
                id: batteryContent
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Battery")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSection
                        font.weight: Font.DemiBold
                        color: Tokens.text_primary
                    }
                    Text {
                        visible: root.hasBattery
                        text: SystemTelemetry.usingBattery ? qsTr("Discharging") : qsTr("AC connected")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        color: SystemTelemetry.usingBattery ? Tokens.text_secondary : Tokens.accent
                    }
                }
                GridLayout {
                    id: chargeOverview
                    Layout.fillWidth: true
                    columns: width >= 300 ? 2 : 1
                    columnSpacing: Tokens.spaceLg
                    rowSpacing: Tokens.spaceSm
                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 124
                        Layout.preferredHeight: 124
                        Accessible.role: Accessible.Indicator
                        Accessible.name: root.hasBattery ? qsTr("Battery charge: %1 percent").arg(root.charge)
                        : root.batteryStatus

                        Shape {
                            anchors.fill: parent
                            layer.enabled: true
                            layer.samples: 4
                            Accessible.ignored: true

                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: Qt.alpha(Tokens.outline, 0.48)
                                strokeWidth: 7
                                PathAngleArc { centerX: 62; centerY: 62; radiusX: 56; radiusY: 56; startAngle: -90; sweepAngle: 360 }
                            }
                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: root.chargeColor
                                strokeWidth: root.charge > 0 ? 7 : 0
                                capStyle: ShapePath.RoundCap
                                PathAngleArc { centerX: 62; centerY: 62; radiusX: 56; radiusY: 56; startAngle: -90; sweepAngle: root.charge * 3.6 }
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            spacing: 1
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.charging ? "󰂄" : "󰁹"
                                font.family: Tokens.iconFamily
                                font.pixelSize: 16
                                color: root.hasBattery ? root.chargeColor : Tokens.text_secondary
                                Accessible.ignored: true
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.hasBattery ? root.charge + "%" : "—"
                                font.family: Tokens.fontFamily
                                font.pixelSize: 27
                                font.weight: Font.DemiBold
                                font.features: { "tnum": 1 }
                                color: Tokens.text_primary
                                Accessible.ignored: true
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: chargeOverview.columns === 1 ? Text.AlignHCenter : Text.AlignLeft
                            text: root.batteryStatus
                            font.family: Tokens.fontFamily
                            font.pixelSize: 18
                            font.weight: Font.DemiBold
                            color: Tokens.text_primary
                            wrapMode: Text.Wrap
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: chargeOverview.columns === 1 ? Text.AlignHCenter : Text.AlignLeft
                            text: root.hasBattery && root.battery.state === UPowerDeviceState.FullyCharged
                            ? qsTr("Ready to go") : root.estimate
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            color: Tokens.text_secondary
                            wrapMode: Text.Wrap
                        }
                    }
                }
                Rectangle {
                    visible: root.hasBattery
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Qt.alpha(Tokens.outline, 0.32)
                }
                GridLayout {
                    id: batteryMetrics
                    visible: root.hasBattery
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 2
                    uniformCellWidths: true
                    columnSpacing: Tokens.spaceLg
                    rowSpacing: Tokens.spaceMd

                    Repeater {
                        model: [
                            { label: qsTr("Power rate"), value: qsTr("%1 W").arg(Math.abs(root.battery.changeRate).toLocaleString(Qt.locale(), "f", 1)) },
                            { label: qsTr("Battery health"), value: root.healthDevice.healthSupported
                                ? qsTr("%1%").arg(Math.round(root.healthDevice.healthPercentage)) : "—" },
                            { label: qsTr("Stored energy"), value: root.battery.energy > 0
                                ? qsTr("%1 Wh").arg(root.battery.energy.toLocaleString(Qt.locale(), "f", 1)) : "—" },
                            { label: qsTr("Full capacity"), value: root.battery.energyCapacity > 0
                                ? qsTr("%1 Wh").arg(root.battery.energyCapacity.toLocaleString(Qt.locale(), "f", 1)) : "—" }
                        ]

                        delegate: ColumnLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: (batteryMetrics.width - batteryMetrics.columnSpacing) / 2
                            Layout.fillHeight: true
                            Layout.minimumHeight: 48
                            spacing: Tokens.spaceXs
                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                color: Tokens.text_secondary
                                wrapMode: Text.Wrap
                            }
                            Text {
                                text: modelData.value
                                font.family: Tokens.fontFamily
                                font.pixelSize: 20
                                font.features: { "tnum": 1 }
                                font.weight: Font.DemiBold
                                color: Tokens.text_primary
                            }
                        }
                    }
                }
                Rectangle {
                    visible: root.hasBattery
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Qt.alpha(Tokens.outline, 0.32)
                }
                RowLayout {
                    visible: root.hasBattery
                    Layout.fillWidth: true
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: qsTr("Charge limit")
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: Font.DemiBold
                            color: Tokens.text_primary
                        }
                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Charge limiting is unavailable on this laptop")
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            color: Tokens.text_secondary
                            wrapMode: Text.Wrap
                        }
                    }
                    Text {
                        text: "󰌾"
                        font.family: Tokens.iconFamily
                        font.pixelSize: 18
                        color: Tokens.text_secondary
                        Accessible.ignored: true
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.width * 0.55
            Layout.preferredHeight: 402
            Layout.minimumHeight: profileContent.implicitHeight + 2 * Tokens.spaceLg
            radius: Tokens.panelRadius
            color: root.cardColor

            ColumnLayout {
                id: profileContent
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd
                Text {
                    Layout.fillWidth: true
                    text: qsTr("Power profile")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSection
                    font.weight: Font.DemiBold
                    color: Tokens.text_primary
                }
                Text {
                    Layout.fillWidth: true
                    text: SystemTelemetry.profile < 0 ? qsTr("Power profile service is unavailable.")
                        : qsTr("Choose how your laptop uses energy.")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    color: Tokens.text_secondary
                    wrapMode: Text.Wrap
                }
                Repeater {
                    model: [
                        { profile: PowerProfile.PowerSaver, title: qsTr("Power Saver"), icon: "󰌪",
                            detail: qsTr("Lower power use for longer battery life.") },
                        { profile: PowerProfile.Balanced, title: qsTr("Balanced"), icon: "󰾅",
                            detail: qsTr("A balance of everyday speed and battery life.") },
                        { profile: PowerProfile.Performance, title: qsTr("Performance"), icon: "󱐋",
                            detail: qsTr("More speed for demanding tasks. Uses more energy.") }
                    ]
                    delegate: Rectangle {
                        id: mode
                        required property var modelData
                        readonly property bool selected: SystemTelemetry.profile === modelData.profile
                        readonly property bool supported: SystemTelemetry.profile >= 0
                            && (modelData.profile !== PowerProfile.Performance || SystemTelemetry.hasPerformanceProfile)
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: modeContent.implicitHeight + 24
                        radius: 12
                        color: selected ? Tokens.selectedFill
                            : hover.hovered ? Tokens.hoverFill : Tokens.panelFill
                        border.width: activeFocus ? 2 : 1
                        border.color: selected || activeFocus ? Tokens.accent
                            : Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.24)
                        opacity: supported ? 1 : 0.5
                        enabled: supported
                        activeFocusOnTab: supported
                        Accessible.role: Accessible.RadioButton
                        Accessible.name: modelData.title
                        Accessible.description: modelData.detail
                        Accessible.checked: selected
                        Accessible.checkable: true
                        Accessible.onPressAction: if (mode.supported) root.selectProfile(mode.modelData.profile)
                        RowLayout {
                            id: modeContent
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12
                            Rectangle {
                                Layout.preferredWidth: 36
                                Layout.preferredHeight: 36
                                radius: 10
                                color: mode.selected ? Tokens.accent : Tokens.surface_high
                                Accessible.ignored: true
                                Text {
                                    anchors.centerIn: parent
                                    text: mode.modelData.icon
                                    font.family: Tokens.iconFamily
                                    font.pixelSize: 18
                                    color: mode.selected ? Tokens.on_accent : Tokens.text_secondary
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                Text {
                                    Layout.fillWidth: true
                                    text: mode.modelData.title
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                    color: Tokens.text_primary
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: !mode.supported ? qsTr("Unavailable on this device")
                                        : root.pendingProfile === mode.modelData.profile ? qsTr("Applying…") : mode.modelData.detail
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                    color: Tokens.text_secondary
                                    wrapMode: Text.Wrap
                                }
                            }
                            Rectangle {
                                Layout.preferredWidth: 18
                                Layout.preferredHeight: 18
                                radius: 9
                                color: mode.selected ? Tokens.accent : "transparent"
                                border.color: mode.selected ? Tokens.accent : Tokens.outline
                                Accessible.ignored: true
                                Text {
                                    anchors.centerIn: parent
                                    text: mode.selected ? "󰄬" : ""
                                    font.family: Tokens.iconFamily
                                    font.pixelSize: 12
                                    color: Tokens.on_accent
                                }
                            }
                        }
                        HoverHandler { id: hover; cursorShape: mode.supported ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        TapHandler {
                            enabled: mode.supported && root.pendingProfile === -1
                            onTapped: root.selectProfile(mode.modelData.profile)
                        }
                        Keys.onReturnPressed: root.selectProfile(modelData.profile)
                        Keys.onSpacePressed: root.selectProfile(modelData.profile)
                    }
                }
                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.profileError
                    font.pixelSize: 11
                    color: Tokens.danger
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
