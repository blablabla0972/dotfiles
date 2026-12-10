pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    readonly property string unit: "rice-screen-recording.service"
    property string state: ""
    property bool starting: false
    readonly property bool recording: state === "active" || state === "deactivating"
    readonly property bool pending: !state || operation.running || starting || state === "activating" || state === "deactivating"
    signal errorOccurred(string message)

    function toggle(): void {
        if (pending) return;
        starting = !recording;
        operation.command = recording ? ["systemctl", "--user", "stop", unit]
            : ["systemd-run", "--user", "--quiet", "--collect", "--unit=" + unit, "--property=Type=exec",
               "--property=KillSignal=SIGINT", "--property=TimeoutStopSec=15s",
               "--setenv=WAYLAND_DISPLAY=" + Quickshell.env("WAYLAND_DISPLAY"),
               "--setenv=HYPRLAND_INSTANCE_SIGNATURE=" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE"),
               "/bin/bash", Quickshell.env("HOME") + "/.config/hypr/scripts/screen-record.sh"];
        operation.running = true;
    }

    Component.onCompleted: status.running = true

    property Timer refresh: Timer {
        interval: 1000
        repeat: true
        running: root.recording || root.state === "activating"
        onTriggered: status.running = true
    }

    property Process status: Process {
        command: ["systemctl", "--user", "show", "--property=ActiveState", "--value", root.unit]
        stdout: StdioCollector {
            onStreamFinished: {
                root.state = text.trim() || "inactive";
                if (root.starting && !operation.running && root.state !== "activating") {
                    root.starting = false;
                    if (!root.recording) root.errorOccurred(qsTr("Screen recording could not start."));
                }
            }
        }
    }

    property Process operation: Process {
        onExited: code => {
            status.running = true;
            if (code !== 0) {
                root.starting = false;
                root.errorOccurred(qsTr("Screen recording could not be changed."));
            }
        }
    }
}
