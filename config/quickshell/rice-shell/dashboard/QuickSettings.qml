pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.UPower
import "material"
import "ControlRegistry.js" as Controls
import "../services"

Rectangle {
    id: root

    implicitWidth: 276
    implicitHeight: controls.implicitHeight + controls.anchors.topMargin + controls.anchors.bottomMargin
    radius: Tokens.panelRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine

    property var layout: null
    readonly property var riceProfiles: typeof RiceProfiles !== "undefined" ? RiceProfiles : null
    readonly property var visibleControls: Controls.normalizeControlOrder(layout?.controlOrder)
        .filter(id => !layout?.hiddenControls?.includes(id))
    readonly property var sections: Controls.grouped(visibleControls)
    readonly property var components: ({
        "volume": volumeControl, "brightness": brightnessControl, "wifi": wifiControl,
        "bluetooth": bluetoothControl, "hotspot": hotspotControl, "dnd": dndControl,
        "audio": audioControl, "night-light": nightlightControl, "awake": awakeControl, "record": recordControl,
        "power-profile": profileControl, "vpn": vpnControl, "airplane": airplaneControl
    })
    property string sharedError: ""
    property bool hotspotRequested: false
    readonly property bool wifiEnabled: Networking.wifiEnabled && Networking.wifiHardwareEnabled
    readonly property bool wifiConnected: wifiEnabled && Networking.devices.values.some(
        device => device.type === DeviceType.Wifi && device.connected)
    readonly property var bluetoothAdapter: Bluetooth.defaultAdapter
    readonly property bool bluetoothEnabled: !!bluetoothAdapter && bluetoothAdapter.enabled
    readonly property bool bluetoothConnected: bluetoothEnabled
        && bluetoothAdapter.devices.values.some(device => device.connected)

    signal requestSideDrawer(string type)
    signal requestRecording()

    Timer {
        interval: 5000
        triggeredOnStart: true
        running: root.visible && (root.visibleControls.includes("vpn") || root.visibleControls.includes("airplane"))
        repeat: true
        onTriggered: LaptopControls.refresh()
    }

    Connections {
        target: LaptopControls
        function onErrorOccurred(message) {
            root.sharedError = message;
            sharedErrorTimeout.restart();
        }
    }

    Timer {
        id: sharedErrorTimeout
        interval: 5000
        repeat: false
        onTriggered: root.sharedError = ""
    }

    Timer {
        interval: 5000
        triggeredOnStart: true
        running: root.visible && root.visibleControls.includes("brightness")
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
        target: Hotspot
        function onOperationFinished(operation, ok, message) {
            if (!root.hotspotRequested || (operation !== "start" && operation !== "stop")) return;
            root.hotspotRequested = false;
            if (Hotspot.confirmationRequired) root.requestSideDrawer("hotspot");
            else if (!ok && message) {
                root.sharedError = message;
                sharedErrorTimeout.restart();
            }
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

        Repeater {
            model: root.sections.sliders
            delegate: Loader {
                required property string modelData
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                sourceComponent: root.components[modelData]
            }
        }

        Flickable {
            id: tileViewport
            objectName: "quickTiles"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            // More switches should not make the other Home columns taller.
            implicitHeight: Math.min(contentHeight, 3 * compactTileHeight + 2 * switches.rowSpacing)
            readonly property int compactTileHeight: 54
            contentWidth: width
            contentHeight: switches.implicitHeight
            clip: true
            interactive: contentHeight > height
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar {
                id: tileScroll
                parent: root
                x: root.width - width - 2
                y: controls.y + tileViewport.y
                height: tileViewport.height
                width: Tokens.spaceSm
                padding: 2
                policy: tileViewport.interactive ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                background: null
                contentItem: Rectangle {
                    radius: width / 2
                    color: Qt.alpha(Tokens.text_secondary, tileScroll.active ? 0.72 : 0.32)
                }
            }

            GridLayout {
                id: switches
                width: tileViewport.width
                columns: width >= 246 ? 2 : 1
                uniformCellWidths: true
                rowSpacing: Tokens.spaceMd
                columnSpacing: Tokens.spaceSm
                Repeater {
                    model: root.sections.tiles
                    delegate: Loader {
                        required property string modelData
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        sourceComponent: root.components[modelData]
                        onActiveFocusChanged: {
                            if (!activeFocus || !tileViewport.interactive) return;
                            const top = y - Tokens.spaceXs;
                            const bottom = y + height + Tokens.spaceXs;
                            if (top < tileViewport.contentY)
                                tileViewport.contentY = Math.max(0, top);
                            else if (bottom > tileViewport.contentY + tileViewport.height)
                                tileViewport.contentY = Math.min(tileViewport.contentHeight, bottom) - tileViewport.height;
                        }
                    }
                }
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

    Component {
        id: volumeControl
        Rectangle {
            implicitHeight: slider.implicitHeight
            color: Tokens.panelFill
            radius: Tokens.cardRadius
            border.color: Tokens.cardLine
            QuickSettingSlider {
                id: slider
                anchors.fill: parent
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
        }
    }

    Component {
        id: brightnessControl
        Rectangle {
            implicitHeight: slider.implicitHeight
            color: Tokens.panelFill
            radius: Tokens.cardRadius
            border.color: Tokens.cardLine
            QuickSettingSlider {
                id: slider
                anchors.fill: parent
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

    Component {
        id: wifiControl
        QuickSettingTile {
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
    }

    Component {
        id: bluetoothControl
        QuickSettingTile {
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
    }

    Component {
        id: hotspotControl
        QuickSettingTile {
            compact: true
            icon: "󰀃"
            label: qsTr("Hotspot")
            readonly property bool needsReview: !Hotspot.active && Hotspot.canStart
                && (Hotspot.clientConflict || Hotspot.wifiEnabled === false)
            sublabel: Hotspot.tileStatus === "Service unavailable" ? qsTr("Unavailable")
                : needsReview && !Hotspot.busy ? (Hotspot.clientConflict ? qsTr("Wi-Fi in use") : qsTr("Wi-Fi off"))
                : Hotspot.tileStatus
            accessibleSublabel: needsReview ? qsTr("Review Wi-Fi changes before starting") : Hotspot.tileStatus
            active: Hotspot.active
            available: Hotspot.active || Hotspot.available
            pending: Hotspot.busy || Hotspot.pendingOperation === "status"
            hasDetails: true
            onActivated: {
                if (needsReview || (!Hotspot.active && !Hotspot.canStart))
                    root.requestSideDrawer("hotspot");
                else {
                    root.hotspotRequested = true;
                    Hotspot.toggle();
                }
            }
            onDetailsRequested: root.requestSideDrawer("hotspot")
        }
    }

    Component {
        id: dndControl
        QuickSettingTile {
            compact: true
            icon: "󰂛"
            label: qsTr("Do Not Disturb")
            sublabel: DesktopControls.dndStatus
            active: DesktopControls.doNotDisturb
            hasDetails: true
            onActivated: DesktopControls.setDndEnabled(!DesktopControls.doNotDisturb)
            onDetailsRequested: root.requestSideDrawer("dnd")
        }
    }

    Component {
        id: audioControl
        QuickSettingTile {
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
    }

    Component {
        id: nightlightControl
        QuickSettingTile {
            compact: true
            icon: "󰖔"
            label: qsTr("Night Light")
            sublabel: DesktopControls.nightLightActive ? qsTr("On") : qsTr("Off")
            active: DesktopControls.nightLightActive
            hasDetails: true
            onActivated: DesktopControls.toggleNightLight()
            onDetailsRequested: root.requestSideDrawer("night-light")
        }
    }

    Component {
        id: awakeControl
        QuickSettingTile {
            compact: true
            icon: "󰅶"
            label: qsTr("Awake")
            sublabel: DesktopControls.caffeineActive ? qsTr("Auto-lock off") : qsTr("Off")
            accessibleSublabel: DesktopControls.caffeineActive
                ? qsTr("Idle dimming, automatic locking and sleep are paused.") : sublabel
            active: DesktopControls.caffeineActive
            hasDetails: true
            onDetailsRequested: root.requestSideDrawer("awake")
            onActivated: DesktopControls.toggleCaffeine()
        }
    }

    Component {
        id: profileControl
        QuickSettingTile {
            compact: true
            icon: SystemTelemetry.profile === PowerProfile.PowerSaver ? "󰌪"
                : SystemTelemetry.profile === PowerProfile.Performance ? "󱐋" : "󰾅"
            label: qsTr("Power profile")
            sublabel: !available ? qsTr("Unavailable")
                : SystemTelemetry.profile === PowerProfile.PowerSaver ? qsTr("Power saver")
                : SystemTelemetry.profile === PowerProfile.Performance ? qsTr("Performance") : qsTr("Balanced")
            available: SystemTelemetry.profile >= 0
            active: available && SystemTelemetry.profile !== PowerProfile.Balanced
            pending: root.riceProfiles?.pendingProfile?.length > 0
            onActivated: root.riceProfiles?.cycle()
        }
    }

    Component {
        id: vpnControl
        QuickSettingTile {
            compact: true
            icon: "󰖂"
            label: qsTr("Tailscale")
            sublabel: LaptopControls.vpn === "online" ? qsTr("Connected")
                : LaptopControls.vpn === "off" ? qsTr("Off")
                : LaptopControls.vpn === "connecting" ? qsTr("Connecting")
                : LaptopControls.vpn === "login" ? qsTr("Sign in") : qsTr("Unavailable")
            active: LaptopControls.vpn === "online"
            available: ["online", "off", "connecting"].includes(LaptopControls.vpn)
            pending: LaptopControls.busy
            onActivated: LaptopControls.change(LaptopControls.vpn === "off" ? "vpn-on" : "vpn-off")
        }
    }

    Component {
        id: airplaneControl
        QuickSettingTile {
            compact: true
            icon: "󰀝"
            label: qsTr("Airplane mode")
            sublabel: !available ? qsTr("Unavailable") : active ? qsTr("Radios off") : qsTr("Off")
            active: LaptopControls.airplane === true
            available: LaptopControls.airplane !== null
            pending: LaptopControls.busy || Hotspot.busy
            onActivated: LaptopControls.change(active ? "airplane-off" : "airplane-on")
        }
    }

    Component {
        id: recordControl
        QuickSettingTile {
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
            hasDetails: true
            onDetailsRequested: root.requestSideDrawer("capture-results")
            onActivated: {
                if (ScreenRecorder.statusUnavailable || ScreenRecorder.canCancelStartup || ScreenRecorder.recording)
                    ScreenRecorder.toggle();
                else if (!ScreenRecorder.pending) root.requestRecording();
            }
        }
    }
}
