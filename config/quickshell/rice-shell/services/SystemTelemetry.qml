pragma Singleton
pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Scope {
    id: root
    property var desktopBackend: null

    // The native cache may outlive the daemon. Gio reloads properties for each new owner.
    property var power: null
    readonly property var noBattery: ({ready: false, isPresent: false, isLaptopBattery: false,
        percentage: 0, state: 0, changeRate: 0})
    readonly property var battery: power ? (power.battery ?? noBattery) : UPower.displayDevice
    readonly property bool usingBattery: power ? power.onBattery === true : UPower.onBattery
    readonly property bool hasBattery: battery.ready && battery.isPresent && battery.isLaptopBattery
    readonly property int charge: hasBattery ? Math.round(Math.max(0, Math.min(1, battery.percentage)) * 100) : 0
    readonly property bool profileMonitored: power !== null
    readonly property int profile: !profileMonitored ? PowerProfiles.profile
        : power.profile === "power-saver" ? PowerProfile.PowerSaver
        : power.profile === "balanced" ? PowerProfile.Balanced
        : power.profile === "performance" ? PowerProfile.Performance : -1
    readonly property bool hasPerformanceProfile: profileMonitored ? power.performance === true
        : PowerProfiles.hasPerformanceProfile

    function setProfile(value: int): void {
        if (value === profile || profile < 0) return;
        const mode = value === PowerProfile.PowerSaver ? "power-saver"
            : value === PowerProfile.Balanced ? "balanced"
            : value === PowerProfile.Performance ? "performance" : "";
        if (!mode || root.desktopBackend?.call("power", ["set", mode])) return;
        // A write equal to the stale native value can be ignored by the setter.
        if (PowerProfiles.profile !== value) PowerProfiles.profile = value;
        else Quickshell.execDetached(["timeout", "4s", "powerprofilesctl", "set", mode]);
    }

    property var sample: ({})
    property bool sampleHealthy: false
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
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
        command: root.nativeBackend ? [root.backendDir + "/rice-telemetry", "--processes"]
            : ["python3", Quickshell.shellDir + "/dashboard/telemetry.py", "--processes"]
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
        command: root.nativeBackend ? [root.backendDir + "/rice-telemetry", "--watch-summary"]
            : ["python3", Quickshell.shellDir + "/dashboard/telemetry.py", "--watch-summary"]
        onRunningChanged: {
            if (running) {
                processRestart.stop();
                sampleWatchdog.restart();
            } else {
                sampleWatchdog.stop();
                if (root.profileMonitored) root.power = ({ battery: null, profile: "" });
                root.sampleHealthy = false;
                processRestart.restart();
            }
        }
        stdout: SplitParser {
            onRead: line => {
                try {
                    const data = JSON.parse(line);
                    if (typeof data?.power?.profile === "string" && data.power.battery !== undefined) {
                        root.power = data.power;
                        return;
                    }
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
