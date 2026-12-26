pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

QtObject {
    id: root
    property string vpn: ""
    property var airplane: null
    property string operation: ""
    property bool reading: false
    readonly property bool busy: operation !== ""
    property int requestedProfile: -1
    signal errorOccurred(string message)

    function refresh(): void {
        // Process.running turns true asynchronously. Reserve the read before
        // launching it so a click in the same frame cannot race our lock.
        if (reading || busy) return;
        reading = true;
        reader.running = true;
    }

    function change(action: string): void {
        if (busy || !["vpn-on", "vpn-off", "airplane-on", "airplane-off"].includes(action)) return;
        operation = action;
        if (!reading) writer.running = true;
    }

    function accept(text: string): void {
        let data;
        try { data = JSON.parse(text); } catch (_) { data = {}; }
        vpn = data.vpn || "";
        airplane = data.airplane ?? null;
    }

    function cycleProfile(): void {
        if (typeof RiceProfiles !== "undefined") {
            RiceProfiles.cycle();
            return;
        }
        if (requestedProfile !== -1 || SystemTelemetry.profile < 0) return;
        const modes = [PowerProfile.PowerSaver, PowerProfile.Balanced];
        if (SystemTelemetry.hasPerformanceProfile) modes.push(PowerProfile.Performance);
        requestedProfile = modes[(modes.indexOf(SystemTelemetry.profile) + 1) % modes.length];
        profileWriter.command = ["timeout", "4s", "powerprofilesctl", "set",
            requestedProfile === PowerProfile.PowerSaver ? "power-saver"
            : requestedProfile === PowerProfile.Performance ? "performance" : "balanced"];
        profileWriter.running = true;
    }

    function confirmProfile(): void {
        if (requestedProfile === -1) return;
        if (SystemTelemetry.profile !== requestedProfile)
            errorOccurred(qsTr("Could not change power profile."));
        requestedProfile = -1;
    }

    property Process profileWriter: Process {
        onExited: code => {
            if (code || SystemTelemetry.profile === root.requestedProfile) root.confirmProfile();
            else profileTimeout.restart();
        }
    }
    property Timer profileTimeout: Timer { interval: 4000; onTriggered: root.confirmProfile() }
    property Connections profileReadback: Connections {
        target: SystemTelemetry
        function onProfileChanged() {
            if (profileTimeout.running && SystemTelemetry.profile === root.requestedProfile) {
                profileTimeout.stop();
                root.confirmProfile();
            }
        }
    }

    readonly property string backend: Quickshell.env("RICE_HELPERS_BINARY") || ""
    function commandFor(action: string): list<string> {
        return backend ? [backend, "laptop-controls", action]
            : ["python3", "-B", Quickshell.shellDir + "/services/laptop_controls.py", action];
    }

    property Process reader: Process {
        command: root.commandFor("status")
        stdout: StdioCollector { id: snapshot }
        onExited: code => {
            root.reading = false;
            if (root.busy) writer.running = true;
            else root.accept(code === 0 ? snapshot.text : "{}");
        }
    }
    property Process writer: Process {
        command: root.commandFor(root.operation)
        stdout: StdioCollector { id: result }
        onExited: code => {
            const action = root.operation;
            root.operation = "";
            if (code) {
                root.errorOccurred(action.startsWith("vpn") ? qsTr("Check Tailscale login and operator permission.")
                    : qsTr("Could not change radio state."));
                root.refresh();
            } else root.accept(result.text);
        }
    }
}
