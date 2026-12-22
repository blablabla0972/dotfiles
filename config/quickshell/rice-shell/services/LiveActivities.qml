pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "ActivityState.js" as State

QtObject {
    id: root

    property var outputs: []
    property string focusedOutput: ""
    property var recorder: null

    property var registry: State.registry()
    property var publishedTasks: []
    property var focus: null
    property var stopwatch: null
    property int completedMinutes: 0
    property string lastWatch: ""
    readonly property string splitSummary: stopwatch?.splits?.length ? describeSplit(stopwatch.splits) : ""
    function describeSplit(splits): string {
        const last = splits?.[splits.length - 1];
        return last ? last.label + " · " + State.formatDuration(last.interval, true) : "";
    }
    readonly property bool persistWatch: Quickshell.env("RICE_PERSIST_STOPWATCH") === "1"
        && (Quickshell.env("XDG_RUNTIME_DIR") || "").startsWith("/")
    property FileView bootIdentity: FileView {
        path: root.persistWatch ? "/proc/sys/kernel/random/boot_id" : ""
        blockAllReads: true
        preload: false
        printErrors: false
    }
    property FileView watchFile: FileView {
        path: root.persistWatch ? Quickshell.env("XDG_RUNTIME_DIR") + "/rice-stopwatch.json" : ""
        preload: false
        printErrors: false
        blockAllReads: true
        blockWrites: true
        atomicWrites: true
        onSaveFailed: root.storageError = qsTr("Stopwatch could not be saved")
        onSaved: root.storageError = ""
    }
    property string storageError: ""
    property double stopwatchGeneration: 0
    readonly property bool stopwatchTicking: stopwatch?.status === "running"
    property bool restored: false
    property double bootMs: -1
    readonly property bool recorderTicking: ["recording", "stopping"].includes(recorder?.activity?.status)
    readonly property var recording: {
        const row = recorder?.activity;
        if (!row) return null;
        const start = row.startedBootMs >= 0 ? row.startedBootMs : root.storage.recordingStartBoot;
        const end = State.terminal.includes(row.status) ? root.storage.recordingEndBoot : bootMs;
        const elapsed = start >= 0 && end >= start
            ? Math.floor((end - start) / 1000) * 1000 : null;
        return Object.assign({}, row, { monitor: State.owner(root.storage.recordingMonitor || row.monitor, outputs, focusedOutput),
            elapsedMs: elapsed, time: elapsed === null ? "" : State.formatDuration(elapsed, true),
            capabilities: row.status === "recording" && row.canStop ? ["stop"] : [] });
    }
    readonly property var focusActivity: {
        if (!focus) return null;
        const left = State.focusRemaining(focus, focus.status === "running" ? bootMs : focus.updatedAt);
        return Object.assign({}, focus, { title: focus.phase === "break" ? qsTr("Break timer") : qsTr("Focus timer"),
            subtitle: "", remainingMs: left,
            progress: 1 - left / focus.duration, time: State.formatDuration(left, false),
            capabilities: focus.status === "running" ? ["pause", "end", "reset"]
                : focus.status === "paused" ? ["resume", "end", "reset"] : ["reset"] });
    }
    readonly property var stopwatchActivity: {
        if (!stopwatch) return null;
        const elapsedMs = State.stopwatchElapsed(stopwatch, stopwatchTicking ? bootMs : stopwatch.updatedAt);
        return Object.assign({}, stopwatch, { title: qsTr("Stopwatch"), elapsedMs,
            time: State.formatDuration(Math.floor(elapsedMs / 1000) * 1000, true),
            subtitle: storageError || splitSummary,
            capabilities: [stopwatchTicking ? "pause" : "resume", "end"].concat(
                stopwatchTicking && (stopwatch.splits?.length ?? 0) < 32 ? ["split"] : []) });
    }
    readonly property var activities: publishedTasks.concat(focusActivity || [], stopwatchActivity || [], recording || [])

    required property PersistentProperties storage
    property Connections reloadConnection: Connections {
        target: root.storage
        function onReloaded(): void { root.restore(); }
    }

    property FileView bootClock: FileView {
        path: "/proc/uptime"
        preload: false
        printErrors: false
        blockAllReads: true
    }

    function readBootTime(): double {
        // Fixed-size kernel read. Boottime includes sleep and ignores civil clock edits.
        bootClock.reload();
        const sample = State.bootTime(bootClock.text());
        if (sample >= 0) bootMs = sample;
        return sample;
    }

    function restore(): void {
        completedMinutes = root.storage.completedMinutes ?? 0;
        lastWatch = root.storage.lastWatch ?? "";
        let savedStopwatch = root.storage.stopwatchJson ?? "";
        if (persistWatch && !savedStopwatch) {
            try {
                const saved = JSON.parse(watchFile.text() || "null");
                if (saved?.boot && saved.boot === bootIdentity.text().trim()) savedStopwatch = saved.row;
            } catch (_) {}
        }
        if (root.storage.focusJson || savedStopwatch) {
            const now = readBootTime();
            if (now >= 0 && root.storage.focusJson) setFocus(State.restoreFocus(root.storage.focusJson, now));
            if (now >= 0 && savedStopwatch) setStopwatch(State.restoreStopwatch(savedStopwatch, now));
        }
        if (root.storage.externalJson) registry = State.restoreExternal(root.storage.externalJson, readBootTime(), Date.now());
        syncOutputs();
        restored = true;
    }

    function setFocus(row): void {
        if (row?.status === "completed" && row.phase !== "break") {
            completedMinutes = row.duration / 60000;
            if ("completedMinutes" in storage) storage.completedMinutes = completedMinutes;
        }
        focus = row;
        root.storage.focusJson = row ? JSON.stringify(row) : "";
    }

    function startFocus(minutes: real, monitor: string, isBreak = false): string {
        if (!State.focusDuration(minutes)) return qsTr("Enter a duration from 1 to 180 minutes.");
        const now = readBootTime();
        if (now < 0) return qsTr("Timer clock is unavailable.");
        const current = State.focusCommand(focus, "tick", now);
        if (current !== focus) setFocus(current);
        if (focus && State.live.includes(focus.status)) return qsTr("A focus timer is already active.");
        setFocus(State.focusStart(minutes, now, State.owner(monitor, outputs, focusedOutput), isBreak ? "break" : "work"));
        return "";
    }

    function setStopwatch(row): void {
        stopwatch = row;
        if (row) stopwatchGeneration = row.generation;
        const json = row ? JSON.stringify(row) : "";
        if ("stopwatchJson" in root.storage) root.storage.stopwatchJson = json;
        if (persistWatch) watchFile.setText(row ? JSON.stringify({ boot: bootIdentity.text().trim(), row: json }) : "");
    }

    function split(label: string): bool {
        if (!stopwatchTicking) return false;
        const next = State.markSplit(stopwatch, readBootTime(), label);
        if (next === stopwatch) return false;
        setStopwatch(next);
        return true;
    }

    function startStopwatch(monitor: string): string {
        if (stopwatch) return qsTr("A stopwatch is already active.");
        const now = readBootTime();
        const row = State.stopwatchStart(now, State.owner(monitor, outputs, focusedOutput), stopwatchGeneration);
        if (!row) return qsTr("Cannot start the stopwatch.");
        lastWatch = "";
        if ("lastWatch" in storage) storage.lastWatch = "";
        setStopwatch(row);
        return "";
    }

    function control(key: string, action: string): void {
        if (!key) return;
        if (action === "stop" && key === State.identity(recording) && recording?.capabilities.includes("stop")) {
            recorder.stop(recording.generation);
        } else if (key === State.identity(focus) && focusActivity?.capabilities.includes(action)) {
            const now = readBootTime();
            if (now < 0) return;
            const next = State.focusCommand(focus, action === "reset" ? "tick" : action, now);
            if (next !== focus) setFocus(next);
            if (action === "reset") setFocus(null);
        } else if (key === State.identity(stopwatch) && stopwatchActivity?.capabilities.includes(action)) {
            if (action === "split") {
                split(qsTr("Lap %1").arg((stopwatch.splits?.length ?? 0) + 1));
                return;
            }
            const now = readBootTime();
            if (action === "end") {
                lastWatch = qsTr("Last · %1").arg(State.formatDuration(
                    State.stopwatchElapsed(stopwatch, now >= 0 ? now : bootMs), true));
                if (splitSummary) lastWatch += " · " + splitSummary;
                if ("lastWatch" in storage) storage.lastWatch = lastWatch;
            }
            const next = State.stopwatchCommand(stopwatch, action, now);
            if (next !== stopwatch) setStopwatch(next);
        }
    }

    function expose(): void { publishedTasks = registry.rows; }

    function external(action: string, payload: string): string {
        const previousRows = registry.rows;
        const next = State.request(registry, action, payload, readBootTime(), outputs, focusedOutput, Date.now());
        registry = next.registry;
        if (registry.rows !== previousRows) {
            root.storage.externalJson = JSON.stringify(registry);
            if (!publishTimer.running) publishTimer.start();
        }
        return JSON.stringify(next.response);
    }

    function list(): string {
        const now = readBootTime();
        const offset = Date.now() - now;
        const tasks = State.sweep(registry, now).rows.map(row => State.civilRow(row, offset));
        return JSON.stringify({ ok: true, activities: tasks.concat(focusActivity || [], stopwatchActivity || [], recording || []) });
    }

    function syncOutputs(): void {
        registry = Object.assign({}, registry, { rows: State.rehome(registry.rows, outputs, focusedOutput) });
        if (registry.rows.length) root.storage.externalJson = JSON.stringify(registry);
        const monitor = focus ? State.owner(focus.monitor, outputs, focusedOutput) : "";
        if (monitor && monitor !== focus.monitor) setFocus(Object.assign({}, focus, { monitor }));
        if (stopwatch) {
            const target = State.owner(stopwatch.monitor, outputs, focusedOutput);
            if (target && target !== stopwatch.monitor) setStopwatch(Object.assign({}, stopwatch, { monitor: target }));
        }
        syncRecording();
        expose();
    }

    function syncRecording(): void {
        const row = recorder?.activity;
        if (!row) return;
        const key = State.identity(row);
        const monitor = State.owner(key === root.storage.recordingKey ? root.storage.recordingMonitor : row.monitor,
            outputs, focusedOutput);
        if (monitor) root.storage.recordingMonitor = monitor;
        if (key !== root.storage.recordingKey) {
            root.storage.recordingKey = key;
            root.storage.recordingMonitor = monitor;
            root.storage.recordingStartBoot = -1;
            root.storage.recordingEndBoot = -1;
        }
        if (State.terminal.includes(row.status) && root.storage.recordingEndBoot < 0)
            root.storage.recordingEndBoot = readBootTime();
        if (recorderTicking || row.startedBootMs >= 0) {
            if (bootMs < 0 || root.storage.recordingStartBoot < 0) {
                const now = readBootTime();
                if (now >= 0 && row.startedAt > 0) {
                    const age = Date.now() - row.startedAt;
                    if (age >= 0 && age <= now) root.storage.recordingStartBoot = now - age;
                }
            }
        }
    }

    onOutputsChanged: Qt.callLater(syncOutputs)
    Component.onCompleted: Qt.callLater(restore)
    onRecorderChanged: Qt.callLater(syncRecording)
    property Connections recordingConnection: Connections {
        target: root.recorder
        function onActivityChanged(): void { root.syncRecording(); }
    }

    property Timer publisher: Timer {
        id: publishTimer
        interval: 100
        onTriggered: root.expose()
    }

    property Timer scheduler: Timer {
        interval: root.focus?.status === "paused" && !root.stopwatchTicking
            && !root.recording && !root.publishedTasks.length ? 60000 : 1000
        repeat: true
        running: !!root.focus || root.stopwatchTicking || root.recorderTicking || root.publishedTasks.length > 0
        onTriggered: {
            const now = root.readBootTime();
            if (now >= 0 && root.focus) {
                const row = State.focusCommand(root.focus, "tick", now);
                if (State.terminal.includes(row.status) && row.expiresAt <= now) root.setFocus(null);
                else if (row !== root.focus) root.setFocus(row);
            }
            if (root.publishedTasks.length) {
                const before = root.registry.rows;
                root.registry = State.sweep(root.registry, now);
                if (before.length !== root.registry.rows.length
                        || before.some((row, index) => row !== root.registry.rows[index])) {
                    root.storage.externalJson = JSON.stringify(root.registry);
                    root.expose();
                }
            }
        }
    }
}
