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
import "../island/IslandState.js" as IslandState

PanelWindow {
    id: barRoot

    required property ShellScreen targetScreen
    required property ShellPresentation presentation
    property bool reduceMotion: false
    property string connectivityMenuPage: ""
    readonly property bool connectivityMenuOpen: connectivityMenuPage !== ""
    readonly property date islandDate: minuteClock.date
    readonly property int outputWidth: targetScreen?.width ?? 1920
    readonly property int sideMargin: Tokens.spaceMd
    readonly property int barInset: IslandState.barTopInset(outputWidth)
    readonly property int remainingWidth: Math.max(0, outputWidth - 2 * sideMargin
        - 2 * Tokens.spaceSm - (barInset ? 0 : IslandState.targetDimensions(IslandState.State.ACTIVITY).width))
    readonly property int leftBudget: Math.floor(remainingWidth * (barInset ? 0.30 : 0.5))
    readonly property int rightBudget: remainingWidth - leftBudget
    readonly property var battery: SystemTelemetry.battery
    readonly property bool wifiEnabled: Networking.wifiEnabled && Networking.wifiHardwareEnabled
    readonly property bool wifiConnected: wifiEnabled && Networking.devices.values.some(
        device => device.type === DeviceType.Wifi && device.connected)
    readonly property bool wiredConnected: Networking.devices.values.some(
        device => device.type === DeviceType.Wired && device.connected)
    readonly property string wifiStatusText: !Networking.wifiHardwareEnabled ? qsTr("Unavailable")
        : !wifiEnabled ? qsTr("Off") : wifiConnected ? qsTr("Connected") : qsTr("On")
    readonly property var bluetoothAdapter: Bluetooth.defaultAdapter
    readonly property bool bluetoothEnabled: !!bluetoothAdapter && bluetoothAdapter.enabled
    readonly property bool bluetoothConnected: bluetoothEnabled
        && bluetoothAdapter.devices.values.some(device => device.connected)
    readonly property string bluetoothStatusText: !bluetoothAdapter ? qsTr("Unavailable")
        : !bluetoothEnabled ? qsTr("Off") : bluetoothConnected ? qsTr("Connected") : qsTr("On")

    signal requestSettings(string route)
    signal requestLauncher()
    signal requestDashboard(string tab)
    signal requestSideDrawer(string type)
    signal requestConnectivityMenu(string type, Item anchorItem)

    screen: targetScreen
    implicitHeight: 40
    color: "transparent"
    exclusiveZone: 40
    anchors { top: true; left: true; right: true }
    margins.top: barInset
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "rice-bar"
    WlrLayershell.keyboardFocus: statusTray.keyboardMode ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        Region { item: workspacesSurface; radius: Math.floor(workspacesSurface.radius) }
        Region { item: statusSurface; radius: Math.floor(statusSurface.radius) }
    }
    readonly property bool trayMenuOpen: statusTray.contextMenu.visible
    readonly property bool trayFocused: statusTray.keyboardMode || trayMenuOpen
    function focusTray(): void { statusTray.moveFocus(1, -1); }
    function releaseTray(): void { statusTray.releaseFocus(); }

    Component.onCompleted: {
        if (Networking.canCheckConnectivity) Networking.checkConnectivity();
    }

    function shortcut(label: string, glyph: string, route: string): var {
        return { text: label, glyph, enabled: true, triggered: () => barRoot.requestSettings(route) };
    }

    function openShortcuts(icon: Item, actions: var): void {
        statusTray.contextMenu.openShortcuts(icon, actions.concat([
            barRoot.shortcut(qsTr("Top Bar Settings"), "󰒓", "shell#top-bar")
        ]));
    }

    component Overflow: Flickable {
        id: rail
        required property Item row
        required property color ink
        property bool scrollLocked: false
        readonly property bool overflowing: contentWidth > width
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitWidth: row.implicitWidth
        implicitHeight: 28
        clip: overflowing
        interactive: overflowing && !scrollLocked
        contentWidth: row.implicitWidth
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        onOverflowingChanged: if (!overflowing) contentX = 0

        function reveal(item: Item): void {
            if (!overflowing || !item) return;
            const x = item.mapToItem(contentItem, 0, 0).x;
            contentX = Math.max(0, Math.min(contentWidth - width,
                Math.max(x + item.width - width, Math.min(x, contentX))));
        }

        Rectangle {
            parent: rail
            y: rail.height - height
            x: rail.visibleArea.xPosition * rail.width
            width: rail.visibleArea.widthRatio * rail.width
            height: 2
            radius: 1
            visible: rail.overflowing
            color: Qt.alpha(rail.ink, 0.45)
        }
    }

    BarSurface {
        id: workspacesSurface
        height: 32
        anchors.left: parent.left
        anchors.leftMargin: barRoot.sideMargin
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(leftLayout.implicitWidth + 2 * Tokens.spaceXs, barRoot.leftBudget)

        RowLayout {
            id: leftLayout
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 2 * Tokens.spaceXs)
            spacing: Tokens.spaceXs

            BarButton {
                reduceMotion: barRoot.reduceMotion
                text: "󰣇"
                glyph: true
                label: qsTr("Open launcher")
                tint: workspacesSurface.foreground
                suppressTooltip: barRoot.connectivityMenuOpen || barRoot.trayMenuOpen
                onClicked: barRoot.requestLauncher()
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: barRoot.openShortcuts(parent, [
                        barRoot.shortcut(qsTr("Launcher Settings"), "󰕰", "launcher")
                    ])
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                visible: workspaces.workspaceItems.length > 0
                color: Qt.alpha(workspacesSurface.foreground, 0.25)
            }

            Overflow {
                id: workspaceOverflow
                row: workspaces
                scrollLocked: workspaces.wheelLocked
                ink: workspacesSurface.foreground

                Workspaces {
                    id: workspaces
                    viewport: workspaceOverflow
                    reduceMotion: barRoot.reduceMotion
                    ink: workspacesSurface.foreground
                    inverseInk: workspacesSurface.inverseForeground
                    targetMonitor: Hyprland.monitorFor(barRoot.targetScreen)
                    workspaceList: Hyprland.workspaces.values
                }
            }
        }
    }

    BarSurface {
        id: statusSurface
        height: 32
        anchors.right: parent.right
        anchors.rightMargin: barRoot.sideMargin
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(rightLayout.implicitWidth + 2 * Tokens.spaceXs, barRoot.rightBudget)

        RowLayout {
            id: rightLayout
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 2 * Tokens.spaceXs)
            spacing: Tokens.spaceXs

            BarButton {
                reduceMotion: barRoot.reduceMotion
                visible: ScreenRecorder.recording
                text: "●"
                label: !ScreenRecorder.statusKnown ? qsTr("Recording status unavailable; last known active")
                    : ScreenRecorder.stopping || ScreenRecorder.state === "deactivating" ? qsTr("Stopping screen recording")
                    : ScreenRecorder.activity?.output ? qsTr("Screen recording in progress") : qsTr("Waiting for recorder")
                tint: Tokens.danger
                onClicked: barRoot.requestDashboard("Home")
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: barRoot.openShortcuts(parent, [
                        barRoot.shortcut(qsTr("Recording Shortcuts"), "󰌌", "keyboard#shortcuts")
                    ])
                }
            }

            CaptureIndicators {
                Layout.minimumWidth: implicitWidth
                foreground: statusSurface.foreground
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: barRoot.openShortcuts(parent, [
                        barRoot.shortcut(qsTr("Microphone Settings"), "󰍬", "sound#microphone"),
                        barRoot.shortcut(qsTr("Display Settings"), "󰍹", "display")
                    ])
                }
            }

            Overflow {
                id: statusOverflow
                row: statusTools
                ink: statusSurface.foreground
                scrollLocked: barRoot.connectivityMenuOpen || barRoot.trayMenuOpen
                visible: barRoot.presentation.showTray || barRoot.presentation.showConnectivity
                    || (barRoot.presentation.showBattery && SystemTelemetry.hasBattery)

                WheelHandler {
                    enabled: statusOverflow.interactive
                    target: null
                    onWheel: event => {
                        statusOverflow.contentX = Math.max(0, Math.min(statusOverflow.contentWidth - statusOverflow.width,
                            statusOverflow.contentX - (event.pixelDelta.y || event.angleDelta.y / 3)));
                    }
                }

                RowLayout {
                    id: statusTools
                    width: implicitWidth
                    height: statusOverflow.height
                    spacing: Tokens.spaceXs

                    StatusTray {
                        reduceMotion: barRoot.reduceMotion
                        id: statusTray
                        onRevealIcon: icon => statusOverflow.reveal(icon)
                        objectName: "bar-system-tray"
                        visible: barRoot.presentation.showTray
                        hideNetworkApplet: barRoot.presentation.showConnectivity
                        Layout.alignment: Qt.AlignVCenter
                        parentWindow: barRoot
                    }

                    BarButton {
                        reduceMotion: barRoot.reduceMotion
                        id: internetPill
                        onActiveFocusChanged: if (activeFocus) statusOverflow.reveal(internetPill)
                        objectName: "bar-connectivity"
                        visible: barRoot.presentation.showConnectivity
                        text: barRoot.wiredConnected ? "󰈀" : "󰖩"
                        glyph: true
                        label: barRoot.wiredConnected
                            ? (barRoot.wifiConnected ? qsTr("Ethernet and Wi-Fi connected") : qsTr("Ethernet connected"))
                            : qsTr("Wi-Fi · %1").arg(barRoot.wifiStatusText)
                        tint: barRoot.wiredConnected || barRoot.wifiConnected ? statusSurface.foreground
                            : statusSurface.mutedForeground
                        selected: barRoot.connectivityMenuPage === "wifi" || statusTray.contextMenu.owner === internetPill
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: barRoot.openShortcuts(parent, [
                                barRoot.shortcut(qsTr("Wi-Fi Settings"), "󰖩", "network#wifi"),
                                barRoot.shortcut(qsTr("Hotspot Settings"), "󰐻", "network#hotspot")
                            ])
                        }
                        suppressTooltip: barRoot.connectivityMenuOpen || barRoot.trayMenuOpen
                        onClicked: {
                            statusOverflow.reveal(internetPill);
                            barRoot.requestConnectivityMenu("wifi", internetPill);
                        }
                    }

                    BarButton {
                        reduceMotion: barRoot.reduceMotion
                        id: bluetoothPill
                        onActiveFocusChanged: if (activeFocus) statusOverflow.reveal(bluetoothPill)
                        objectName: "bar-bluetooth"
                        visible: barRoot.presentation.showConnectivity
                        text: !barRoot.bluetoothEnabled ? "󰂲" : barRoot.bluetoothConnected ? "󰂱" : "󰂯"
                        glyph: true
                        label: qsTr("Bluetooth · %1").arg(barRoot.bluetoothStatusText)
                        tint: barRoot.bluetoothConnected ? statusSurface.foreground : statusSurface.mutedForeground
                        selected: barRoot.connectivityMenuPage === "bluetooth" || statusTray.contextMenu.owner === bluetoothPill
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: barRoot.openShortcuts(parent, [
                                barRoot.shortcut(qsTr("Bluetooth Settings"), "󰂯", "bluetooth")
                            ])
                        }
                        suppressTooltip: barRoot.connectivityMenuOpen || barRoot.trayMenuOpen
                        onClicked: {
                            statusOverflow.reveal(bluetoothPill);
                            barRoot.requestConnectivityMenu("bluetooth", bluetoothPill);
                        }
                    }

                    RowLayout {
                        id: batteryStatus
                        objectName: "bar-battery"
                        visible: barRoot.presentation.showBattery && SystemTelemetry.hasBattery
                        spacing: Tokens.spaceXs
                        Accessible.role: Accessible.StaticText
                        Accessible.name: qsTr("Battery %1%").arg(SystemTelemetry.charge)
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: barRoot.openShortcuts(parent, [
                                barRoot.shortcut(qsTr("Battery Settings"), "󰁹", "power-input#battery"),
                                barRoot.shortcut(qsTr("Power Mode"), "󰓅", "power-input#power-profile")
                            ])
                        }

                        Text {
                            text: barRoot.battery.state === UPowerDeviceState.Charging ? "󰂄" : "󰁹"
                            font.family: Tokens.iconFamily
                            font.pixelSize: 15
                            color: statusSurface.mutedForeground
                        }

                        Text {
                            text: qsTr("%1%").arg(SystemTelemetry.charge)
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.features: ({ tnum: 1 })
                            color: statusSurface.foreground
                        }
                    }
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
                Layout.minimumWidth: implicitWidth
                tint: statusSurface.foreground
                textObjectName: "bar-clock-text"
                text: Qt.formatDateTime(minuteClock.date, barRoot.presentation.showClockSeconds ? "hh:mm:ss" : "hh:mm")
                label: qsTr("%1 · Open Control Center").arg(Qt.locale().toString(minuteClock.date, Locale.LongFormat))
                suppressTooltip: barRoot.connectivityMenuOpen || barRoot.trayMenuOpen
                onClicked: barRoot.requestDashboard("")
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: barRoot.openShortcuts(parent, [
                        barRoot.shortcut(qsTr("Clock Settings"), "󰥔", "shell#shell-showClockSeconds")
                    ])
                }

                SystemClock {
                    id: minuteClock
                    precision: barRoot.presentation.showClockSeconds ? SystemClock.Seconds : SystemClock.Minutes
                }
            }
        }
    }
}
