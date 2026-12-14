pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower
import QtQuick

Scope {
    id: root

    property alias dashboardTab: retained.dashboardTab
    property alias showTray: retained.showTray
    property alias showConnectivity: retained.showConnectivity
    property alias showBattery: retained.showBattery
    property alias showClockSeconds: retained.showClockSeconds
    property alias showMediaPreview: retained.showMediaPreview
    property alias volumeOsd: retained.volumeOsd
    property alias brightnessOsd: retained.brightnessOsd
    property alias microphoneOsd: retained.microphoneOsd
    readonly property alias dndRuntime: retainedDnd

    // Preferences and worker objects belong to the current QML engine.
    PersistentProperties {
        id: retained
        reloadableId: "riceShellPresentation"
        property string dashboardTab: "Home"
        property bool showTray: true
        property bool showConnectivity: true
        property bool showBattery: true
        property bool showClockSeconds: false
        property bool showMediaPreview: true
        property bool volumeOsd: true
        property bool brightnessOsd: true
        property bool microphoneOsd: true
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
    property int verifiedPowerProfile: -1
    property bool profileProbeQueued: false
    property bool profileRetryUsed: false
    readonly property bool adaptivePresentationEnabled: preferences?.adaptivePresentation === true
    readonly property bool powerProfileKnown: verifiedPowerProfile === PowerProfile.PowerSaver
        || verifiedPowerProfile === PowerProfile.Balanced || verifiedPowerProfile === PowerProfile.Performance
    readonly property bool powerSourceKnown: UPower.displayDevice?.ready === true
        && UPower.displayDevice?.isPresent === true
    readonly property bool efficiencyPresentation: shouldUseEfficiency(adaptivePresentationEnabled,
        verifiedPowerProfile, powerSourceKnown, UPower.onBattery)
    readonly property string adaptivePresentationStatus: {
        if (!adaptivePresentationEnabled) return qsTr("Off — full quality.");
        if (!powerProfileKnown) return qsTr("Full quality — power profile unavailable.");
        if (efficiencyPresentation) return verifiedPowerProfile === PowerProfile.PowerSaver
            ? qsTr("Efficiency presentation active — Power Saver.")
            : qsTr("Efficiency presentation active — Balanced on battery.");
        if (verifiedPowerProfile === PowerProfile.Performance) return qsTr("Full quality — Performance profile.");
        if (!powerSourceKnown) return qsTr("Full quality — power source unavailable.");
        return UPower.onBattery ? qsTr("Full quality — battery state unavailable.")
            : qsTr("Full quality — plugged in on Balanced.");
    }
    readonly property bool liveActivities: preferences?.values?.liveActivities ?? true
    readonly property bool showFocusActivity: preferences?.values?.showFocusActivity ?? true
    readonly property bool showExternalActivities: preferences?.values?.showExternalActivities ?? true

    property bool focusRunning: false
    readonly property bool autoDndWhileFullscreen: preferences?.values?.autoDndWhileFullscreen === true
    property int focusedFullscreenMode: 0
    property bool fullscreenProbeReady: false
    property bool fullscreenProbeQueued: false
    readonly property bool automaticDndReady: !autoDndWhileFullscreen || !Hyprland.requestSocketPath || fullscreenProbeReady
    readonly property int automaticDndReasons:
        (preferences?.values?.autoDndWhileFocusing === true && focusRunning ? 1 : 0)
        | (autoDndWhileFullscreen && (focusedFullscreenMode === 2 || focusedFullscreenMode === 3) ? 2 : 0)

    // Hyprland.activeToplevel is seeded by events, so it can miss the active client on startup.
    function refreshFullscreen(): void {
        if (!autoDndWhileFullscreen || !Hyprland.requestSocketPath) return;
        if (fullscreenProbe.running) fullscreenProbeQueued = true;
        else fullscreenProbe.running = true;
    }

    onAutoDndWhileFullscreenChanged: {
        if (autoDndWhileFullscreen) refreshFullscreen();
        else {
            fullscreenProbeReady = false;
            focusedFullscreenMode = 0;
        }
    }
    Connections {
        target: Hyprland
        enabled: root.autoDndWhileFullscreen
        function onRawEvent(event): void {
            if (["activewindowv2", "fullscreen", "focusedmon", "configreloaded"].includes(event.name))
                root.refreshFullscreen();
        }
    }

    Process {
        id: fullscreenProbe
        command: ["timeout", "1s", "hyprctl", "-j", "activewindow"]
        stdout: StdioCollector { id: fullscreenResponse }
        // A command that fails to start changes running without emitting exited.
        onRunningChanged: {
            if (!running && root.autoDndWhileFullscreen && !root.fullscreenProbeReady) {
                root.fullscreenProbeQueued = false;
                root.fullscreenProbeReady = true;
            }
        }
        onExited: code => {
            if (root.fullscreenProbeQueued) {
                root.fullscreenProbeQueued = false;
                root.refreshFullscreen();
            } else if (root.autoDndWhileFullscreen) {
                let mode = 0;
                if (code === 0) {
                    try {
                        const window = JSON.parse(fullscreenResponse.text);
                        if (window?.address && Number.isInteger(window.fullscreen)) mode = window.fullscreen;
                    } catch (error) {}
                }
                root.focusedFullscreenMode = mode;
                root.fullscreenProbeReady = true;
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
        verifiedPowerProfile = -1;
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
        verifiedPowerProfile = profile === PowerProfiles.profile ? profile : -1;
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
