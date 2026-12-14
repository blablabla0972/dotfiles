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
        return Object.assign({}, focus, { title: qsTr("Focus timer"), subtitle: "", remainingMs: left,
            progress: 1 - left / focus.duration, time: State.formatDuration(left, false),
            capabilities: focus.status === "running" ? ["pause", "end"]
                : focus.status === "paused" ? ["resume", "end"] : [] });
    }
    readonly property var stopwatchActivity: {
        if (!stopwatch) return null;
        const elapsedMs = State.stopwatchElapsed(stopwatch, stopwatchTicking ? bootMs : stopwatch.updatedAt);
        return Object.assign({}, stopwatch, { title: qsTr("Stopwatch"), elapsedMs,
            time: State.formatDuration(Math.floor(elapsedMs / 1000) * 1000, true),
            capabilities: [stopwatchTicking ? "pause" : "resume", "end"] });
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
        const savedStopwatch = "stopwatchJson" in root.storage ? root.storage.stopwatchJson : "";
        if (root.storage.focusJson || savedStopwatch) {
            const now = readBootTime();
            if (now >= 0 && root.storage.focusJson) setFocus(State.restoreFocus(root.storage.focusJson, now));
            if (now >= 0 && savedStopwatch) setStopwatch(State.restoreStopwatch(savedStopwatch, now));
        }
        if (root.storage.externalJson) registry = State.sweep(JSON.parse(root.storage.externalJson), Date.now());
        syncOutputs();
        restored = true;
    }

    function setFocus(row): void {
        focus = row;
        root.storage.focusJson = row ? JSON.stringify(row) : "";
    }

    function startFocus(minutes: real, monitor: string): string {
        if (!State.focusDuration(minutes)) return qsTr("Enter a duration from 1 to 180 minutes.");
        const now = readBootTime();
        if (now < 0) return qsTr("Timer clock is unavailable.");
        const current = State.focusCommand(focus, "tick", now);
        if (current !== focus) setFocus(current);
        if (focus && State.live.includes(focus.status)) return qsTr("A focus timer is already active.");
        setFocus(State.focusStart(minutes, now, State.owner(monitor, outputs, focusedOutput)));
        return "";
    }

    function setStopwatch(row): void {
        stopwatch = row;
        if (row) stopwatchGeneration = row.generation;
        if ("stopwatchJson" in root.storage) root.storage.stopwatchJson = row ? JSON.stringify(row) : "";
    }

    function startStopwatch(monitor: string): string {
        if (stopwatch) return qsTr("A stopwatch is already active.");
        const now = readBootTime();
        const row = State.stopwatchStart(now, State.owner(monitor, outputs, focusedOutput), stopwatchGeneration);
        if (!row) return qsTr("Cannot start the stopwatch.");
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
            const next = State.focusCommand(focus, action, now);
            if (next !== focus) setFocus(next);
        } else if (key === State.identity(stopwatch) && stopwatchActivity?.capabilities.includes(action)) {
            const next = State.stopwatchCommand(stopwatch, action, action === "end" ? bootMs : readBootTime());
            if (next !== stopwatch) setStopwatch(next);
        }
    }

    function expose(): void { publishedTasks = registry.rows; }

    function external(action: string, payload: string): string {
        const previousRows = registry.rows;
        const next = State.request(registry, action, payload, Date.now(), outputs, focusedOutput);
        registry = next.registry;
        if (registry.rows !== previousRows) {
            root.storage.externalJson = JSON.stringify(registry);
            if (!publishTimer.running) publishTimer.start();
        }
        return JSON.stringify(next.response);
    }

    function list(): string {
        const tasks = State.sweep(registry, Date.now()).rows;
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
            if (root.focus || root.stopwatchTicking || root.recorderTicking) {
                const now = root.readBootTime();
                if (now >= 0 && root.focus) {
                    const row = State.focusCommand(root.focus, "tick", now);
                    if (State.terminal.includes(row.status) && row.expiresAt <= now) root.setFocus(null);
                    else if (row !== root.focus) root.setFocus(row);
                }
            }
            if (root.publishedTasks.length) {
                const before = root.registry.rows;
                root.registry = State.sweep(root.registry, Date.now());
                if (before.length !== root.registry.rows.length
                        || before.some((row, index) => row !== root.registry.rows[index])) {
                    root.storage.externalJson = JSON.stringify(root.registry);
                    root.expose();
                }
            }
        }
    }
}
