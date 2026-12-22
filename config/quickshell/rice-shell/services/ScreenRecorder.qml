pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "ActivityState.js" as State

QtObject {
    id: root

    readonly property string unit: "rice-screen-recording.service"
    property string state: ""
    property bool starting: false
    property bool selectingRegion: false
    property bool stopping: false
    property string cancellingInvocation: ""
    property bool refreshQueued: false
    property bool statusKnown: false
    property int statusFailures: 0
    property string currentInvocation: ""
    readonly property bool canCancelStartup: statusKnown && !operation.running && !stopping
        && (state === "activating" || (state === "active" && !activity?.output))
        && currentInvocation.length === 32
    property var activity: null
    property int ticksPerSecond: 0
    readonly property bool recording: state === "active" || state === "deactivating"
    readonly property bool statusUnavailable: !statusKnown && statusFailures >= 2 && !status.running && !operation.running
    readonly property bool pending: !statusKnown || operation.running || starting || stopping
        || state === "activating" || state === "deactivating" || (recording && !activity?.output)
    signal errorOccurred(string message)

    function toggle(mode, audio): void {
        if (statusUnavailable) {
            statusFailures = 0;
            requestStatus();
            return;
        }
        if (canCancelStartup) {
            cancelStartup();
            return;
        }
        if (pending) return;
        if (recording) stop(activity?.generation);
        else {
            if ((mode && !["full", "region"].includes(mode))
                    || (audio && !["none", "system", "mic", "both"].includes(audio))) return;
            starting = true;
            const now = Date.now();
            activity = {
                id: "recording", kind: "recording", generation: "pending-" + now,
                revision: 0, createdAt: now, updatedAt: now, expiresAt: null,
                title: qsTr("Screen recording"), source: "Rice Shell", status: "starting",
                startedAt: 0, monitor: "", output: "", file: "", canStop: false
            };
            feedback.stop();
            const startCommand = ["systemd-run", "--user", "--quiet", "--unit=" + unit, "--property=Type=exec",
                "--property=KillSignal=SIGINT", "--property=TimeoutStopSec=15s",
                // Transient ExecStopPost does not expand the %E unit-file specifier.
                "--setenv=RICE_RECORD_SCRIPT=" + (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
                    + "/hypr/scripts/screen-record.sh",
                "--property=ExecStopPost=/bin/bash ${RICE_RECORD_SCRIPT} finished",
                "--setenv=WAYLAND_DISPLAY=" + Quickshell.env("WAYLAND_DISPLAY"),
                "--setenv=HYPRLAND_INSTANCE_SIGNATURE=" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE"),
                "/bin/bash", "${RICE_RECORD_SCRIPT}"];
            if (mode === "region") {
                selectingRegion = true;
                startCommand.push("--region");
            }
            if (audio && audio !== "none") startCommand.push("--audio=" + audio);
            const command = state === "failed"
                ? ["/bin/bash", "-c", 'systemctl --user reset-failed "$1" && shift && exec "$@"', "rice", unit].concat(startCommand)
                : startCommand;
            runOperation("10s", command);
        }
    }

    // Keep another shell instance from reusing the unit between show and stop.
    function runOperation(limit, command): void {
        const lock = Quickshell.env("XDG_RUNTIME_DIR") + "/rice-recording.lock";
        operation.command = ["/usr/bin/timeout", "--kill-after=2s", limit,
            "flock", "--nonblock", "--conflict-exit-code", "73", lock].concat(command);
        operation.running = true;
    }

    function cancelStartup(): void {
        if (!canCancelStartup) return;
        cancellingInvocation = currentInvocation;
        stopInvocation(currentInvocation);
    }

    function stop(generation): void {
        if (pending || !recording || !activity?.canStop || activity.generation !== generation) return;
        stopInvocation(generation);
    }

    function stopInvocation(generation): void {
        stopping = true;
        if (activity) activity = Object.assign({}, activity, { status: "stopping", canStop: false,
            revision: activity.revision + 1, updatedAt: Date.now() });
        runOperation("20s", ["/bin/bash", "-c",
            'current=$(systemctl --user show -p InvocationID --value "$1") && [ "$current" = "$2" ] || exit 75; exec systemctl --user stop "$1"',
            "rice", unit, generation]);
    }

    function requestStatus(): void {
        if (status.running) refreshQueued = true;
        else status.running = true;
    }

    function finish(failed: bool): void {
        const cancelled = cancellingInvocation !== "" || selectingRegion;
        selectingRegion = false;
        cancellingInvocation = "";
        starting = false;
        stopping = false;
        if (!activity || State.terminal.includes(activity.status)) return;
        const now = Date.now();
        activity = Object.assign({}, activity, { status: failed ? "failed" : cancelled ? "cancelled" : "completed", canStop: false,
            revision: activity.revision + 1, updatedAt: now, expiresAt: now + State.terminalHold });
        feedback.restart();
        if (failed) errorOccurred(qsTr("Screen recording failed."));
    }

    function applyStatus(result): void {
        if (!result.state) return;
        state = result.state;
        currentInvocation = result.invocation || "";
        if (currentInvocation && currentInvocation !== cancellingInvocation) cancellingInvocation = "";
        if (recording) {
            let details = activity?.generation === result.invocation && activity?.output ? activity : null;
            if (!details && result.pid > 0 && result.invocation && result.startedAt > 0) {
                const path = "/proc/" + result.pid + "/cmdline";
                if (argumentsFile.path === path) argumentsFile.reload();
                else argumentsFile.path = path;
                details = State.recorderArguments(argumentsFile.text());
            }
            if (details) {
                if (ticksPerSecond === 0) {
                    if (!clockTicks.running) clockTicks.running = true;
                    return;
                }
                let startedBootMs = details.startedBootMs ?? -1;
                if (startedBootMs < 0 && result.pid > 0 && ticksPerSecond > 0) {
                    statFile.path = "/proc/" + result.pid + "/stat";
                    startedBootMs = State.processStartedBoot(statFile.text(), ticksPerSecond, result.pid);
                }
                const nextStatus = stopping || state === "deactivating" ? "stopping" : "recording";
                if (activity?.generation !== result.invocation || activity.status !== nextStatus
                        || activity.canStop !== (nextStatus === "recording")) {
                    activity = {
                        id: "recording", kind: "recording", generation: result.invocation,
                        status: nextStatus, source: "Rice Shell", title: qsTr("Screen recording"),
                        revision: activity?.generation === result.invocation ? activity.revision + 1 : 0,
                        createdAt: result.startedAt || details.startedAt, updatedAt: Date.now(), expiresAt: null,
                        startedAt: result.startedAt || details.startedAt, startedBootMs,
                        monitor: details.output, output: details.output, file: details.file,
                        canStop: nextStatus === "recording"
                    };
                }
                selectingRegion = false;
                starting = false;
            } else if (activity?.output) activity = null;
        } else if (!operation.running && state !== "activating") {
            finish(state === "failed" || (starting && !selectingRegion && !cancellingInvocation)
                || (!!result.result && result.result !== "success"));
        }
    }

    Component.onCompleted: requestStatus()

    // Keep failed transient units until the next explicit start so Result remains observable.

    property Timer refresh: Timer {
        interval: 1000
        repeat: true
        running: root.statusKnown
            ? root.recording || root.starting || root.stopping || root.state === "activating"
            : root.statusFailures < 2
        onTriggered: if (!status.running) root.requestStatus()
    }

    property Timer feedbackExpiry: Timer {
        id: feedback
        interval: State.terminalHold
        onTriggered: root.activity = null
    }

    property Process clockResolution: Process {
        id: clockTicks
        command: ["getconf", "CLK_TCK"]
        stdout: StdioCollector { id: ticks }
        onExited: code => {
            const value = Number(ticks.text.trim());
            root.ticksPerSecond = code === 0 && Number.isInteger(value) && value > 0 ? value : -1;
            root.requestStatus();
        }
    }

    property FileView recorderStatFile: FileView {
        id: statFile
        printErrors: false
        preload: false
        blockAllReads: true
    }

    property FileView recorderArgumentsFile: FileView {
        id: argumentsFile
        printErrors: false
        preload: false
        blockAllReads: true
    }

    property Process status: Process {
        command: ["/usr/bin/timeout", "--signal=KILL", "3s", "systemctl", "--user", "show", "--timestamp=unix",
            "--property=ActiveState,MainPID,InvocationID,ExecMainStartTimestamp,Result", root.unit]
        stdout: StdioCollector { id: result }
        onExited: code => {
            if (root.refreshQueued) {
                root.refreshQueued = false;
                Qt.callLater(root.requestStatus);
                return;
            }
            const snapshot = State.recorderStatus(result.text);
            root.statusKnown = code === 0 && !!snapshot.state;
            if (root.statusKnown) {
                root.statusFailures = 0;
                root.applyStatus(snapshot);
            } else {
                root.statusFailures += 1;
                root.currentInvocation = "";
                if (root.activity?.canStop)
                    root.activity = Object.assign({}, root.activity, { canStop: false,
                        revision: root.activity.revision + 1, updatedAt: Date.now() });
            }
        }
    }

    property Process operation: Process {
        onExited: code => {
            root.statusKnown = false;
            root.statusFailures = 0;
            root.stopping = false;
            if (code === 73) {
                root.selectingRegion = false;
                if (root.starting && !root.cancellingInvocation) {
                    root.starting = false;
                    root.activity = null;
                }
                root.cancellingInvocation = "";
                root.errorOccurred(qsTr("Another recording operation is in progress."));
            } else if (code !== 0) {
                if (root.starting && !root.cancellingInvocation) root.finish(true);
                else {
                    root.cancellingInvocation = "";
                    root.errorOccurred(code === 75 ? qsTr("Recording changed before stop.")
                        : qsTr("Screen recording could not be stopped."));
                }
            }
            root.requestStatus();
        }
    }
}
