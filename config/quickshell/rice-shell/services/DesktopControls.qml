pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import QtCore
import Quickshell
import Quickshell.Io
import "DesktopControlTiming.js" as Timing
import "ActivityState.js" as ActivityState
import "NotificationPolicy.js" as NotificationPolicy

QtObject {
    id: root

    // Bits: 1 = running Focus Timer, 2 = focused fullscreen window.
    // Own primitive state in this engine. Never bind the singleton to a
    // ShellRoot-owned QObject: that object is destroyed before the old engine.
    property bool dndEnabled: false
    property double dndUntil: 0
    property int activeDndReasons: 0
    property int dndOverrides: 0
    readonly property int automaticDnd: activeDndReasons & ~dndOverrides
    readonly property bool doNotDisturb: dndEnabled || automaticDnd !== 0
    readonly property string dndReason: describeDnd(false)
    readonly property string dndStatus: doNotDisturb ? describeDnd(true) : qsTr("Off")

    function describeDnd(withTime: bool): string {
        const reasons = [];
        if (dndEnabled) reasons.push(withTime && dndUntil
            ? qsTr("Manual until %1").arg(Qt.formatTime(new Date(dndDisplayUntil), "hh:mm")) : qsTr("Manual"));
        if (automaticDnd & 1) reasons.push(qsTr("Focus"));
        if (automaticDnd & 2) reasons.push(qsTr("Fullscreen"));
        return reasons.join(" · ");
    }

    function restoreDnd(manual: bool, until: double, reasons: int, overrides: int): void {
        dndEnabled = manual;
        dndUntil = until;
        activeDndReasons = reasons;
        dndOverrides = overrides;
        expireTimedDnd();
    }

    property double dndDisplayUntil: 0
    property FileView monotonicClock: FileView {
        path: "/proc/uptime"
        preload: false
        printErrors: false
        blockAllReads: true
    }

    function dndNow(): double {
        monotonicClock.reload();
        return ActivityState.bootTime(monotonicClock.text());
    }

    function setAutomaticDnd(reasons: int): void {
        activeDndReasons = reasons & 3;
        dndOverrides &= activeDndReasons;
    }

    function allowsNotification(critical: bool): bool {
        return !dndEnabled && (critical || !automaticDnd);
    }

    function setDndEnabled(enabled: bool): void {
        dndTimer.stop();
        dndUntil = 0;
        dndEnabled = enabled;
        if (!enabled) dndOverrides = activeDndReasons;
    }

    function enableTimedDnd(minutes: int): void {
        if (minutes < 1 || minutes > 240) return;
        const now = dndNow();
        if (now < 0) return;
        dndUntil = now + minutes * 60000;
        dndDisplayUntil = Date.now() + minutes * 60000;
        dndEnabled = true;
        dndTimer.interval = minutes * 60000;
        dndTimer.restart();
    }

    function expireTimedDnd(): void {
        if (!dndUntil) return;
        const now = dndNow();
        const remaining = now < 0 ? 0 : dndUntil - now;
        if (remaining <= 0) {
            dndTimer.stop();
            dndUntil = 0;
            dndEnabled = false;
        }
        else if (!dndTimer.running) {
            dndDisplayUntil = Date.now() + remaining;
            dndTimer.interval = Math.min(remaining, 240 * 60000);
            dndTimer.start();
        }
    }

    property Timer dndExpiry: Timer {
        id: dndTimer
        onTriggered: root.expireTimedDnd()
    }

    readonly property bool nightLightActive: nightLight.running
    readonly property bool timedAwake: Quickshell.env("RICE_TIMED_AWAKE") !== "0"
    readonly property bool caffeineActive: !!caffeineAttempt?.acquired && caffeineAttempt.running
    readonly property bool caffeineRequested: caffeineAttempt !== null
    readonly property int caffeineRemainingSeconds: caffeineActive
        ? Timing.awakeRemaining(caffeineDeadline, caffeineBootTime) : 0
    readonly property string caffeineBoot: caffeineBootIdentity.text().trim()
    property double caffeineDeadline: -1
    property string lastSummary: "No recent notifications"
    property string lastBody: ""
    property var notificationHistory: []
    property var notificationMutes: ({})
    property real brightnessLevel: 0.8
    property real confirmedBrightness: 0
    property bool brightnessAvailable: false
    property string brightnessError: ""
    property int pendingBrightnessPercent: -1
    property bool brightnessReadQueued: false
    property bool brightnessOsdPending: false
    signal errorOccurred(string message)
    signal brightnessRefreshed(real level, bool showOsd)
    signal notificationActionRequested(int notificationId, string actionId)
    signal notificationActivationRequested(int notificationId)
    signal notificationDismissRequested(int notificationId, int generation)
    signal notificationReplyEditorRequested(int notificationId, int generation)
    signal notificationReplyRequested(int notificationId, int generation, string text)
    signal notificationMuteRequested(string appKey, bool muted)
    readonly property bool brightnessPending: brightnessWriter.running
        || brightnessWriteTimer.running || pendingBrightnessPercent >= 0

    function recordNotification(notificationId: int, summary: string, body: string,
                                appName: string, appIcon: string, lastGeneration: bool, actions, desktopEntry,
                                generation, hasInlineReply): void {
        const existingIndex = notificationHistory.findIndex(entry => entry.id === notificationId);
        if (lastGeneration && existingIndex >= 0) {
            const history = notificationHistory.slice();
            history[existingIndex] = Object.assign({}, history[existingIndex], { generation,
                hasInlineReply: !!hasInlineReply, actions: Array.isArray(actions) ? actions : [] });
            notificationHistory = history;
            return;
        }

        var entry = {
            id: notificationId,
            summary: summary, body: body, appName: appName, appIcon: appIcon,
            desktopEntry: desktopEntry || "",
            appKey: NotificationPolicy.groupKey({ desktopEntry, appName }),
            generation: generation ?? 0,
            hasInlineReply: !!hasInlineReply,
            actions: Array.isArray(actions) ? actions : [],
            time: Qt.formatTime(new Date(), "hh:mm")
        };
        var history = notificationHistory.slice();
        if (existingIndex >= 0) history.splice(existingIndex, 1);
        history = [entry].concat(history);
        notificationHistory = history.slice(0, 50);
        for (const evicted of history.slice(50)) dismissEvictedNotification(evicted);
    }

    function restoreNotificationHistory(entries): void {
        const live = notificationHistory;
        notificationHistory = Array.isArray(entries) ? entries.slice(0, 50).map(entry => {
            const current = live.find(item => item.id === entry.id);
            return current ? Object.assign({}, entry, current, { time: entry.time })
                : Object.assign({}, entry, { generation: 0, actions: [] });
        }) : [];
    }

    function deactivateNotification(notificationId: int, generation: int): void {
        notificationHistory = notificationHistory.map(entry => entry.id === notificationId && entry.generation === generation
            ? Object.assign({}, entry, { actions: [] }) : entry);
    }

    function dismissEvictedNotification(entry): void {
        // History change handlers can synchronously replace an entry before dispatch.
        if (!notificationHistory.some(item => item.id === entry.id))
            notificationDismissRequested(entry.id, entry.generation ?? 0);
    }

    function dismissNotification(notificationId: int): void {
        const entries = notificationHistory.filter(entry => entry.id === notificationId);
        if (entries.length) dismissNotifications(entries);
        else notificationDismissRequested(notificationId, 0);
    }

    function dismissNotifications(entries): void {
        for (const entry of entries) {
            const current = notificationHistory.find(item => item.id === entry.id);
            if (!current || current.generation !== entry.generation) continue;
            notificationDismissRequested(entry.id, entry.generation ?? 0);
            notificationHistory = notificationHistory.filter(item =>
                item.id !== entry.id || item.generation !== entry.generation);
        }
    }

    function clearNotificationHistory(): void {
        dismissNotifications(notificationHistory.slice());
    }

    function requestNotificationAction(notificationId: int, actionId: string): void {
        notificationActionRequested(notificationId, actionId);
    }

    function refreshBrightness(showOsd: bool): void {
        if (showOsd) brightnessOsdPending = true;
        if (brightnessReader.running || brightnessWriter.running
                || brightnessWriteTimer.running || pendingBrightnessPercent >= 0) {
            brightnessReadQueued = true;
            return;
        }
        brightnessReader.running = true;
    }

    function setBrightness(level: real): void {
        if (!isFinite(level) || isNaN(level)) {
            refreshBrightness(false);
            return;
        }
        var value = Math.max(0.05, Math.min(1, level));
        brightnessLevel = value;
        pendingBrightnessPercent = Math.round(value * 100);
        brightnessReadQueued = true;
        if (!brightnessWriter.running) brightnessWriteTimer.restart();
    }

    function flushBrightness(): void {
        if (brightnessWriter.running || pendingBrightnessPercent < 0) return;
        var percent = pendingBrightnessPercent;
        pendingBrightnessPercent = -1;
        brightnessWriter.command = ["brightnessctl", "set", percent + "%"];
        brightnessWriter.running = true;
    }

    property Timer brightnessWriteTimer: Timer {
        interval: 70
        repeat: false
        onTriggered: root.flushBrightness()
    }

    property Process brightnessWriter: Process {
        onExited: (code) => {
            if (code !== 0) {
                root.pendingBrightnessPercent = -1;
                root.brightnessOsdPending = false;
                root.brightnessAvailable = false;
                root.brightnessError = "Brightness control unavailable";
                root.errorOccurred("Failed to set brightness");
                root.brightnessReader.running = true;
            }
        }
        onRunningChanged: {
            if (running) return;
            if (root.pendingBrightnessPercent >= 0) root.brightnessWriteTimer.restart();
            else if (root.brightnessReadQueued) {
                root.brightnessReadQueued = false;
                root.refreshBrightness(false);
            }
        }
    }

    property Process brightnessReader: Process {
        command: ["brightnessctl", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                var match = text.match(/(?:^|,)(\d+(?:\.\d+)?)%/);
                if (!match) {
                    root.brightnessAvailable = false;
                    root.brightnessError = "No backlight available";
                    root.brightnessOsdPending = false;
                    return;
                }
                if (root.brightnessReadQueued) return;
                var value = Math.max(0, Math.min(1, Number(match[1]) / 100));
                root.brightnessAvailable = true;
                root.brightnessError = "";
                root.confirmedBrightness = value;
                root.brightnessLevel = value;
                root.brightnessRefreshed(value, root.brightnessOsdPending);
                root.brightnessOsdPending = false;
            }
        }
        onExited: (code) => {
            if (code !== 0) {
                root.brightnessAvailable = false;
                root.brightnessError = "Brightness control unavailable";
                root.brightnessOsdPending = false;
            }
        }
        onRunningChanged: {
            if (!running && root.brightnessReadQueued) {
                root.brightnessReadQueued = false;
                root.refreshBrightness(false);
            }
        }
    }

    readonly property int nightLightKelvin: nightSettings.kelvin
    readonly property bool nightScheduleEnabled: nightSettings.scheduled
    readonly property string nightStartText: Timing.formatTime(nightSettings.start)
    readonly property string nightEndText: Timing.formatTime(nightSettings.end)
    property bool manualNightLight: false
    property bool scheduledNightLight: false
    property double nightOverrideUntil: 0
    property int nightOverrideOffset: 0
    readonly property bool nightLightRequested: nightScheduleEnabled && nightOverrideUntil === 0
        ? scheduledNightLight : manualNightLight
    property string nightLightError: ""
    property bool stoppingNightLight: false
    property string caffeineError: ""
    property Process caffeineAttempt: null
    property double caffeineBootTime: -1
    property int caffeineMinutes: 0

    property FileView caffeineBootIdentity: FileView {
        path: "/proc/sys/kernel/random/boot_id"
        blockAllReads: true
        printErrors: false
    }

    property Timer caffeineReadyTimeout: Timer {
        interval: 2000
        onTriggered: root.failCaffeine(qsTr("Awake could not acquire the inhibitor."))
    }

    property Timer caffeineTick: Timer {
        interval: 1000
        running: root.caffeineRequested && root.caffeineDeadline > 0
        repeat: true
        onTriggered: {
            root.caffeineBootTime = root.dndNow();
            if (root.caffeineBootTime < 0) root.failCaffeine(qsTr("Awake clock unavailable."));
            else if (root.caffeineBootTime >= root.caffeineDeadline) root.cancelCaffeine();
        }
    }

    property Settings nightLightSettings: Settings {
        id: nightSettings
        location: "file://" + Quickshell.stateDir + "/desktop-controls.ini"
        category: "NightLight"
        property int kelvin: 4000
        property bool scheduled: false
        property int start: 1320
        property int end: 420
    }

    property SystemClock controlsClock: SystemClock {
        precision: SystemClock.Minutes
        onDateChanged: {
            root.refreshNightSchedule(date);
            root.expireTimedDnd();
        }
    }

    Component.onCompleted: refreshNightSchedule(new Date())

    function refreshNightSchedule(now: date): void {
        const next = Timing.scheduled(now, nightSettings.start, nightSettings.end);
        const expired = nightOverrideUntil > 0 && (now.getTime() >= nightOverrideUntil || next !== scheduledNightLight);
        if (next !== scheduledNightLight || expired) nightLightError = "";
        scheduledNightLight = next;
        if (expired) nightOverrideUntil = 0;
        else if (nightOverrideUntil > 0 && nightOverrideOffset !== now.getTimezoneOffset()) {
            nightOverrideOffset = now.getTimezoneOffset();
            nightOverrideUntil = Timing.nextBoundary(now, nightSettings.start, nightSettings.end);
        }
        syncNightLight();
    }

    function setNightLight(enabled: bool): void {
        nightLightError = "";
        manualNightLight = enabled;
        if (nightScheduleEnabled) {
            const now = new Date();
            nightOverrideOffset = now.getTimezoneOffset();
            nightOverrideUntil = Timing.nextBoundary(now, nightSettings.start, nightSettings.end);
        }
        syncNightLight();
    }

    function toggleNightLight(): void { setNightLight(!nightLightRequested || nightLightError !== ""); }

    function setNightLightKelvin(kelvin: int): void {
        if (kelvin < 3000 || kelvin > 6500 || kelvin === nightSettings.kelvin) return;
        nightSettings.kelvin = kelvin;
        nightLightError = "";
        if (nightLight.running) {
            stoppingNightLight = true;
            nightLight.running = false;
        } else syncNightLight();
    }

    function setNightSchedule(enabled: bool, startText: string, endText: string): bool {
        const start = Timing.parseTime(startText);
        const end = Timing.parseTime(endText);
        if (start < 0 || end < 0 || start === end) return false;
        if (!enabled) manualNightLight = nightLightRequested;
        nightSettings.start = start;
        nightSettings.end = end;
        nightSettings.scheduled = enabled;
        nightOverrideUntil = 0;
        nightLightError = "";
        refreshNightSchedule(new Date());
        return true;
    }

    function syncNightLight(): void {
        if (stoppingNightLight) return;
        if (!nightLightRequested && nightLight.running) {
            stoppingNightLight = true;
            nightLight.running = false;
        } else if (nightLightRequested && !nightLight.running && !nightLightError) {
            nightLight.command = ["gammastep", "-m", "wayland", "-l", "0:0", "-t",
                nightLightKelvin + ":" + nightLightKelvin, "-r"];
            nightLight.running = true;
        }
    }

    function toggleCaffeine(): void {
        if (caffeineRequested) cancelCaffeine();
        else enableCaffeine();
    }

    function enableCaffeine(): void {
        if (!caffeineRequested) setCaffeineFor(0);
    }

    function setCaffeineFor(minutes: int): void {
        if (![0, 15, 30, 60].includes(minutes) || (minutes > 0 && !timedAwake)) return;
        if (caffeineActive) {
            caffeineBootTime = dndNow();
            if (caffeineBootTime < 0) {
                failCaffeine(qsTr("Awake clock unavailable."));
                return;
            }
            caffeineDeadline = Timing.awakeDeadline(caffeineBootTime, minutes);
        } else {
            caffeineMinutes = minutes;
            caffeineDeadline = -1;
            if (!caffeineRequested) startCaffeine();
        }
    }

    function restoreCaffeine(boot: string, deadline: double): void {
        if (caffeineRequested || (deadline > 0 && !timedAwake)) return;
        caffeineBootTime = dndNow();
        caffeineDeadline = Timing.restoreAwakeDeadline(caffeineBoot, boot, deadline, caffeineBootTime);
        if (caffeineDeadline >= 0) startCaffeine();
    }

    function startCaffeine(): void {
        caffeineError = "";
        caffeineAttempt = caffeineProcess.createObject(root);
        caffeineReadyTimeout.restart();
        caffeineAttempt.running = true;
    }

    function confirmCaffeine(attempt, line: string): void {
        if (attempt !== caffeineAttempt || !attempt.running || attempt.acquired || line !== "RICE_AWAKE_READY") return;
        caffeineBootTime = dndNow();
        if (caffeineBootTime < 0) {
            failCaffeine(qsTr("Awake clock unavailable."));
            return;
        }
        if (caffeineDeadline > 0 && caffeineBootTime >= caffeineDeadline) {
            cancelCaffeine();
            return;
        }
        if (caffeineDeadline < 0) caffeineDeadline = Timing.awakeDeadline(caffeineBootTime, caffeineMinutes);
        caffeineReadyTimeout.stop();
        attempt.acquired = true;
    }

    function cancelCaffeine(): void {
        caffeineReadyTimeout.stop();
        const attempt = caffeineAttempt;
        caffeineAttempt = null;
        caffeineDeadline = -1;
        if (attempt) {
            attempt.running = false;
            attempt.destroy();
        }
    }

    function failCaffeine(message: string): void {
        cancelCaffeine();
        caffeineError = message;
        errorOccurred(message);
    }

    property Process nightLight: Process {
        onExited: {
            if (root.stoppingNightLight) {
                root.stoppingNightLight = false;
                root.syncNightLight();
            } else if (root.nightLightRequested) {
                root.nightLightError = qsTr("Night Light stopped or could not start.");
                root.errorOccurred(root.nightLightError);
            }
        }
    }

    property Component caffeineProcess: Component {
        Process {
            id: attempt
            property bool acquired: false
            command: ["systemd-inhibit", "--what=idle", "--mode=block",
                "--who=Rice Awake", "--why=Awake enabled in Control Center",
                "sh", "-c", "printf 'RICE_AWAKE_READY\\n'; exec sleep infinity"]
            stdout: SplitParser { onRead: line => root.confirmCaffeine(attempt, line) }
            onExited: if (root.caffeineAttempt === attempt)
                root.failCaffeine(acquired ? qsTr("Awake stopped.") : qsTr("Awake could not acquire the inhibitor."))
        }
    }
}
