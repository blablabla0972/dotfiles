pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "material"
import "../theme" as ShellTheme

FocusScope {
    id: root
    property var desktopBackend: null

    implicitWidth: compactMenu ? 320 : 360
    implicitHeight: compactMenu
        ? pageStage.implicitHeight + (vpnStatus.visible ? vpnStatus.implicitHeight : 0) + 2 * pages.anchors.margins
        : 480
    property bool compactMenu: false
    property string currentPage: "wifi"
    property bool drawerOpen: false

    signal pageSelected(string page)
    signal closeRequested()
    signal requestSettings(string route)

    readonly property string activePage: {
        if (compactMenu && !currentPage) return "";
        const page = String(currentPage || "wifi").toLowerCase();
        return page === "bluetooth" || page === "hotspot" ? page : "wifi";
    }
    readonly property bool wifiLoaded: wifiLoader.item !== null
    readonly property bool bluetoothLoaded: bluetoothLoader.item !== null
    readonly property bool hotspotLoaded: hotspotLoader.item !== null

    property string vpnState: ""

    Timer {
        interval: 5000
        running: root.drawerOpen && root.activePage === "wifi"
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!vpnReader.running) vpnReader.running = true
    }

    Process {
        id: vpnReader
        command: ["nmcli", "-t", "-f", "TYPE,STATE", "connection", "show", "--active"]
        environment: ({ "LC_ALL": "C" })
        stdout: StdioCollector { id: vpnOutput }
        onExited: code => {
            root.vpnState = code !== 0 ? "unavailable"
                : vpnOutput.text.trim().split("\n").some(line => line === "vpn:activated" || line === "wireguard:activated")
                    ? "active" : "inactive";
        }
    }

    Accessible.role: Accessible.Pane
    readonly property string pageTitle: activePage === "wifi" ? "Wi-Fi"
        : activePage === "bluetooth" ? "Bluetooth" : "Hotspot"

    Accessible.name: pageTitle

    function selectPage(page: string): void {
        if (page === "wifi" || page === "bluetooth" || page === "hotspot")
            pageSelected(page);
    }

    function focusPage(): void {
        if (!drawerOpen || !enabled) return;
        const page = activePage === "wifi" ? wifiLoader.item
            : activePage === "bluetooth" ? bluetoothLoader.item : hotspotLoader.item;
        if (page) page.forceActiveFocus(Qt.PopupFocusReason);
    }

    function handleEscape(): bool {
        const page = activePage === "wifi" ? wifiLoader.item
            : activePage === "bluetooth" ? bluetoothLoader.item : hotspotLoader.item;
        if (!page) return false;
        if (typeof page.handleEscape === "function") {
            const handledByPage = Boolean(page.forgetDialogOpen || page.forgetConfirmationNetwork
                || page.selectedNetwork || page.detailsNetwork || page.pairingPromptType
                || page.expandedDeviceKey || page.actionStage === "pair"
                || page.actionStage === "waiting-agent" || page.isConnecting);
            const result = page.handleEscape();
            return typeof result === "boolean" ? result : handledByPage;
        }

        if (activePage === "wifi") {
            if (page.forgetConfirmationNetwork) {
                page.forgetConfirmationNetwork = null;
                return true;
            }
            if (page.selectedNetwork) {
                page.cancelPassword();
                return true;
            }
            if (page.detailsNetwork) {
                page.detailsNetwork = null;
                return true;
            }
        } else if (activePage === "bluetooth" && page.pairingPromptType) {
            page.answerPairing(false);
            return true;
        }
        return false;
    }

    ShellTheme.GlassSurface {
        anchors.fill: parent
        radius: root.compactMenu ? Tokens.cardRadius : Tokens.panelRadius
        tint: Tokens.panelFill
        tintOpacity: 1
        clip: true
    }

    ColumnLayout {
        id: pages
        anchors.fill: parent
        anchors.margins: root.compactMenu ? Tokens.spaceSm : Tokens.spaceLg
        spacing: root.compactMenu ? 0 : Tokens.spaceMd

        DrawerHeader {
            Layout.fillWidth: true
            visible: !root.compactMenu
            title: root.pageTitle
            icon: root.activePage === "wifi" ? "󰤨"
                : root.activePage === "bluetooth" ? "󰂯" : "󰖩"
            onCloseRequested: root.closeRequested()
        }

        Text {
            id: vpnStatus
            Layout.fillWidth: true
            visible: root.activePage === "wifi" && !root.compactMenu
            text: {
                switch (root.vpnState) {
                case "active": return qsTr("NetworkManager VPN active");
                case "inactive": return qsTr("No NetworkManager VPN detected");
                case "unavailable": return qsTr("NetworkManager VPN status unavailable");
                default: return qsTr("Checking NetworkManager VPN…");
                }
            }
            font.family: Tokens.fontFamily
            font.pixelSize: 11
            color: root.vpnState === "active" ? Tokens.accent : Tokens.text_secondary
            textFormat: Text.PlainText
        }

        Item {
            id: pageStage
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            implicitHeight: root.compactMenu
                ? (root.activePage === "wifi" ? wifiLoader.contentHeight
                    : root.activePage === "bluetooth" ? bluetoothLoader.contentHeight
                    : hotspotLoader.contentHeight) : 0
            clip: true

            Loader {
                id: wifiLoader
                anchors.left: parent.left
                anchors.right: parent.right
                property real contentHeight: item ? item.implicitHeight : 0
                height: parent.height
                active: root.activePage === "wifi"
                visible: active
                sourceComponent: WifiDrawer {
                    drawerOpen: root.drawerOpen
                    compactMenu: root.compactMenu
                    vpnActive: root.vpnState === "active"
                    onRequestSettings: (route) => root.requestSettings(route)
                }
            }
            Loader {
                id: bluetoothLoader
                anchors.left: parent.left
                anchors.right: parent.right
                property real contentHeight: item ? item.implicitHeight : 0
                height: parent.height
                active: root.activePage === "bluetooth"
                visible: active
                sourceComponent: BluetoothDrawer {
                    id: bluetoothDrawer
                    Component.onCompleted: if (root.desktopBackend)
                        bluetoothDrawer.desktopBackend = root.desktopBackend
                    compactMenu: root.compactMenu
                    drawerOpen: root.drawerOpen
                    onRequestSettings: (route) => root.requestSettings(route)
                }
            }
            Loader {
                id: hotspotLoader
                anchors.fill: parent
                property real contentHeight: item ? item.implicitHeight : 0
                active: root.activePage === "hotspot"
                visible: active
                source: "HotspotDrawer.qml"
            }
        }
    }

    Connections {
        target: wifiLoader.item
        ignoreUnknownSignals: true
        function onHotspotPageRequested(): void { root.selectPage("hotspot"); }
        function onCloseRequested(): void { root.closeRequested(); }
    }
    Connections {
        target: bluetoothLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeRequested(); }
    }
}
