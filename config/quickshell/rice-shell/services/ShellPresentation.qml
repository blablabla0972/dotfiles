pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower
import QtQuick

Scope {
    id: root

    readonly property bool allowHomeLayout: Quickshell.env("RICE_EDIT_HOME") !== "0"
    readonly property bool showDock: preferences?.values?.showDock === true
    readonly property bool showDesktopWidgets: preferences?.values?.showDesktopWidgets === true
    property bool settingsPickerOpen: false
    signal editDesktopWidgets(var targetScreen)
    signal editHome(var targetScreen)
    readonly property string dashboardTab: preferences?.values?.dashboardTab ?? "Home"
    readonly property bool showTray: preferences?.values?.showTray ?? true
    readonly property bool showConnectivity: preferences?.values?.showConnectivity ?? true
    readonly property bool showBattery: preferences?.values?.showBattery ?? true
    readonly property bool showClockSeconds: preferences?.values?.showClockSeconds ?? false
    readonly property bool showMediaPreview: preferences?.values?.showMediaPreview ?? true
    readonly property bool volumeOsd: preferences?.values?.volumeOsd ?? true
    readonly property bool brightnessOsd: preferences?.values?.brightnessOsd ?? true
    readonly property bool microphoneOsd: preferences?.values?.microphoneOsd ?? true
    readonly property alias dndRuntime: retainedDnd

    readonly property var holds: holdState.entries

    QtObject {
        id: holdState
        property var entries: []
    }

    function acquireHold(ownerId: string, reason: string): void {
        if (!ownerId || !["fileDrag", "trayEdit", "replyEdit"].includes(reason)
                || holds.some(hold => hold.ownerId === ownerId && hold.reason === reason)) return;
        holdState.entries = holds.concat([{ownerId, reason}]);
    }

    function releaseHold(ownerId: string, reason: string): void {
        holdState.entries = holds.filter(hold => hold.ownerId !== ownerId || hold.reason !== reason);
    }

    function releaseOwner(ownerId: string): void {
        holdState.entries = holds.filter(hold => hold.ownerId !== ownerId);
    }

    function hasHold(reason: string): bool {
        return holds.some(hold => hold.reason === reason);
    }

    PersistentProperties {
        id: retainedDnd
        reloadableId: "riceDndState"
        property bool manual: false
        property double until: 0
        property int activeReasons: 0
        property int overrides: 0
    }

    property var preferences: null
    property var powerMonitor: null
    property var riceProfiles: null
    property int probedPowerProfile: -1
    readonly property int verifiedPowerProfile: powerMonitor?.profileMonitored
        ? powerMonitor.profile : probedPowerProfile
    readonly property bool usingBattery: powerMonitor?.usingBattery ?? UPower.onBattery
    property bool profileProbeQueued: false
    property bool profileRetryUsed: false
    readonly property bool adaptivePresentationEnabled: preferences?.adaptivePresentation === true
    readonly property bool powerProfileKnown: verifiedPowerProfile === PowerProfile.PowerSaver
        || verifiedPowerProfile === PowerProfile.Balanced || verifiedPowerProfile === PowerProfile.Performance
    readonly property bool powerSourceKnown: powerMonitor?.hasBattery
        ?? (UPower.displayDevice?.ready === true && UPower.displayDevice?.isPresent === true)
    readonly property bool efficiencyPresentation: shouldUseEfficiency(adaptivePresentationEnabled,
        verifiedPowerProfile, powerSourceKnown, usingBattery) || riceProfiles?.efficiencyPresentation === true
    readonly property string adaptivePresentationStatus: {
        if (!adaptivePresentationEnabled) return qsTr("Off — full quality.");
        if (!powerProfileKnown) return qsTr("Full quality — power profile unavailable.");
        if (efficiencyPresentation) return verifiedPowerProfile === PowerProfile.PowerSaver
            ? qsTr("Efficiency presentation active — Power Saver.")
            : qsTr("Efficiency presentation active — Balanced on battery.");
        if (verifiedPowerProfile === PowerProfile.Performance) return qsTr("Full quality — Performance profile.");
        if (!powerSourceKnown) return qsTr("Full quality — power source unavailable.");
        return usingBattery ? qsTr("Full quality — battery state unavailable.")
            : qsTr("Full quality — plugged in on Balanced.");
    }
    readonly property bool liveActivities: preferences?.values?.liveActivities ?? true
    readonly property bool showFocusActivity: preferences?.values?.showFocusActivity ?? true
    readonly property bool showExternalActivities: preferences?.values?.showExternalActivities ?? true

    property bool focusRunning: false
    readonly property bool autoDndWhileFullscreen: preferences?.values?.autoDndWhileFullscreen === true
    readonly property bool fullscreenAvailable: autoDndWhileFullscreen && !!Hyprland.requestSocketPath
    property int focusedFullscreenMode: 0
    property bool fullscreenProbeReady: false
    property bool fullscreenProbeQueued: false
    property int fullscreenRetryCount: 0
    readonly property bool automaticDndReady: !fullscreenAvailable || fullscreenProbeReady
    readonly property int automaticDndReasons:
        (preferences?.values?.autoDndWhileFocusing === true && focusRunning ? 1 : 0)
        | (autoDndWhileFullscreen && (focusedFullscreenMode === 2 || focusedFullscreenMode === 3) ? 2 : 0)

    // Hyprland.activeToplevel is seeded by events, so it can miss the active client on startup.
    function refreshFullscreen(): void {
        if (!fullscreenAvailable) return;
        if (fullscreenProbe.running) fullscreenProbeQueued = true;
        else {
            fullscreenProbe.didStart = false;
            fullscreenProbe.running = true;
        }
    }

    function retryFullscreen(): void {
        if (fullscreenAvailable && fullscreenRetryCount < 2) {
            ++fullscreenRetryCount;
            fullscreenRetry.restart();
        }
    }

    onFullscreenAvailableChanged: {
        if (fullscreenAvailable) refreshFullscreen();
        else {
            fullscreenProbeReady = false;
            focusedFullscreenMode = 0;
            fullscreenProbeQueued = false;
            fullscreenRetry.stop();
            fullscreenRetryCount = 0;
        }
    }
    Connections {
        target: Hyprland
        enabled: root.fullscreenAvailable
        function onRawEvent(event): void {
            if (event.name === "activewindowv2" && event.data === "") {
                root.focusedFullscreenMode = 0;
                root.fullscreenProbeReady = true;
            }
            if (["activewindowv2", "fullscreen", "focusedmon", "configreloaded"].includes(event.name)) {
                fullscreenRetry.stop();
                root.fullscreenRetryCount = 0;
                root.refreshFullscreen();
            }
        }
    }

    Timer {
        id: fullscreenRetry
        interval: 350
        onTriggered: root.refreshFullscreen()
    }

    Process {
        id: fullscreenProbe
        property bool didStart: false
        command: ["timeout", "1s", "hyprctl", "-j", "activewindow"]
        stdout: StdioCollector { id: fullscreenResponse }
        onStarted: didStart = true
        // A command that fails to start changes running without emitting exited.
        onRunningChanged: if (!running && !didStart) root.retryFullscreen()
        onExited: code => {
            if (root.fullscreenProbeQueued) {
                root.fullscreenProbeQueued = false;
                Qt.callLater(root.refreshFullscreen);
            } else if (root.fullscreenAvailable) {
                let valid = false;
                if (code === 0) {
                    try {
                        const window = JSON.parse(fullscreenResponse.text);
                        if (window && typeof window === "object" && !Array.isArray(window)
                            && (!window.address || Number.isInteger(window.fullscreen))) {
                            root.focusedFullscreenMode = window.address ? window.fullscreen : 0;
                            valid = true;
                        }
                    } catch (error) {}
                }
                if (valid) {
                    root.fullscreenProbeReady = true;
                    root.fullscreenRetryCount = 0;
                } else root.retryFullscreen();
            }
        }
    }

    Component.onCompleted: refreshPowerProfile()
    onAdaptivePresentationEnabledChanged: if (adaptivePresentationEnabled && !powerProfileKnown) refreshPowerProfile()

    function shouldUseEfficiency(adaptiveEnabled: bool, profile: int, sourceKnown: bool, onBattery: bool): bool {
        return adaptiveEnabled && (profile === PowerProfile.PowerSaver
            || (profile === PowerProfile.Balanced && sourceKnown && onBattery));
    }

    function refreshPowerProfile(): void {
        if (powerMonitor?.profileMonitored) return;
        probedPowerProfile = -1;
        if (profileProbe.running) {
            profileProbeQueued = true;
            return;
        }
        profileRetry.stop();
        profileRetryUsed = false;
        profileProbe.running = true;
    }

    function acceptPowerProfile(code: int, output: string): void {
        const profiles = { "power-saver": PowerProfile.PowerSaver,
            "balanced": PowerProfile.Balanced, "performance": PowerProfile.Performance };
        const profile = code === 0 ? profiles[output.trim()] : undefined;
        probedPowerProfile = profile === PowerProfiles.profile ? profile : -1;
    }

    property Connections profileEvents: Connections {
        target: PowerProfiles
        function onProfileChanged(): void { root.refreshPowerProfile(); }
        function onHasPerformanceProfileChanged(): void { root.refreshPowerProfile(); }
    }

    Connections {
        target: UPower
        function onOnBatteryChanged(): void {
            if (root.adaptivePresentationEnabled && !root.powerProfileKnown) root.refreshPowerProfile();
        }
    }

    Timer {
        id: profileRetry
        interval: 1000
        onTriggered: {
            if (!root.adaptivePresentationEnabled || profileProbe.running) return;
            root.profileRetryUsed = true;
            profileProbe.running = true;
        }
    }

    property Process profileProbe: Process {
        id: profileProbe
        command: ["/usr/bin/timeout", "--signal=KILL", "3s", "powerprofilesctl", "get"]
        stdout: StdioCollector { id: profileProbeOutput }
        onExited: code => {
            if (root.profileProbeQueued) {
                root.profileProbeQueued = false;
                root.refreshPowerProfile();
            } else {
                root.acceptPowerProfile(code, profileProbeOutput.text);
                if (!root.powerProfileKnown && root.adaptivePresentationEnabled && !root.profileRetryUsed)
                    profileRetry.restart();
            }
        }
    }

    function allowsOsd(kind: string): bool {
        if (kind === "microphone") return microphoneOsd;
        if (kind === "brightness") return brightnessOsd;
        return volumeOsd;
    }
}
