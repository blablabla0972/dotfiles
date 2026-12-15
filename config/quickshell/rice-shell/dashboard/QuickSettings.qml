pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Bluetooth
import Quickshell.Networking
import "material"
import "../services"

Rectangle {
    id: root

    implicitWidth: 276
    implicitHeight: controls.implicitHeight + controls.anchors.topMargin + controls.anchors.bottomMargin
    radius: Tokens.panelRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine

    property string sharedError: ""
    readonly property bool wifiEnabled: Networking.wifiEnabled && Networking.wifiHardwareEnabled
    readonly property bool wifiConnected: wifiEnabled && Networking.devices.values.some(
        device => device.type === DeviceType.Wifi && device.connected)
    readonly property var bluetoothAdapter: Bluetooth.defaultAdapter
    readonly property bool bluetoothEnabled: !!bluetoothAdapter && bluetoothAdapter.enabled
    readonly property bool bluetoothConnected: bluetoothEnabled
        && bluetoothAdapter.devices.values.some(device => device.connected)

    signal requestSideDrawer(string type)

    Timer {
        id: sharedErrorTimeout
        interval: 5000
        repeat: false
        onTriggered: root.sharedError = ""
    }

    Timer {
        interval: 5000
        triggeredOnStart: true
        running: root.visible
        repeat: true
        onTriggered: DesktopControls.refreshBrightness(false)
    }

    Connections {
        target: DesktopControls
        function onErrorOccurred(message) {
            root.sharedError = message;
            sharedErrorTimeout.restart();
        }
    }

    Connections {
        target: Audio
        function onErrorChanged() {
            if (!Audio.error) return;
            root.sharedError = Audio.error;
            sharedErrorTimeout.restart();
        }
    }

    Connections {
        target: ScreenRecorder
        function onErrorOccurred(message) {
            root.sharedError = message;
            sharedErrorTimeout.restart();
        }
    }

    ColumnLayout {
        id: controls
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        anchors.topMargin: Tokens.spaceLg
        anchors.bottomMargin: Tokens.spaceLg + Tokens.spaceSm
        spacing: Tokens.spaceSm

        Text {
            Layout.fillWidth: true
            text: qsTr("Quick Settings")
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSection
            font.weight: Font.DemiBold
            color: Tokens.text_primary
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: sliders.implicitHeight
            radius: Tokens.cardRadius
            color: Tokens.panelFill
            border.width: 1
            border.color: Tokens.cardLine

            ColumnLayout {
                id: sliders
                anchors.fill: parent
                spacing: 0

                QuickSettingSlider {
                    Layout.fillWidth: true
                    compact: true
                    icon: Audio.muted ? "󰝟" : "󰕾"
                    label: qsTr("Volume")
                    value: Audio.volume
                    maximum: 1.5
                    step: 0.05
                    device: Audio.sink
                    available: Audio.available && !Audio.changeBusy
                    commitOnRelease: true
                    valueText: !Audio.available ? qsTr("Unavailable")
                        : (Audio.muted ? qsTr("Muted") : Math.round(Audio.volume * 100) + "%")
                            + (Audio.available && !Audio.muted && Audio.volume > 1 ? qsTr(" · Boost") : "")
                    onValueRequested: (value) => Audio.requestOutputVolume(value)
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spaceMd
                    Layout.rightMargin: Tokens.spaceMd
                    Layout.preferredHeight: 1
                    color: Tokens.cardLine
                }

                QuickSettingSlider {
                    Layout.fillWidth: true
                    compact: true
                    icon: "󰃠"
                    label: qsTr("Brightness")
                    value: DesktopControls.brightnessLevel
                    maximum: 1
                    step: 0.05
                    available: DesktopControls.brightnessAvailable
                    valueText: DesktopControls.brightnessAvailable
                        ? Math.round(DesktopControls.brightnessLevel * 100) + "%"
                        : (DesktopControls.brightnessError || qsTr("Unavailable"))
                    onValueRequested: (value) => DesktopControls.setBrightness(value)
                }
            }
        }

        Item { Layout.fillHeight: true }

        GridLayout {
            id: switches
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: Tokens.spaceXs
            columns: width >= 246 ? 2 : 1
            uniformCellWidths: true
            uniformCellHeights: true
            rowSpacing: Tokens.spaceSm + 2
            columnSpacing: Tokens.spaceSm

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: root.wifiEnabled ? "󰖩" : "󰤭"
                label: qsTr("Wi-Fi")
                sublabel: !Networking.wifiHardwareEnabled ? qsTr("Unavailable")
                    : root.wifiConnected ? qsTr("Connected") : root.wifiEnabled ? qsTr("On") : qsTr("Off")
                active: root.wifiEnabled
                available: Networking.wifiHardwareEnabled && !Hotspot.active && !Hotspot.busy
                    && Networking.devices.values.some(device => device.type === DeviceType.Wifi)
                    && !Networking.devices.values.some(device => device.type === DeviceType.Wifi
                        && device.mode === WifiDeviceMode.AccessPoint)
                hasDetails: true
                onActivated: Networking.wifiEnabled = !root.wifiEnabled
                onDetailsRequested: root.requestSideDrawer("wifi")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: root.bluetoothEnabled ? "󰂯" : "󰂲"
                label: qsTr("Bluetooth")
                sublabel: !root.bluetoothAdapter ? qsTr("Unavailable")
                    : root.bluetoothConnected ? qsTr("Connected") : root.bluetoothEnabled ? qsTr("On") : qsTr("Off")
                active: root.bluetoothEnabled
                available: !!root.bluetoothAdapter && root.bluetoothAdapter.state !== BluetoothAdapterState.Blocked
                pending: !!root.bluetoothAdapter && (root.bluetoothAdapter.state === BluetoothAdapterState.Enabling
                    || root.bluetoothAdapter.state === BluetoothAdapterState.Disabling)
                hasDetails: true
                onActivated: root.bluetoothAdapter.enabled = !root.bluetoothEnabled
                onDetailsRequested: root.requestSideDrawer("bluetooth")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: "󰀃"
                label: qsTr("Hotspot")
                sublabel: Hotspot.tileStatus === "Service unavailable" ? qsTr("Unavailable") : Hotspot.tileStatus
                accessibleSublabel: Hotspot.tileStatus
                active: Hotspot.active
                available: Hotspot.available && (Hotspot.active || (Hotspot.canStart && !Hotspot.clientConflict))
                pending: Hotspot.busy
                hasDetails: true
                onActivated: Hotspot.toggle()
                onDetailsRequested: root.requestSideDrawer("hotspot")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: "󰂛"
                label: qsTr("Do Not Disturb")
                sublabel: DesktopControls.dndStatus
                active: DesktopControls.doNotDisturb
                hasDetails: true
                onActivated: DesktopControls.setDndEnabled(!DesktopControls.doNotDisturb)
                onDetailsRequested: root.requestSideDrawer("dnd")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: Audio.muted ? "󰝟" : "󰕾"
                label: qsTr("Sound")
                sublabel: !Audio.available ? "" : Audio.muted ? qsTr("Muted") : qsTr("On")
                active: Audio.available && !Audio.muted
                available: Audio.available
                pending: Audio.changeBusy
                hasDetails: true
                onActivated: Audio.requestOutputMute()
                onDetailsRequested: root.requestSideDrawer("audio")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: "󰖔"
                label: qsTr("Night Light")
                sublabel: DesktopControls.nightLightActive ? qsTr("On") : qsTr("Off")
                active: DesktopControls.nightLightActive
                hasDetails: true
                onActivated: DesktopControls.toggleNightLight()
                onDetailsRequested: root.requestSideDrawer("night-light")
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: "󰅶"
                label: qsTr("Awake")
                sublabel: DesktopControls.caffeineActive ? qsTr("Auto-lock off") : qsTr("Off")
                accessibleSublabel: DesktopControls.caffeineActive
                    ? qsTr("Idle dimming, automatic locking and sleep are paused.") : sublabel
                active: DesktopControls.caffeineActive
                onActivated: DesktopControls.toggleCaffeine()
            }

            QuickSettingTile {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                compact: true
                icon: "󰻃"
                label: ScreenRecorder.statusUnavailable ? qsTr("Check recording")
                    : ScreenRecorder.canCancelStartup ? qsTr("Cancel recording")
                    : ScreenRecorder.recording ? qsTr("Stop recording") : qsTr("Record screen")
                accessibleSublabel: ScreenRecorder.statusUnavailable ? qsTr("Status unavailable") : sublabel
                sublabel: ScreenRecorder.statusUnavailable ? qsTr("Unavailable")
                    : ScreenRecorder.pending ? qsTr("Please wait") : ScreenRecorder.recording ? qsTr("Recording") : qsTr("Focused monitor")
                active: ScreenRecorder.recording
                pending: ScreenRecorder.pending && !ScreenRecorder.statusUnavailable && !ScreenRecorder.canCancelStartup
                onActivated: ScreenRecorder.toggle()
            }
        }

        Text {
            Layout.fillWidth: true
            visible: root.sharedError.length > 0
            text: root.sharedError
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            color: Tokens.danger
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
    }
}
