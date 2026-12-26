pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Services.Pipewire
import "material"
import "../services"

FocusScope {
    id: root

    signal closeRequested()
    focus: true

    function initialFocus(): void { header.focusClose(Qt.PopupFocusReason); }

    Rectangle {
        anchors.fill: parent
        z: -1
        radius: 26
        color: Tokens.surface
        border.width: 1
        border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.38)
    }

    property var switchingProfile: null
    property var switchingRoute: null
    readonly property bool routeConfirmed: !!switchingRoute && (routeMonitor.cards[switchingRoute.card]?.Route ?? []).some(route =>
        route.index === switchingRoute.index && route.device === switchingRoute.device)
    // PipeWire can publish the route before the corresponding node appears.
    readonly property PwNode routeNode: switchingRoute && routeConfirmed ? Audio.devices.find(node =>
        node.isSink === switchingRoute.output && Number(node.properties["device.id"]) === switchingRoute.card
        && Number(node.properties["card.profile.device"]) === switchingRoute.device) ?? null : null
    onRouteNodeChanged: Qt.callLater(root.finishRouteSwitch)
    function finishRouteSwitch(): void {
        if (profileCommand.running || !routeNode || !switchingRoute) return;
        const target = routeNode;
        profileTimeout.stop();
        switchingRoute = null;
        Audio.selectDevice(target);
    }
    property string profileError: ""
    readonly property bool profileConfirmed: !!switchingProfile
        && routeMonitor.cards[switchingProfile.card]?.Profile?.[0]?.index === switchingProfile.index
    readonly property PwNode profileSink: switchingProfile && profileConfirmed ? Audio.devices.find(node =>
        node.isSink === switchingProfile.output && Number(node.properties["device.id"]) === switchingProfile.card
        && switchingProfile.devices.includes(Number(node.properties["card.profile.device"]))) ?? null : null
    onProfileSinkChanged: Qt.callLater(root.finishProfileSwitch)

    function finishProfileSwitch(): void {
        if (profileCommand.running || !profileSink || !switchingProfile) return;
        const node = profileSink;
        const choice = switchingProfile;
        const device = Number(node.properties["card.profile.device"]);
        const routes = routeMonitor.cards[choice.card]?.Route ?? [];
        profileTimeout.stop();
        switchingProfile = null;
        if (routes.some(route => route.index === choice.route && route.device === device)) {
            Audio.selectDevice(node);
            return;
        }
        const available = availableRoutes(choice.output).find(item => item.card === choice.card
            && item.index === choice.route && item.device === device);
        if (available) switchRoute(available);
        else profileError = qsTr("Could not switch audio route");
    }

    readonly property var alternateOutputs: alternateProfiles(true)
    readonly property var alternateInputs: alternateProfiles(false)
    function alternateProfiles(output: bool): var {
        const choices = [];
        for (const [card, params] of Object.entries(routeMonitor.cards)) {
            const active = params.Profile?.[0]?.index;
            if (active === undefined) continue;
            for (const route of params.EnumRoute ?? []) {
                if (route.direction !== (output ? "Output" : "Input") || route.available === "no"
                        || !route.devices?.length || route.profiles?.includes(active)) continue;
                const profile = (params.EnumProfile ?? []).find(profile =>
                    profile.available !== "no" && route.profiles?.includes(profile.index));
                if (profile && Number.isInteger(route.index)) choices.push({card: Number(card), index: profile.index, route: route.index,
                    devices: route.devices, output: output, label: route.description || route.name});
            }
        }
        return choices;
    }

    readonly property var outputRoutes: availableRoutes(true)
    readonly property var inputRoutes: availableRoutes(false)
    function availableRoutes(output: bool): var {
        const choices = [];
        for (const [card, params] of Object.entries(routeMonitor.cards)) {
            const profile = params.Profile?.[0]?.index;
            for (const route of params.EnumRoute ?? []) {
                if (route.direction !== (output ? "Output" : "Input") || route.available === "no"
                        || !route.profiles?.includes(profile) || !Number.isInteger(route.index)) continue;
                for (const node of Audio.devices) {
                    const device = Number(node.properties["card.profile.device"]);
                    if (node.isSink !== output || Number(node.properties["device.id"]) !== Number(card)
                            || !route.devices?.includes(device)) continue;
                    if ((params.Route ?? []).some(active => active.index === route.index && active.device === device)) continue;
                    choices.push({ card: Number(card), index: route.index, device: device,
                        output: output, label: route.description || route.name });
                }
            }
        }
        return choices;
    }
    function routeLabel(node): string {
        if (!node) return "";
        const card = routeMonitor.cards[node.properties["device.id"]];
        const device = Number(node.properties["card.profile.device"]);
        const active = card?.Route?.find(route => route.device === device);
        if (!active) return "";
        const route = card.EnumRoute?.find(r => r.index === active.index
            && r.direction === (node.isSink ? "Output" : "Input"));
        return route?.description || route?.name || "";
    }

    function switchRoute(choice): void {
        const choices = choice.output ? outputRoutes : inputRoutes;
        if (profileCommand.running || switchingProfile || switchingRoute || Audio.pendingDevice
                || !choices.some(item => item.card === choice.card && item.index === choice.index
                    && item.device === choice.device)) return;
        profileError = "";
        Audio.error = "";
        switchingRoute = choice;
        profileTimeout.restart();
        profileCommand.exec(["pw-cli", "set-param", String(choice.card), "Route",
            "{ index: " + choice.index + ", device: " + choice.device + ", save: false }"]);
    }

    function switchProfile(choice): void {
        const choices = choice.output ? alternateOutputs : alternateInputs;
        if (!choices.some(item => item.card === choice.card && item.index === choice.index
                && item.route === choice.route && item.label === choice.label) || profileCommand.running || switchingProfile || switchingRoute || Audio.pendingDevice) return;
        profileError = "";
        Audio.error = "";
        switchingProfile = choice;
        profileTimeout.restart();
        // A temporary profile switch lets WirePlumber keep handling jack events.
        profileCommand.exec(["pw-cli", "set-param", String(choice.card), "Profile",
            "{ index: " + choice.index + ", save: false }"]);
    }

    Process {
        id: profileCommand
        onExited: code => {
            if (!root.switchingProfile && !root.switchingRoute) return;
            if (code !== 0) profileTimeout.triggered();
            else if (root.switchingProfile) Qt.callLater(root.finishProfileSwitch);
            else Qt.callLater(root.finishRouteSwitch);
        }
    }

    Timer {
        id: profileTimeout
        interval: 2500
        onTriggered: {
            profileTimeout.stop();
            const routeFailed = !!root.switchingRoute;
            root.switchingProfile = null;
            root.switchingRoute = null;
            if (profileCommand.running) profileCommand.running = false;
            root.profileError = routeFailed ? qsTr("Could not switch audio route") : qsTr("Could not switch audio profile");
        }
    }

    function isDisconnected(node: PwNode): bool {
        const card = node?.properties?.["device.id"];
        const port = node?.properties?.["card.profile.device"];
        if (card === undefined || port === undefined) return false;
        const direction = node.isSink ? "Output" : "Input";
        const routes = routeMonitor.cards[card]?.EnumRoute?.filter(route =>
            route.direction === direction && route.devices?.includes(Number(port))) ?? [];
        return routes.length > 0 && routes.every(route => route.available === "no");
    }

    PwObjectTracker {
        objects: Audio.devices
    }

    // PipeWire retains some unplugged ALSA nodes in its graph. Watch their card routes.
    Process {
        id: routeMonitor
        property var cards: ({})
        running: root.visible && Audio.ready
        command: ["pw-dump", "-m", "-N", "PipeWire:Interface:Device"]
        onExited: cards = ({})

        stdout: SplitParser {
            splitMarker: "\n]\n"
            onRead: frame => {
                let objects;
                try {
                    objects = JSON.parse(frame + "\n]");
                } catch (e) {
                    return;
                }
                const cards = Object.assign({}, routeMonitor.cards);
                for (const object of objects) {
                    if (object.info === null) delete cards[object.id];
                    else if (object.info?.params)
                        cards[object.id] = Object.assign({}, cards[object.id], object.info.params);
                }
                routeMonitor.cards = cards;
            }
        }
    }

    clip: true
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Sound")

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        DrawerHeader {
            id: header
            Layout.fillWidth: true
            title: qsTr("Sound")
            icon: "󰕾"
            onCloseRequested: root.closeRequested()
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.profileError || Audio.error || (!Audio.ready ? qsTr("PipeWire unavailable") : "")
            color: root.profileError || Audio.error ? Tokens.danger : Tokens.text_secondary
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
        }

        Flickable {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: controls.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: controls
                width: scroll.width
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true

                    QuickSettingSlider {
                        Layout.fillWidth: true
                        icon: Audio.micMuted ? "󰍭" : "󰍬"
                        label: qsTr("Mic gain")
                        device: Audio.source
                        commitOnRelease: true
                        available: Audio.micAvailable && !Audio.micBusy
                        value: Audio.micVolume
                        valueText: !Audio.micAvailable ? qsTr("Unavailable")
                            : Math.round(Audio.micVolume * 100) + "%"
                                + (Audio.micVolume > 1 ? qsTr(" · Boost") : "")
                        onValueRequested: value => Audio.setMicVolume(value)
                    }

                    QuickSettingTile {
                        Layout.preferredWidth: 112
                        Layout.preferredHeight: 56
                        icon: Audio.micMuted ? "󰍭" : "󰍬"
                        label: qsTr("Mic")
                        sublabel: !Audio.micAvailable ? qsTr("Unavailable")
                            : Audio.micMuted ? qsTr("Muted") : qsTr("On")
                        active: Audio.micMuted
                        available: Audio.micAvailable
                        pending: Audio.micBusy
                        onActivated: Audio.toggleMicMute()
                    }
                }

                DeviceSection {
                    Layout.fillWidth: true
                    output: true
                }

                DeviceSection {
                    Layout.fillWidth: true
                    output: false
                }
            }
        }
    }

    component DeviceSection: ColumnLayout {
        id: section
        required property bool output
        readonly property PwNode current: output ? Audio.sink : Audio.source
        readonly property list<PwNode> devices: Audio.devices.filter(node => node.isSink === output)
            .sort((first, second) => Number(second === current) - Number(first === current))

        Text {
            Layout.fillWidth: true
            text: section.output ? qsTr("Output devices") : qsTr("Input devices")
            color: Tokens.text_secondary
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }

        Text {
            Layout.fillWidth: true
            visible: Audio.ready && (!section.current || section.devices.length === 0)
            text: section.devices.length === 0 ? qsTr("No devices available") : qsTr("No default device")
            color: Tokens.text_secondary
            font.pixelSize: 12
            elide: Text.ElideRight
        }

        Repeater {
            model: section.devices

            QuickSettingTile {
                required property PwNode modelData
                readonly property bool disconnected: root.isDisconnected(modelData)
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                icon: section.output ? "󰕾" : "󰍬"
                readonly property string deviceName: modelData?.nickname || modelData?.description || modelData?.name || ""
                readonly property string port: root.routeLabel(modelData)
                label: port && port !== deviceName ? port + " · " + deviceName : deviceName
                sublabel: active && disconnected ? qsTr("Current default · Unplugged")
                    : active ? qsTr("Current default") : disconnected ? qsTr("Unplugged") : ""
                active: modelData !== null && modelData === section.current
                available: modelData !== null && !disconnected && Audio.pendingDevice === null
                    && !root.switchingProfile && !root.switchingRoute
                pending: modelData !== null && Audio.pendingDevice === modelData
                onActivated: {
                    root.profileError = "";
                    Audio.selectDevice(modelData);
                }
            }
        }
        Repeater {
            model: section.output ? root.outputRoutes : root.inputRoutes
            QuickSettingTile {
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                icon: section.output ? "󰕾" : "󰍬"
                label: modelData.label
                available: !root.switchingProfile && !root.switchingRoute && !Audio.pendingDevice
                pending: root.switchingRoute?.card === modelData.card && root.switchingRoute?.index === modelData.index
                    && root.switchingRoute?.device === modelData.device
                onActivated: root.switchRoute(modelData)
            }
        }
        Repeater {
            model: section.output ? root.alternateOutputs : root.alternateInputs

            QuickSettingTile {
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                icon: section.output ? "󰕾" : "󰍬"
                label: modelData.label
                available: !root.switchingProfile && !root.switchingRoute && !Audio.pendingDevice
                pending: root.switchingProfile?.card === modelData.card
                    && root.switchingProfile?.index === modelData.index && root.switchingProfile?.route === modelData.route
                onActivated: root.switchProfile(modelData)
            }
        }

    }
}
