pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import "../theme"
import "../services"

PanelWindow {
    id: barRoot

    required property ShellScreen targetScreen
    required property ShellPresentation presentation
    property bool reduceMotion: false
    property string connectivityMenuPage: ""
    readonly property bool connectivityMenuOpen: connectivityMenuPage !== ""
    readonly property var battery: UPower.displayDevice
    readonly property bool wifiEnabled: Networking.wifiEnabled && Networking.wifiHardwareEnabled
    readonly property bool wifiConnected: wifiEnabled && Networking.devices.values.some(
        device => device.type === DeviceType.Wifi && device.connected)
    readonly property string wifiStatusText: !Networking.wifiHardwareEnabled ? qsTr("Unavailable")
        : !wifiEnabled ? qsTr("Off") : wifiConnected ? qsTr("Connected") : qsTr("On")
    readonly property var bluetoothAdapter: Bluetooth.defaultAdapter
    readonly property bool bluetoothEnabled: !!bluetoothAdapter && bluetoothAdapter.enabled
    readonly property bool bluetoothConnected: bluetoothEnabled
        && bluetoothAdapter.devices.values.some(device => device.connected)
    readonly property string bluetoothStatusText: !bluetoothAdapter ? qsTr("Unavailable")
        : !bluetoothEnabled ? qsTr("Off") : bluetoothConnected ? qsTr("Connected") : qsTr("On")

    signal requestLauncher()
    signal requestDashboard(string tab)
    signal requestSideDrawer(string type)
    signal requestConnectivityMenu(string type, Item anchorItem)

    screen: targetScreen
    implicitHeight: 40
    color: "transparent"
    exclusiveZone: 40
    anchors { top: true; left: true; right: true }
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "rice-bar"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Component.onCompleted: {
        if (Networking.canCheckConnectivity) Networking.checkConnectivity();
    }

    BarSurface {
        id: workspacesSurface
        height: 32
        anchors.left: parent.left
        anchors.leftMargin: Tokens.spaceMd
        anchors.verticalCenter: parent.verticalCenter
        width: leftLayout.implicitWidth + 2 * Tokens.spaceXs

        RowLayout {
            id: leftLayout
            anchors.centerIn: parent
            spacing: Tokens.spaceXs

            BarButton {
                reduceMotion: barRoot.reduceMotion
                text: "󰣇"
                glyph: true
                label: qsTr("Open launcher")
                tint: workspacesSurface.foreground
                suppressTooltip: barRoot.connectivityMenuOpen
                onClicked: barRoot.requestLauncher()
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                visible: workspaces.workspaceItems.length > 0
                color: Qt.alpha(workspacesSurface.foreground, 0.25)
            }

            Workspaces {
                reduceMotion: barRoot.reduceMotion
                id: workspaces
                ink: workspacesSurface.foreground
                inverseInk: workspacesSurface.inverseForeground
                targetMonitor: Hyprland.monitorFor(barRoot.targetScreen)
                workspaceList: Hyprland.workspaces.values
            }
        }
    }

    BarSurface {
        id: statusSurface
        height: 32
        anchors.right: parent.right
        anchors.rightMargin: Tokens.spaceMd
        anchors.verticalCenter: parent.verticalCenter
        width: rightLayout.implicitWidth + 2 * Tokens.spaceXs

        RowLayout {
            id: rightLayout
            anchors.centerIn: parent
            spacing: Tokens.spaceXs

            BarButton {
                reduceMotion: barRoot.reduceMotion
                visible: ScreenRecorder.recording
                text: "●"
                label: qsTr("Screen recording in progress")
                tint: Tokens.danger
                onClicked: barRoot.requestDashboard("Home")
            }

            StatusTray {
                reduceMotion: barRoot.reduceMotion
                id: statusTray
                objectName: "bar-system-tray"
                visible: barRoot.presentation.showTray
                hideNetworkApplet: barRoot.presentation.showConnectivity
                Layout.alignment: Qt.AlignVCenter
                parentWindow: barRoot
            }

            BarButton {
                reduceMotion: barRoot.reduceMotion
                id: internetPill
                objectName: "bar-connectivity"
                visible: barRoot.presentation.showConnectivity
                text: "󰖩"
                glyph: true
                label: qsTr("Wi-Fi · %1").arg(barRoot.wifiStatusText)
                tint: barRoot.wifiConnected ? statusSurface.foreground
                    : statusSurface.mutedForeground
                selected: barRoot.connectivityMenuPage === "wifi"
                suppressTooltip: barRoot.connectivityMenuOpen
                onClicked: barRoot.requestConnectivityMenu("wifi", internetPill)
            }

            BarButton {
                reduceMotion: barRoot.reduceMotion
                id: bluetoothPill
                objectName: "bar-bluetooth"
                visible: barRoot.presentation.showConnectivity
                text: !barRoot.bluetoothEnabled ? "󰂲" : barRoot.bluetoothConnected ? "󰂱" : "󰂯"
                glyph: true
                label: qsTr("Bluetooth · %1").arg(barRoot.bluetoothStatusText)
                tint: barRoot.bluetoothConnected ? statusSurface.foreground : statusSurface.mutedForeground
                selected: barRoot.connectivityMenuPage === "bluetooth"
                suppressTooltip: barRoot.connectivityMenuOpen
                onClicked: barRoot.requestConnectivityMenu("bluetooth", bluetoothPill)
            }

            RowLayout {
                id: batteryStatus
                objectName: "bar-battery"
                visible: barRoot.presentation.showBattery && barRoot.battery.ready && barRoot.battery.isLaptopBattery
                spacing: Tokens.spaceXs
                Accessible.role: Accessible.StaticText
                Accessible.name: qsTr("Battery %1%").arg(Math.round(barRoot.battery.percentage * 100))

                Text {
                    text: barRoot.battery.state === UPowerDeviceState.Charging ? "󰂄" : "󰁹"
                    font.family: Tokens.iconFamily
                    font.pixelSize: 15
                    color: statusSurface.mutedForeground
                }

                Text {
                    text: qsTr("%1%").arg(Math.round(barRoot.battery.percentage * 100))
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    font.features: ({ tnum: 1 })
                    color: statusSurface.foreground
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                visible: (statusTray.visible && statusTray.implicitWidth > 0)
                    || barRoot.presentation.showConnectivity || batteryStatus.visible
                color: Qt.alpha(statusSurface.foreground, 0.25)
            }

            BarButton {
                reduceMotion: barRoot.reduceMotion
                id: clockPill
                tint: statusSurface.foreground
                textObjectName: "bar-clock-text"
                text: Qt.formatDateTime(minuteClock.date, barRoot.presentation.showClockSeconds ? "hh:mm:ss" : "hh:mm")
                label: qsTr("%1 · Open Control Center").arg(Qt.locale().toString(minuteClock.date, Locale.LongFormat))
                suppressTooltip: barRoot.connectivityMenuOpen
                onClicked: barRoot.requestDashboard("")

                SystemClock {
                    id: minuteClock
                    precision: barRoot.presentation.showClockSeconds ? SystemClock.Seconds : SystemClock.Minutes
                }
            }
        }
    }
}
