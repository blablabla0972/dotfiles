pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    id: root

    required property string output
    required property var captures
    required property var connected
    required property string powerState
    required property int percentage
    required property bool quiet
    required property bool modalOpen
    property var previous: null
    property string lastPower: ""
    property var notice: null
    readonly property var privacy: {
        if (!captures.length) return [];
        const labels = { screen: qsTr("Screen sharing"), camera: qsTr("Camera"), microphone: qsTr("Microphone") };
        const icons = { screen: "󰍹", camera: "󰄀", microphone: "󰍬" };
        const kinds = ["screen", "camera", "microphone"].filter(key => captures.includes(key));
        if (!kinds.length) return [];
        return [{ kind: "privacy", id: "capture", generation: 1, createdAt: 0, status: "running",
            glyph: icons[kinds[0]], title: labels[kinds[0]], subtitle: kinds.map(key => labels[key]).join(" · ") }];
    }
    function announce(status: string, title: string, glyph: string, subtitle: string): void {
        if (quiet || modalOpen || !output) return;
        notice = { kind: "device", id: "device", monitor: output, generation: Date.now(), createdAt: 0,
            status, title, glyph, subtitle };
        expiry.restart();
    }
    property Timer expiry: Timer {
        interval: 3400
        onTriggered: root.notice = null
    }
    onQuietChanged: if (quiet) notice = null
    onPowerStateChanged: {
        if (powerState && lastPower && powerState !== lastPower)
            announce(powerState, qsTr("Battery · %1%").arg(percentage),
                powerState === "unplugged" ? "󰁹" : "󰂄", "");
        lastPower = powerState;
    }
    onConnectedChanged: Qt.callLater(reconcile)
    function reconcile(): void {
        const old = previous;
        previous = connected;
        if (!old || !connected) return;
        const added = connected.filter(d => !old.some(before => before.id === d.id));
        const removed = old.filter(d => !connected.some(after => after.id === d.id));
        if (added.length + removed.length > 1) {
            const changes = [];
            if (added.length) changes.push(qsTr("Connected · %1").arg(added.map(d => d.title).join(", ")));
            if (removed.length) changes.push(qsTr("Disconnected · %1").arg(removed.map(d => d.title).join(", ")));
            announce("changed", qsTr("Bluetooth · +%1 / −%2").arg(added.length).arg(removed.length),
                "󰂯", changes.join(" · "));
            return;
        }
        const device = added[0] ?? removed[0];
        if (!device) return;
        const battery = added.length && device.level >= 0 ? qsTr(" · %1%").arg(device.level) : "";
        announce(added.length ? "connected" : "disconnected", device.title + battery,
            device.audio ? "󰋋" : "󰂯", qsTr("Bluetooth"));
    }
}
