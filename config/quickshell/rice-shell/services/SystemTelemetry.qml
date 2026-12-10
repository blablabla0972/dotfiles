pragma Singleton
pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

Scope {
    id: root

    property var sample: ({})
    property bool sampleHealthy: false
    property var processes: []
    property int processViews: 0
    readonly property bool processesRequested: processViews > 0
    onProcessesRequestedChanged: if (processesRequested) refreshProcesses()
    readonly property var history: retained.history
    property alias memoryChart: retained.memoryChart

    PersistentProperties {
        id: retained
        reloadableId: "systemTelemetryHistory"
        property var history: []
        property bool memoryChart: false
    }

    function validPercent(value): bool {
        return typeof value === "number" && isFinite(value) && value >= 0 && value <= 100;
    }

    function validSnapshot(data): bool {
        if (!data || typeof data !== "object" || Array.isArray(data)) return false;
        if (data.hostname !== undefined && typeof data.hostname !== "string") return false;
        if (data.uptime !== undefined && data.uptime !== null && typeof data.uptime !== "string") return false;
        var hasKnownField = typeof data.hostname === "string";
        var metrics = ["cpu_pct", "ram_pct", "disk_pct"];
        for (var i = 0; i < metrics.length; i++) {
            var key = metrics[i];
            if (data[key] === undefined) continue;
            hasKnownField = true;
            if (data[key] !== null && !root.validPercent(data[key])) return false;
        }
        return hasKnownField;
    }

    Timer {
        id: processRestart
        interval: 1500
        repeat: false
        onTriggered: root.start()
    }

    Timer {
        id: sampleWatchdog
        interval: 12000
        repeat: false
        onTriggered: {
            root.sampleHealthy = false;
            if (telemetryProcess.running) telemetryProcess.running = false;
        }
    }

    function start(): void {
        if (!telemetryProcess.running) telemetryProcess.running = true;
    }

    function refreshProcesses(): void {
        if (processesRequested && !processReader.running) processReader.running = true;
    }

    Process {
        id: processReader
        command: ["python3", Quickshell.shellDir + "/dashboard/telemetry.py", "--processes"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const rows = JSON.parse(text);
                    root.processes = Array.isArray(rows) ? rows : [];
                } catch (error) {
                    root.processes = [];
                }
            }
        }
    }

    Process {
        id: telemetryProcess
        command: ["python3", Quickshell.shellDir + "/dashboard/telemetry.py", "--watch-summary"]
        onRunningChanged: {
            if (running) {
                processRestart.stop();
                sampleWatchdog.restart();
            } else {
                sampleWatchdog.stop();
                root.sampleHealthy = false;
                processRestart.restart();
            }
        }
        stdout: SplitParser {
            onRead: line => {
                try {
                    const data = JSON.parse(line);
                    if (!root.validSnapshot(data)) {
                        root.sampleHealthy = false;
                        return;
                    }
                    root.sample = data;
                    root.sampleHealthy = true;
                    sampleWatchdog.restart();
                    root.refreshProcesses();
                    retained.history = retained.history.concat([{
                        cpu: root.validPercent(data.cpu_pct) ? data.cpu_pct : null,
                        ram: root.validPercent(data.ram_pct) ? data.ram_pct : null
                    }]).slice(-30);
                } catch (e) {
                    root.sampleHealthy = false;
                }
            }
        }
    }
}
