"""Actual Dashboard motion/timers under native Qt, without desktop or hardware IPC."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from test_qml_input import environment
from qml_fixture import offline_material, copy_component

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / 'config/quickshell/rice-shell'


@unittest.skipUnless(shutil.which('c++') and shutil.which('pkg-config'),
                     'Qt development tools required')
class DashboardMotionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        flags = subprocess.run(['pkg-config', '--cflags', '--libs', 'Qt6Quick',
                                'Qt6Qml', 'Qt6Test'], capture_output=True, text=True)
        if flags.returncode:
            raise unittest.SkipTest('Qt6 Quick/Qml/Test development packages unavailable')
        cls.temp = tempfile.TemporaryDirectory(prefix='dashboard-motion-')
        cls.addClassCleanup(cls.temp.cleanup)
        base = Path(cls.temp.name)
        for name in ('dashboard', 'island', 'theme', 'services'):
            (base / name).mkdir()
        for name in ('IslandShape.qml', 'IslandState.js', 'IslandContentMotion.qml', 'IslandSpring.qml', 'IslandSatellite.qml', 'ActivityContent.qml',
                     'FocusMenu.qml', 'IslandArtworkTint.qml', 'IslandButton.qml'):
            shutil.copy2(SHELL / 'island' / name, base / 'island' / name)
        (base / "island/cover.ppm").write_bytes(b"P6\n8 8\n255\n" + bytes([228, 63, 20]) * 64)
        copy_component(base, "services/ActivityState.js")
        offline_material(base)
        # Keep real shape, spring, material and banner animations. Adapt only the
        # Wayland, filesystem and Quickshell timer boundaries for offline Qt.
        # The native Island tests also exercise the real Quickshell ElapsedTimer.
        shape_path = base / 'island/IslandShape.qml'
        shape_path.write_text(shape_path.read_text().replace('import Quickshell\n', '')
                              .replace('property ShellScreen wallpaperScreen', 'property var wallpaperScreen')
                              .replace('syncClock: ElapsedTimer {}', 'syncClock: QtObject { function elapsed() { return spring.driver.elapsedTime; } }'))
        glass_path = base / 'theme/GlassSurface.qml'
        copy_component(base, 'theme/GlassSurface.qml')
        for shader in ('glass-rim.vert.qsb', 'glass-rim.frag.qsb'):
            copy_component(base, 'theme/' + shader)
        glass_path.write_text(glass_path.read_text().replace('import Quickshell\n', '').replace('property ShellScreen wallpaperScreen', 'property var wallpaperScreen').replace('Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")', '""'))
        with (base / 'theme/qmldir').open('a') as stream:
            stream.write('GlassSurface 1.0 GlassSurface.qml\n')
        banners = (SHELL / 'island/NotificationBanners.qml').read_text()
        banners = banners.replace('import Quickshell\n', '').replace('import Quickshell.Wayland\n', '')
        banners = banners.replace('PanelWindow {', 'Item {', 1).replace('required property ShellScreen targetScreen', 'required property var targetScreen')
        banners = re.sub(r'^    (screen:|color:|anchors.top:|margins.top:|exclusionMode:|WlrLayershell\.).*\n', '', banners, flags=re.M)
        banners = re.sub(r'^    mask: Region \{.*?^    \}\n', '', banners, flags=re.M | re.S)
        banners = re.sub(r'^    component BannerRegion: Region \{.*?^    \}\n', '', banners, flags=re.M | re.S)
        banners = banners.replace('margins.top', '40').replace('Quickshell.iconPath(icon, true)', '""')
        banners = banners.replace('    id: stack', '''    id: stack
    width: implicitWidth
    height: implicitHeight
    // Position away from the simulated Island input surface.
    x: parent.width - width
    y: 40
    readonly property var probeCard: cards[0] ?? null
    readonly property int probeActiveCount: activeCards.length
    readonly property int probeCardCount: cards.length
''', 1)
        banners = banners.replace('            id: card', '            id: card\n            readonly property bool probeTimerRunning: expiry.running\n            readonly property int probeTimeout: expiry.interval', 1)
        (base / 'island/NotificationBanners.qml').write_text(banners)
        # Hardware-backed page bodies are isolated; the Dashboard still uses its
        # production layout, Loader, focus, drawer and motion implementations.
        for name in ('System', 'Config', 'NotificationCenter', 'AudioDrawer', 'WifiDrawer', 'BluetoothDrawer', 'HotspotDrawer', 'DesktopControlDrawer', 'Power'):
            body = ('import QtQuick\nItem { property string currentPage: ""; signal requestSideDrawer(string type); '
                    'signal closeRequested(); signal pageSelected(string page); signal requestSettings(string route); signal openRequested(int notificationId); property var notificationController: null; function handleEscape() { return false; } property bool compactMenu: false; property bool nightLight: false; '
                    'property bool wifiLoaded: currentPage === "wifi" || currentPage === ""; '
                    'property bool bluetoothLoaded: currentPage === "bluetooth"; property bool drawerOpen: false; '
                    + ('property bool vpnActive: false; TextInput { objectName: "wifiPassword"; text: "password" }'
                       if name == 'WifiDrawer' else '') + ' }\n')
            (base / f'dashboard/{name}.qml').write_text(body)
        connectivity = (SHELL / 'dashboard/ConnectivityCenter.qml').read_text()
        connectivity = connectivity.replace('import Quickshell.Io\n', '')
        connectivity = re.sub(r'^    Process \{.*?^    \}\n',
                              '    QtObject { id: vpnReader; property bool running: false }\n',
                              connectivity, flags=re.M | re.S)
        for relative in ('dashboard/DrawerHeader.qml', 'dashboard/RoundedButton.qml'):
            copy_component(base, relative)
        header = base / 'dashboard/DrawerHeader.qml'
        header.write_text(header.read_text().replace('id: closeButton', 'id: closeButton\n        objectName: "connectivityClose"', 1))
        (base / 'dashboard/ConnectivityCenter.qml').write_text(connectivity)
        shutil.copy2(SHELL / 'dashboard/Home.qml', base / 'dashboard/Home.qml')
        for name in ("ControlRegistry.js", "WidgetRegistry.js"):
            copy_component(base, "dashboard/" + name)
        home = base / 'dashboard/Home.qml'
        home.write_text(home.read_text().replace('id: root', 'id: root\n    readonly property real probeContentHeight: homeViewport.contentHeight\n    readonly property bool probeInteractive: homeViewport.interactive', 1))
        for name in ('SystemSummary', 'PowerSummary'):
            (base / f'dashboard/{name}.qml').write_text('import QtQuick\nItem { implicitHeight: 142; signal detailsRequested() }\n')
        for name, width, height in (
                ('ProfileCard', 200, 95), ('CalendarCard', 200, 210),
                ('ClockCard', 280, 95), ('PlayerCard', 280, 220)):
            (base / f'dashboard/{name}.qml').write_text(
                f'import QtQuick\nRectangle {{ implicitWidth: {width}; implicitHeight: {height}; signal requestSideDrawer(string type) }}\n')
        (base / 'dashboard/QuickSettings.qml').write_text(
            'import QtQuick\nRectangle { property var layout: null; implicitWidth: 220; implicitHeight: 310; '
            'signal requestSideDrawer(string type); signal requestRecording() }\n')
        # Test the real shared Island geometry and Dashboard content in one Qt window.
        (base / 'services/qmldir').write_text(
            'singleton Media 1.0 Media.qml\nsingleton Audio 1.0 Audio.qml\nsingleton DesktopControls 1.0 DesktopControls.qml\n'
            'singleton CaptureResults 1.0 CaptureResults.qml\nsingleton FileTray 1.0 FileTray.qml\n')
        (base / 'services/FileTray.qml').write_text(
            'pragma Singleton\nimport QtQuick\nQtObject { readonly property bool trayEnabled: true; '
            'readonly property bool islandShortcut: true; readonly property var items: [] }\n')
        (base / 'services/CaptureResults.qml').write_text(
            'pragma Singleton\nimport QtQuick\nQtObject { readonly property var items: [] }\n')
        (base / 'services/DesktopControls.qml').write_text('pragma Singleton\nimport QtQuick\nQtObject { signal notificationActivationRequested(int notificationId); function requestNotificationAction(notificationId, actionId) {} }\n')
        (base / 'services/Media.qml').write_text('''pragma Singleton
import QtQuick
QtObject {
    property bool hasPlayer: false
    property bool isPlaying: false
    component Player: QtObject {
        property string identity: "Spotify"
        property string trackTitle: ""
        property string trackArtist: ""
        property string trackArtUrl: ""
        property bool canSeek: false
        property bool canGoPrevious: false
        property bool canGoNext: false
        property bool canControl: true
        property bool shuffleSupported: false
        property bool shuffle: false
        property bool loopSupported: false
        property int loopState: 0
        property bool positionSupported: true
        property real position: 0
        property real length: 0
        signal trackChanged()
        property int tickCount: 0
        onPositionChanged: tickCount += 1
    }
    property Player activePlayer: Player {}
    readonly property Player otherPlayer: Player { identity: "Browser"; canSeek: true }
    property string trackTitle: ""
    property string trackArtist: ""
    property string trackArtUrl: ""
    property string trackAlbum: ""
    property bool canToggle: false
    property bool canPrev: false
    property bool canNext: false
    property real position: 0
    property real length: 0
    readonly property real progress: length > 0 ? Math.max(0, Math.min(1, position / length)) : 0
    property int seekCalls: 0
    property int previousCalls: 0
    property int nextCalls: 0
    function formatTime(seconds) { return Math.floor(seconds / 60) + ":" + String(Math.floor(seconds % 60)).padStart(2, "0"); }
    function setPosition(seconds) {
        position = seconds;
        activePlayer.position = seconds;
        seekCalls += 1;
    }
    function togglePlaying() {}
    function previous() { previousCalls += 1; }
    function next() { nextCalls += 1; }
    readonly property int loopNone: 0
    readonly property int loopTrack: 1
    readonly property int loopPlaylist: 2
    function cycleLoop() {}
}
''')
        (base / 'services/Audio.qml').write_text('''pragma Singleton
import QtQuick
QtObject {
    property real volume: 0.5
    property bool available: true
    property bool muted: false
    signal osdRequested(string icon, real progress)
}
''')
        dashboard_source = (SHELL / 'dashboard/Dashboard.qml').read_text()
        dashboard_observations = '''
    property bool dashboardActiveFocus: dashboardWindow.activeFocus
    property int surfaceResizes: 0
    Connections {
        target: morphContainer
        function onWidthChanged(): void { dashboardWindow.surfaceResizes++; }
    }
    property real contentWidth: cardContent.width
    property real contentHeight: cardContent.height
    property real contentY: bodyTranslation.y
    property real contentOpacity: tabStage.opacity
    property real contentScale: cardContent.scale
    property real headerScale: header.scale * headerRow.scale
    property real pageScale: tabStage.scale
    property real pageHeight: tabStage.height
    property real revealedBottom: bodyBounds.y + bodyViewport.height
    property real tabStart: header.x
    property real tabEnd: header.x + header.width * header.scale
    property real tabsReveal: header.opacity
    property bool tabsEnabled: header.enabled
    property bool viewportClips: cardContent.parent.clip
    property real drawerWidth: sideDrawerContainer.width
    property real drawerOpacity: sideDrawerContainer.opacity
    property bool drawerVisible: sideDrawerContainer.visible
    property real drawerX: sideDrawerContainer.x
    property real morphX: morphContainer.x
    property bool homeLoaded: homeLoader.item !== null
    property real homeContentHeight: homeLoader.item ? homeLoader.item.implicitHeight : 0
    property int homeLayoutColumns: homeLoader.item ? homeLoader.item.layoutColumns : 0
    property real tabContentHeight: homeLoader.item ? homeLoader.item.probeContentHeight : tabScroll.contentHeight
    property real tabViewportHeight: tabScroll.height
    property real tabContentWidth: tabScroll.contentWidth
    property bool tabScrollInteractive: homeLoader.item ? homeLoader.item.probeInteractive : tabScroll.interactive
    property var probeTabProgressSamples: []
    onTabEntranceProgressChanged: probeTabProgressSamples = probeTabProgressSamples.concat([tabEntranceProgress])
    property real tabOpacity: tabStage.opacity
    property real tabOffset: bodyTranslation.y
    property bool tabInputEnabled: tabStage.enabled
    property bool drawerHitTest: dashboardWindow.containsDrawer(
        sideDrawerContainer.x + 5, sideDrawerContainer.y + 50)
'''
        dashboard_source = dashboard_source.replace('id: dashboardWindow',
            'id: dashboardWindow\n' + dashboard_observations, 1)
        dashboard_source = dashboard_source.replace('transform: Translate {\n                            y: -14', 'transform: Translate {\n                            id: bodyTranslation\n                            y: -14', 1)
        (base / 'dashboard/Dashboard.qml').write_text(dashboard_source)
        # Exercise the real session controls without probing or changing the host session.
        power = (SHELL / 'dashboard/PowerMenu.qml').read_text()
        power = re.sub(r'^import Quickshell(?:\.Io)?\n', '', power, flags=re.M)
        power = re.sub(r'Quickshell\.env\("[A-Z_]+"\)', '""', power)
        power = re.sub(r'^    Process \{\n        id: (\w+).*?^    \}\n',
                       r'    QtObject { id: \1; property bool running: false; property var command: []; function exec(args) { command = args; } }\n',
                       power, flags=re.M | re.S)
        (base / 'dashboard/PowerMenu.qml').write_text(power)
        source = (SHELL / 'island/Island.qml').read_text()
        source = source.replace('import Quickshell\n', 'import QtQuick.Window\n')
        source = source.replace('import Quickshell.Wayland\n', '')
        source = source.replace('import Quickshell.Hyprland\n', '')
        source = source.replace('import Quickshell.Services.Mpris\n', '')
        # Keep the Qt harness focused on the content window.
        source = re.sub(r'^    (?:PanelWindow|HyprlandFocusGrab) \{\n.*?^    \}\n', '', source, flags=re.M | re.S)
        source = source.replace('PanelWindow {', 'Window {', 1)
        source = source.replace('    implicitWidth:', '    readonly property int layerWidthBudget:', 1)
        source = re.sub(r'^    (?:required property ShellScreen targetScreen|'
                        r'screen: targetScreen|implicit(?:Width|Height):.*|anchors\.(?:top|left):.*|margins\.left:.*|'
                        r'exclusionMode:.*|WlrLayershell\..*)'
                        r'(?:\n        : .*?)*\n',
                        '', source, flags=re.M)
        source = re.sub(r'    anchors \{.*?\n    \}\n', '', source, count=1, flags=re.S)
        source = re.sub(r'    mask: Region \{.*?\n    \}\n', '', source, count=1, flags=re.S)
        source = source.replace('id: progressBarTrack', 'id: progressBarTrack\n                                objectName: "mediaSeekTimeline"', 1) if 'objectName: "mediaSeekTimeline"' not in source else source
        source = source.replace('id: playerControls', 'id: playerControls\n                        readonly property Item probeTimeline: progressBarTrack', 1)
        source = source.replace('id: progressBarTrack', 'id: progressBarTrack\n                                readonly property real probeSeekValue: valueAt(position)', 1)
        observations = '''
    width: 1920; height: 1080
    property var targetScreen: QtObject {
        property string name: "fixture"
        property int width: islandWindow.width
        property int height: islandWindow.height
    }
    property real contentWidth: dashboard.contentWidth
    property real contentHeight: dashboard.contentHeight
    property real contentY: dashboard.contentY
    property real contentOpacity: dashboard.contentOpacity
    property real contentScale: dashboard.contentScale
    property real headerScale: dashboard.headerScale
    property real pageScale: dashboard.pageScale
    property real pageHeight: dashboard.pageHeight
    property real revealedBottom: dashboard.revealedBottom
    readonly property real islandLeft: contentViewport.x
    readonly property real islandRight: contentViewport.x + contentViewport.width
    readonly property real islandTop: contentViewport.y
    readonly property real labelAlpha: idleContent.visible ? contentViewport.opacity : 0
    readonly property real effectiveContentOpacity: contentViewport.opacity
    readonly property real tabStart: dashboard.tabStart
    readonly property real tabEnd: dashboard.tabEnd
    readonly property real tabsReveal: dashboard.tabsReveal
    readonly property bool headerInteractive: dashboard.tabsEnabled
    readonly property bool mediaInteractive: mediaIdentity.enabled
    property real panelWidth: islandShape.pillWidth
    property real panelHeight: islandShape.pillHeight
    property real panelY: islandContainer.y
    function openPower() {
        sessionMenu.restoreEnabled = true;
        sessionMenu.showMenu();
        sessionMenu.capabilities = { sleep: "yes", reboot: "yes", shutdown: "yes" };
        sessionMenu.windowCount = 7;
    }
    onRequestPowerMenu: {
        dismissDashboard();
        collapse();
        openPower();
    }
    readonly property int powerIndex: sessionMenu.focusedIndex
    readonly property string powerPending: sessionMenu.pendingAction
    function blockSleep() { sessionMenu.capabilities = { sleep: "inhibited" }; }
    property real layerHeightBudget: islandWindow.retainedLayerHeight
    readonly property int surfaceResizes: dashboard.surfaceResizes
    readonly property real layerRightSpace: layerWidthBudget - capsuleCenterX
    property real satelliteProgress: satellite.separation
    property bool satelliteInteractive: satellite.enabled
    property string islandPresentation: presentation
    property bool shapeAnimating: islandShape.morphing
    property bool contracting: islandShape.contracting
    property real globalCenter: layerLeftMargin + islandContainer.x + islandContainer.width / 2
    property bool mediaControlsReady: expandedMediaContent.status === Loader.Ready
    property real drawerProgressValue: dashboard.drawerProgress
    property bool drawerAnimating: dashboard.drawerProgress !== (dashboard.sideDrawerOpen ? 1 : 0)
    property bool viewportClips: dashboard.viewportClips
    property real drawerWidth: dashboard.drawerWidth
    property real drawerOpacity: dashboard.drawerOpacity
    property bool drawerVisible: dashboard.drawerVisible
    property real drawerX: dashboard.drawerX
    property real dashboardCardWidth: dashboard.cardDimensions.width
    property real dashboardCardHeight: dashboard.cardDimensions.height
    property bool drawerOverlay: dashboard.drawerOverlay
    property real morphX: dashboard.morphX
    property bool wifiLoaded: dashboard.wifiLoaded
    property bool bluetoothLoaded: dashboard.bluetoothLoaded
    property bool homeLoaded: dashboard.homeLoaded
    property real homeContentHeight: dashboard.homeContentHeight
    property int homeLayoutColumns: dashboard.homeLayoutColumns
    property real tabContentHeight: dashboard.tabContentHeight
    property real tabViewportHeight: dashboard.tabViewportHeight
    property real tabContentWidth: dashboard.tabContentWidth
    property bool tabScrollInteractive: dashboard.tabScrollInteractive
    property real tabOpacity: dashboard.tabOpacity
    readonly property string tabProgressTrace: JSON.stringify(dashboard.probeTabProgressSamples)
    function resetTabProgressTrace() { dashboard.probeTabProgressSamples = []; }
    property real tabOffset: dashboard.tabOffset
    property bool tabInputEnabled: dashboard.tabInputEnabled
    property bool drawerHitTest: dashboard.drawerHitTest
    property string tabName: dashboard.currentTab
    property bool dashboardVisible: dashboard.visible
    property bool expanded: dashboard.expanded
    property bool dashboardClosing: dashboard.closing
    property bool dashboardActiveFocus: dashboard.activeFocus
    property bool sideDrawerOpen: dashboard.sideDrawerOpen
    property bool scrimInteractive: islandWindow.modalOpen
    property string alertType: activeAlert ? activeAlert.type : ""
    property string alertSummary: activeAlert ? (activeAlert.summary || "") : ""
    property string mode: activeMode
    property bool pinned: isPinned
    property bool hoverActive: hoverPreview
    property bool hoverPointer: hoverHandler.hovered
    readonly property bool hoverDwellRunning: hoverDwell.running
    readonly property bool hoverGraceRunning: hoverGrace.running
    readonly property int hoverDwellInterval: hoverDwell.interval
    readonly property int hoverGraceInterval: hoverGrace.interval
    property real probeDwellStart: 0
    property real probeGraceStart: 0
    property real probeDwellElapsed: 0
    property real probeGraceElapsed: 0
    property int probeDwellArm: 0
    property int probeDwellFiredArm: 0
    property int probeDwellFires: 0
    property int probeGraceArm: 0
    property int probeGraceFiredArm: 0
    property int probeGraceFires: 0
    Connections {
        target: hoverDwell
        function onRunningChanged() {
            if (!hoverDwell.running) return;
            islandWindow.probeDwellStart = Date.now();
            islandWindow.probeDwellArm++;
        }
        function onTriggered() {
            islandWindow.probeDwellFiredArm = islandWindow.probeDwellArm;
            islandWindow.probeDwellFires++;
        }
    }
    Connections {
        target: hoverGrace
        function onRunningChanged() {
            if (!hoverGrace.running) return;
            islandWindow.probeGraceStart = Date.now();
            islandWindow.probeGraceArm++;
        }
        function onTriggered() {
            islandWindow.probeGraceFiredArm = islandWindow.probeGraceArm;
            islandWindow.probeGraceFires++;
        }
    }
    Connections {
        target: islandWindow
        function onHoverPreviewChanged() {
            if (islandWindow.hoverPreview)
                islandWindow.probeDwellElapsed = Date.now() - islandWindow.probeDwellStart;
            else
                islandWindow.probeGraceElapsed = Date.now() - islandWindow.probeGraceStart;
        }
    }
    property bool alertTimerRunning: dismissTimer.running || inlineOsdTimer.running
        || (notificationBanners.probeCard?.probeTimerRunning ?? false)
    property int alertTimeout: notificationBanners.latest ? notificationBanners.probeCard.probeTimeout
        : inlineOsdTimer.running ? inlineOsdTimer.interval : dismissTimer.interval
    property string notificationText: notificationBanners.probeCard?.notice.summary ?? ""
    property real notificationOpacity: notificationBanners.probeCard?.opacity ?? 0
    property real notificationY: notificationBanners.probeCard?.visualY ?? 0
    property bool notificationEnabled: !!notificationBanners.probeCard && notificationBanners.probeCard.enabled
    property bool notificationTimerRunning: notificationBanners.probeCard?.probeTimerRunning ?? false
    property real olderNotificationOffset: notificationBanners.cards[1]?.offset ?? 0
    property int notificationCount: notificationBanners.probeActiveCount
    property int retainedNotificationCount: notificationBanners.probeCardCount
    property int notificationActionsCount: notificationBanners.probeCard?.notice.actions.length ?? 0
    property real notificationCardHeight: notificationBanners.probeCard?.height ?? 0
    property bool inlineOsdActive: inlineOsdTimer.running
    property real drawerOffsetValue: dashboard.drawerOffset
    property int positionTickCount: Media.activePlayer.tickCount
    property real expandedTargetWidth: IslandState.targetDimensions(IslandState.State.EXPANDED).width
    property real expandedTargetHeight: IslandState.targetDimensions(IslandState.State.EXPANDED).height
    property real expandedContentWidth: expandedMediaContent.width
    readonly property real mediaControlsBottom: expandedMediaContent.y + expandedMediaContent.height * expandedMediaContent.scale
    property real expandedArtworkWidth: mediaIdentity.artSize
    property real expandedArtworkHeight: mediaIdentity.artSize
    property real expandedArtworkX: 0
    property real expandedArtworkRight: 0
    property real expandedArtworkBottom: 0
    property real expandedDetailsX: 0
    property real expandedDetailsWidth: 0
    property real expandedTimelineLocalX: 0
    property real expandedTimelineX: 0
    property real expandedTimelineY: 0
    readonly property real seekPreviewValue: expandedPlayer?.probeTimeline.probeSeekValue ?? 0
    readonly property string mediaDetail: trackDetail.text
    function replaceTrack() { Media.activePlayer.trackChanged(); }
    function interruptPlayer() {
        const original = Media.activePlayer;
        Media.activePlayer = Media.otherPlayer;
        Media.activePlayer = original;
    }
    function refreshProbeGeometry() {
        expandedArtworkX = artwork.mapToItem(islandContainer, 0, 0).x;
        expandedArtworkRight = artwork.mapToItem(islandContainer, artwork.width, 0).x;
        expandedArtworkBottom = artwork.mapToItem(islandContainer, 0, artwork.height).y;
        expandedDetailsX = trackMetadata.mapToItem(islandContainer, 0, 0).x;
        expandedDetailsWidth = trackMetadata.width;
        const timeline = expandedPlayer?.probeTimeline;
        expandedTimelineLocalX = timeline?.x ?? 0;
        expandedTimelineX = timeline?.mapToItem(islandContainer, 0, 0).x ?? 0;
        expandedTimelineY = timeline?.mapToItem(islandContainer, 0, 0).y ?? 0;
    }
    property real mediaPosition: Media.position
    property int mediaSeekCalls: Media.seekCalls
    property int mediaPreviousCalls: Media.previousCalls
    property int mediaNextCalls: Media.nextCalls
    property real osdValue: osdProgress
    property real osdFillValue: osdFill
    property string osdType: osdKind
    function toggle(tab) { toggleDashboard(tab); }
    function selectTab(tab) { dashboard.currentTab = tab; }
    function dismiss() { dismissDashboard(); }
    function notify(summary) { triggerNotification(summary, "Body", "Test", "", 1, []); }
    function notifyWithActions(summary) {
        triggerNotification(summary, "Body", "Test", "", 2, [{text: "Open", id: "open"}]);
    }
    function notifyWithInvalidActions(summary) {
        triggerNotification(summary, "Body", "Test", "", 2, "[sai]");
    }
    function retireFixtureNotification() { retireNotification(2); }
    function osd() { triggerOsd("vol", 0.5); }
    function osdVolume125() { triggerOsd("vol", 1.25); }
    function osdMutedOutput() { Audio.muted = true; triggerOsd("speaker", 0, "volume"); }
    function osdSilentOutput() { Audio.muted = false; triggerOsd("󰕿", 0, "volume"); }
    function osdDark() { triggerOsd("sun", 0, "brightness"); }
    function osdVolume150() { triggerOsd("vol", 1.5); }
    function osdBrightnessOverflow() { triggerOsd("brightness", 1.25, "brightness"); }
    function osdMicMuted() { triggerOsd("mic-muted", 0, "microphone"); }
    function osdMicOn() { triggerOsd("mic-on", 1, "microphone"); }
    function osdInvalid() { triggerOsd("vol", NaN); }
    function pin() { isPinned = true; }
    function unpin() { collapse(); }
    readonly property string activityShown: motion.shownPayload?.title ?? ""
    readonly property real activityOpacity: motion.opacity
    readonly property bool activityInput: activityContent.enabled
    property int activityActionCount: 0
    onActivityControl: activityActionCount++
    property int focusStartMinutes: 0
    onFocusStartRequested: (minutes) => focusStartMinutes = minutes
    function addActivity(id, kind, progress) {
        const row = {id, kind, generation: 1, createdAt: activities.length, monitor: "fixture",
            title: id, status: kind === "recording" ? "recording" : "running",
            progress, time: kind === "focus" ? "24:59" : "",
            duration: kind === "focus" ? 25 * 60000 : 0,
            capabilities: kind === "focus" ? ["pause", "end", "reset"] : [], source: "Fixture"};
        activities = activities.filter(activity => activity.id !== id).concat(row);
    }
    function setTestProgress() {
        activities = activities.map(row => row.id === "Build" ? Object.assign({}, row, {progress: 0.7}) : row);
    }
    function dropTestFocus() { activities = activities.filter(row => row.kind !== "focus"); }
    function dropTestRecording() { activities = activities.filter(row => row.kind !== "recording"); }
    function clearActivitiesAndMedia() { activities = []; Media.hasPlayer = false; }
    function pinTestFocus() { pinActivity("focus:Focus:1"); }
    function pinTestBuild() { pinActivity("build:Build:1"); }
    function pinOtherTestFocus() { pinActivity("focus:OtherFocus:1"); }
    function setCover(present) { Media.trackArtUrl = present ? Qt.resolvedUrl("cover.ppm").toString() : ""; }
    function enableShelf() {
        collapse();
        shellPresentation = { preferences: { values: { islandShelf: true } }, holds: [],
            releaseOwner: function(owner) {} };
    }
    readonly property bool compactTime: mediaIdentity.visible && mediaIdentity.clockOpacity === 1
    function simulateMedia() {
        Media.activePlayer.identity = "Spotify";
        Media.activePlayer.trackTitle = "Track";
        Media.activePlayer.trackArtist = "Artist";
        Media.activePlayer.canSeek = true;
        Media.activePlayer.canGoPrevious = true;
        Media.activePlayer.canGoNext = true;
        Media.activePlayer.length = 245;
        Media.activePlayer.position = 61;
        Media.trackTitle = "Track";
        Media.trackArtist = "Artist";
        Media.canPrev = true;
        Media.canNext = true;
        Media.canToggle = true;
        Media.position = 61;
        Media.length = 245;
        Media.hasPlayer = true;
        Media.isPlaying = true;
    }
    function simulateYoutubeMedia() {
        Media.activePlayer.identity = "YouTube";
        Media.activePlayer.trackTitle = "Long video title for a stable two-line capsule";
        Media.activePlayer.trackArtist = "Creator";
        Media.activePlayer.canSeek = true;
        Media.activePlayer.canGoPrevious = false;
        Media.activePlayer.canGoNext = false;
        Media.activePlayer.length = 300;
        Media.activePlayer.position = 42;
        Media.trackTitle = Media.activePlayer.trackTitle;
        Media.trackArtist = "Creator";
        Media.canPrev = false;
        Media.canNext = false;
        Media.canToggle = true;
        Media.position = 42;
        Media.length = 300;
        Media.hasPlayer = true;
        Media.isPlaying = true;
    }
    function simulatePausedUntitledMedia() {
        Media.activePlayer.trackTitle = "";
        Media.trackTitle = "Unknown Track";
        Media.isPlaying = false;
    }
    function clearAlert() {
        dismissTimer.stop();
        osdAlert = null;
        inlineOsdTimer.stop();
        notificationBanners.dismissAll();
    }
'''
        source = source.replace('id: islandWindow', 'id: islandWindow\n' + observations, 1)
        (base / 'island/main.qml').write_text(source)
        cpp = r'''
#include <QGuiApplication>
#include <QElapsedTimer>
#include <QQmlApplicationEngine>
#include <QQmlError>
#include <QQuickWindow>
#include <QQuickItem>
#include <QTest>
#include <QImage>
#include <QString>
#include <QJsonDocument>
#include <QJsonObject>
#include <QVariant>
#include <cstring>
#include <cstdio>
int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    QQmlApplicationEngine engine;
    QObject::connect(&engine, &QQmlApplicationEngine::warnings,
                     [](const QList<QQmlError> &warnings) {
        for (const auto &warning : warnings)
            fprintf(stderr, "%s\n", qPrintable(warning.toString()));
    });
    engine.load(QUrl::fromLocalFile(argv[1]));
    if (engine.rootObjects().isEmpty()) return 2;
    auto w = qobject_cast<QQuickWindow*>(engine.rootObjects().first());
    QJsonObject results;
    auto snapshot = [&](const char *name) {
        QMetaObject::invokeMethod(w, "refreshProbeGeometry");
        QJsonObject row;
        for (auto key : {"contentWidth", "contentHeight", "contentY", "contentOpacity", "contentScale",
                         "headerScale", "pageScale", "pageHeight", "revealedBottom",
                         "panelWidth", "panelHeight", "panelY", "layerHeightBudget", "drawerWidth", "drawerOpacity", "drawerX", "morphX", "drawerProgressValue",
                         "tabOpacity", "tabOffset", "dashboardCardWidth", "dashboardCardHeight",
                         "homeContentHeight", "homeLayoutColumns", "tabContentHeight",
                         "expandedTargetWidth", "expandedTargetHeight", "expandedContentWidth", "mediaControlsBottom",
                         "expandedArtworkWidth", "expandedArtworkHeight", "expandedArtworkX",
                         "expandedArtworkRight", "expandedDetailsX", "expandedDetailsWidth",
                         "expandedTimelineLocalX", "expandedTimelineX", "expandedTimelineY", "expandedArtworkBottom", "seekPreviewValue", "mediaPosition", "globalCenter", "notificationY", "notificationCardHeight", "drawerOffsetValue",
                         "tabViewportHeight", "tabContentWidth", "probeDwellElapsed", "probeGraceElapsed",
                         "hoverDwellInterval", "hoverGraceInterval", "activityOpacity",
                         "effectiveContentOpacity", "surfaceResizes", "layerWidthBudget", "layerRightSpace",
                         "islandLeft", "islandRight", "islandTop", "labelAlpha", "tabStart", "tabEnd", "tabsReveal"})
            row[key] = w->property(key).toDouble();
        for (auto key : {"dashboardVisible", "expanded", "viewportClips", "sideDrawerOpen",
                         "dashboardActiveFocus", "scrimInteractive", "pinned", "hoverActive", "hoverPointer",
                         "wifiLoaded", "bluetoothLoaded", "homeLoaded",
                         "alertTimerRunning", "tabInputEnabled", "drawerHitTest", "drawerOverlay",
                         "tabScrollInteractive", "drawerVisible", "contracting", "shapeAnimating", "drawerAnimating", "inlineOsdActive",
                         "hoverDwellRunning", "hoverGraceRunning", "activityInput", "headerInteractive", "mediaInteractive",
                         "compactTime"})
            row[key] = w->property(key).toBool();
        for (auto key : {"alertType", "alertSummary", "mode", "tabName", "tabProgressTrace", "activityShown", "mediaDetail"})
            row[key] = w->property(key).toString();
        if (auto preview = w->findChild<QQuickItem *>("mediaSeekPreview"); preview && preview->isVisible())
            row["seekHint"] = preview->property("text").toString();
        for (auto key : {"probeDwellArm", "probeDwellFiredArm", "probeDwellFires",
                         "probeGraceArm", "probeGraceFiredArm", "probeGraceFires"})
            row[key] = w->property(key).toInt();
        row["shelfWeek"] = w->findChild<QQuickItem *>("islandWeek") != nullptr;
        row["shelfRail"] = w->findChild<QQuickItem *>("islandNavigation") != nullptr;
        row["activityActionCount"] = w->property("activityActionCount").toInt();
        row["focusStartMinutes"] = w->property("focusStartMinutes").toInt();
        if (auto ruler = w->findChild<QQuickItem *>("islandFocusDuration"))
            row["rulerValue"] = ruler->property("value").toInt();
        if (auto tape = w->findChild<QQuickItem *>("islandFocusRulerTape")) {
            if (auto tick = tape->property("currentItem").value<QQuickItem *>())
                row["selectionOffset"] = tick->x() + tick->width()/2 - tape->property("contentX").toReal() - tape->width()/2;
        }
        row["alertTimeout"] = w->property("alertTimeout").toInt();
        row["positionTickCount"] = w->property("positionTickCount").toInt();
        row["osdValue"] = w->property("osdValue").toDouble();
        row["osdFillValue"] = w->property("osdFillValue").toDouble();
        row["osdType"] = w->property("osdType").toString();
        auto compactMedia = w->findChild<QQuickItem *>("islandMediaIdentity");
        row["compactMediaOpacity"] = compactMedia ? compactMedia->opacity() : -1;
        auto osdReadout = w->findChild<QQuickItem *>("feedbackOsdReadout");
        row["osdReadout"] = osdReadout ? osdReadout->property("text").toString() : QString();
        auto osdRing = w->findChild<QQuickItem *>("feedbackOsdRing");
        row["osdRingProgress"] = osdRing ? osdRing->property("displayedProgress").toDouble() : -1;
        row["notificationText"] = w->property("notificationText").toString();
        row["notificationOpacity"] = w->property("notificationOpacity").toDouble();
        row["notificationEnabled"] = w->property("notificationEnabled").toBool();
        row["notificationTimerRunning"] = w->property("notificationTimerRunning").toBool();
        row["olderNotificationOffset"] = w->property("olderNotificationOffset").toDouble();
        row["notificationCount"] = w->property("notificationCount").toInt();
        row["retainedNotificationCount"] = w->property("retainedNotificationCount").toInt();
        row["notificationActionsCount"] = w->property("notificationActionsCount").toInt();
        row["mediaSeekCalls"] = w->property("mediaSeekCalls").toInt();
        row["mediaPreviousCalls"] = w->property("mediaPreviousCalls").toInt();
        row["mediaNextCalls"] = w->property("mediaNextCalls").toInt();
        auto artworkFallback = w->findChild<QQuickItem *>("expandedArtworkFallback");
        row["artworkFallbackVisible"] = artworkFallback && artworkFallback->isVisible();
        for (auto [key, objectName] : {
                 std::pair<const char *, const char *>{"previousActionLabel", "mediaPreviousActionLabel"},
                 {"nextActionLabel", "mediaNextActionLabel"}}) {
            auto label = w->findChild<QQuickItem *>(objectName);
            row[key] = label ? label->property("text").toString() : QString();
        }
        for (auto [key, objectName] : {
                 std::pair<const char *, const char *>{"previousEnabled", "mediaPreviousButton"},
                 {"nextEnabled", "mediaNextButton"}}) {
            auto button = w->findChild<QQuickItem *>(objectName);
            row[key] = button && button->isEnabled();
        }
        results[name] = row;
        if (argc > 2 && (std::strcmp(name, "powerOpen") == 0 || std::strcmp(name, "powerConfirm") == 0))
            w->grabWindow().copy(qRound(w->property("capsuleCenterX").toReal()) - 280, 0, 560, 240)
                .save(QString::fromLocal8Bit(argv[2]) + (std::strcmp(name, "powerOpen") == 0 ? "/power.png" : "/confirm.png"));
        if (argc > 2 && (std::strcmp(name, "spotifyExpanded") == 0
                         || std::strcmp(name, "youtubeExpanded") == 0)) {
            const QImage frame = w->grabWindow();
            const int cropX = (frame.width() - 420) / 2;
            frame.copy(cropX, 0, 420, 160).save(
                QString::fromLocal8Bit(argv[2]) + "/" + name + ".png");
        }
    };
    auto toggle = [&]() {
        return QMetaObject::invokeMethod(w, "toggle", Q_ARG(QVariant, QVariant("Home")));
    };
    auto dismiss = [&]() { return QMetaObject::invokeMethod(w, "dismiss"); };
    auto settle = [&]() {
        QTest::qWait(1);
        if (!QTest::qWaitFor([&] {
                return !w->property("shapeAnimating").toBool()
                    && !w->property("drawerAnimating").toBool()
                    && !w->property("dashboardClosing").toBool()
                    && w->property("panelY").toDouble() == w->property("targetTopGap").toDouble()
                    && (!w->property("expanded").toBool() || w->property("contentOpacity").toDouble() >= 0.999);
            }, 1600)) {
            fprintf(stderr, "Spring did not settle: y=%g targetY=%g height=%g shape=%d drawer=%d\n",
                w->property("panelY").toDouble(), w->property("targetTopGap").toDouble(),
                w->property("panelHeight").toDouble(), w->property("shapeAnimating").toBool(),
                w->property("drawerAnimating").toBool());
            qFatal("Island or drawer spring did not settle");
        }
    };
    auto capsulePoint = [&]() { return QPoint(qRound(w->property("capsuleCenterX").toDouble()), 16); };
    QTest::qWait(100);
    QMetaObject::invokeMethod(w, "openPower");
    snapshot("powerStart");
    QTest::qWaitFor([&] { return w->property("panelWidth").toReal() > 145; }, 500);
    snapshot("powerOpening");
    settle(); snapshot("powerOpen");
    QJsonObject powerLabels;
    // Repeater delegates are visual children, not QObject children of the window.
    auto collectLabels = [&](auto &visit, QQuickItem *item) -> void {
        if (!item->isVisible()) return;
        if (item->objectName().startsWith("powerLabel-") && !item->property("truncated").toBool())
            powerLabels[item->objectName().section('-', 1)] = item->property("text").toString();
        for (auto child : item->childItems()) visit(visit, child);
    };
    collectLabels(collectLabels, w->contentItem());
    results["powerLabels"] = powerLabels;
    QTest::keyClick(w, Qt::Key_Right);
    QTest::keyClick(w, Qt::Key_Right);
    QTest::keyClick(w, Qt::Key_Right);
    QTest::keyClick(w, Qt::Key_Return);
    results["powerArmed"] = w->property("powerPending").toString();
    QTest::keyClick(w, Qt::Key_Right);
    results["powerDisarmedOnMove"] = w->property("powerPending").toString().isEmpty()
        && w->property("powerIndex").toInt() == 3;
    QTest::keyClick(w, Qt::Key_Up);
    results["powerUp"] = w->property("powerIndex").toInt();
    QTest::keyClick(w, Qt::Key_Down);
    results["powerDown"] = w->property("powerIndex").toInt();
    bool numbersSelectOnly = true;
    for (int i = 0; i < 5; ++i) {
        QTest::keyClick(w, Qt::Key(Qt::Key_1 + i));
        numbersSelectOnly &= w->property("powerIndex").toInt() == i
            && w->property("powerPending").toString().isEmpty() && w->property("modalOpen").toBool();
    }
    results["powerNumbers"] = numbersSelectOnly;
    QTest::keyClick(w, Qt::Key_Return);
    QKeyEvent held(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier, QString(), true);
    QGuiApplication::sendEvent(w, &held);
    results["powerHeld"] = w->property("powerPending").toString();
    auto count = w->findChild<QQuickItem *>("sessionWindowCount");
    results["powerCount"] = count ? count->property("text").toString() : QString();
    settle(); snapshot("powerConfirm");
    QTest::keyClick(w, Qt::Key_3);
    results["powerDisarmedOnNumber"] = w->property("powerPending").toString().isEmpty();
    QTest::keyClick(w, Qt::Key_Return);
    QTest::keyClick(w, Qt::Key_Escape);
    results["powerCancelled"] = w->property("powerPending").toString().isEmpty() && w->property("modalOpen").toBool();
    QTest::keyClick(w, Qt::Key_Escape);
    snapshot("powerClosing");
    QTest::qWaitFor([&] { return w->property("panelWidth").toReal() < 324; }, 500);
    QMetaObject::invokeMethod(w, "openPower");
    settle();
    QTest::keyClick(w, Qt::Key_Return);
    results["powerReopened"] = w->property("powerIndex").toInt() == -1
        && w->property("powerPending").toString().isEmpty() && w->property("modalOpen").toBool();
    QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, QPoint(30, 340));
    settle(); snapshot("powerDismissed");
    w->setProperty("reduceMotion", true);
    QMetaObject::invokeMethod(w, "openPower");
    snapshot("powerReduced");
    QMetaObject::invokeMethod(w, "blockSleep");
    QTest::keyClick(w, Qt::Key_2);
    QTest::keyClick(w, Qt::Key_Return);
    auto hint = w->findChild<QQuickItem *>("sessionHint");
    results["blockedSleep"] = hint ? hint->property("text").toString() : QString();
    QTest::keyClick(w, Qt::Key_Escape);
    w->setProperty("reduceMotion", false);
    settle();
    snapshot("beforeOpen");
    if (!toggle()) return 3;
    snapshot("atOpen");
    QTest::qWait(45); snapshot("opening45");
    QTest::qWait(55); snapshot("opening100");
    QTest::qWait(100); snapshot("opening200");
    settle(); snapshot("opened");
    dismiss(); snapshot("closeStart"); QTest::qWait(45); snapshot("closing45");
    QTest::qWait(55); snapshot("closing100");
    QTest::qWait(130); snapshot("closed230");
    settle(); snapshot("closedSettled");
    if (auto power = w->findChild<QQuickItem *>("openPowerMenuButton")) {
        toggle(); settle();
        if (argc > 2)
            w->grabWindow().copy(qRound(w->property("capsuleCenterX").toReal()) - 540, 0, 1080, 95)
                .save(QString::fromLocal8Bit(argv[2]) + "/header.png");
        QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier,
            power->mapToScene(QPointF(power->width() / 2, power->height() / 2)).toPoint());
        settle();
        results["dashboardPower"] = w->property("mode").toString() == "power-menu"
            && !w->property("dashboardVisible").toBool() && w->property("powerIndex").toInt() == -1;
        QTest::keyClick(w, Qt::Key_Escape); settle();
        results["dashboardPowerReleased"] = !w->property("modalOpen").toBool();
    }
    toggle(); QTest::qWait(100); dismiss(); QTest::qWait(45);
    snapshot("beforeReopen"); toggle(); snapshot("afterReopen");
    settle(); snapshot("reopened");
    if (!w->property("dashboardVisible").toBool()) { toggle(); settle(); }
    for (const auto *kind : {"wifi", "bluetooth", "hotspot"}) {
        QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString(kind)));
        double peak = 0, minimumOpacity = 1, maximumOpacity = 0;
        for (int frame = 0; frame < 48; ++frame) {
            QTest::qWait(16);
            peak = qMax(peak, w->property("drawerProgressValue").toDouble());
            minimumOpacity = qMin(minimumOpacity, w->property("drawerOpacity").toDouble());
            maximumOpacity = qMax(maximumOpacity, w->property("drawerOpacity").toDouble());
        }
        settle();
        const QString key = QString("springDrawer_") + kind;
        snapshot(key.toUtf8().constData());
        auto row = results[key].toObject();
        row["peak"] = peak;
        row["minimumOpacity"] = minimumOpacity;
        row["maximumOpacity"] = maximumOpacity;
        results[key] = row;
        auto closeButton = w->findChild<QQuickItem*>("connectivityClose");
        if (!closeButton) return 6;
        QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier,
            closeButton->mapToScene(QPointF(closeButton->width() / 2,
                                           closeButton->height() / 2)).toPoint());
        settle();
        snapshot((QString("closedSpringDrawer_") + kind).toUtf8().constData());
    }
    if (!QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("wifi")))) return 4;
    QTest::qWait(280); snapshot("drawerOpened");
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("bluetooth")));
    QTest::qWait(210); snapshot("bluetoothDrawerOpened");
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("wifi")));
    QTest::qWait(210); snapshot("wifiDrawerRestored");
    w->setWidth(1280); settle(); snapshot("drawer1280Viewport");
    w->setWidth(1080); settle(); snapshot("drawer1080Viewport");
    w->setWidth(960); settle(); snapshot("drawer960Viewport");
    w->setWidth(768); settle(); snapshot("drawer768Viewport");
    w->setWidth(640); settle(); snapshot("drawer640Viewport");
    w->setHeight(360); settle(); snapshot("drawer640x360Viewport");
    dismiss(); settle();
    w->setHeight(536);
    toggle();
    double peakBottom = 0;
    for (int frame = 0; frame < 30; ++frame) {
        QTest::qWait(16);
        peakBottom = qMax(peakBottom,
            w->property("panelY").toDouble() + w->property("panelHeight").toDouble());
    }
    results["narrowOpenPeakBottom"] = QJsonObject{{"bottom", peakBottom}};
    w->setWidth(1920); w->setHeight(1080); settle();
    QMetaObject::invokeMethod(w, "resetTabProgressTrace");
    QMetaObject::invokeMethod(w, "toggle", Q_ARG(QVariant, QVariant("System")));
    // Observe the actual transition instead of assuming a particular frame at 30ms.
    if (!QTest::qWaitFor([&] {
            const auto opacity = w->property("tabOpacity").toDouble();
            return opacity > 0 && opacity < 1;
        }, 500)) qFatal("Tab never entered a partially visible state");
    snapshot("systemTabEntering");
    QTest::qWaitFor([&] { return !w->property("drawerVisible").toBool()
        && w->property("tabOpacity").toDouble() >= 1; }, 1000); snapshot("systemTabSettled");
    QMetaObject::invokeMethod(w, "selectTab", Q_ARG(QVariant, QVariant("Power")));
    QTest::qWait(50); snapshot("tabBeforeRepeat");
    QMetaObject::invokeMethod(w, "selectTab", Q_ARG(QVariant, QVariant("Config")));
    snapshot("tabAfterRepeat");
    QTest::qWait(20); snapshot("tabRepeatNextFrame");
    w->setProperty("reduceMotion", true); snapshot("tabReducedMidflight");
    QTest::qWait(150); snapshot("tabReducedSettled");
    w->setProperty("reduceMotion", false);
    QMetaObject::invokeMethod(w, "selectTab", Q_ARG(QVariant, QVariant("System")));
    QTest::qWait(150);
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("unknown")));
    QTest::qWait(30); snapshot("unknownDrawerIgnored");
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("wifi")));
    QTest::qWait(240); snapshot("systemDrawerRoutesHome");
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("wifi")));
    QTest::qWait(210);
    QMetaObject::invokeMethod(w, "toggle", Q_ARG(QVariant, QVariant("System")));
    QTest::qWait(240);
    QMetaObject::invokeMethod(w, "toggle", Q_ARG(QVariant, QVariant("Home")));
    QTest::qWait(240); snapshot("homeTabRestored");
    QMetaObject::invokeMethod(w, "toggleSideDrawer", Q_ARG(QString, QString("wifi")));
    QTest::qWait(210);
    auto password = w->findChild<QQuickItem*>("wifiPassword");
    if (!password) return 5;
    password->forceActiveFocus();
    QTest::keyClick(w, Qt::Key_Escape);
    QTest::qWait(30); snapshot("drawerEscape");
    QTest::keyClick(w, Qt::Key_Escape);
    QTest::qWait(30); snapshot("dashboardEscape");
    settle(); snapshot("drawerUnloadedAfterClose");
    dismiss(); settle();
    toggle(); dismiss(); QTest::qWait(50); snapshot("earlyDismiss");
    dismiss(); settle();
    toggle(); toggle(); settle(); snapshot("doubleToggle");
    QMetaObject::invokeMethod(w, "simulateMedia");
    settle(); snapshot("mediaRest");
    QMetaObject::invokeMethod(w, "openPower");
    QMetaObject::invokeMethod(w, "osd");
    settle(); snapshot("powerOverMedia");
    QTest::keyClick(w, Qt::Key_Escape);
    settle(); snapshot("mediaAfterPower");
    toggle(); QTest::qWait(95); snapshot("mediaToDashboard");
    settle(); snapshot("mediaDashboard");
    QMetaObject::invokeMethod(w, "clearActivitiesAndMedia");
    snapshot("headerPlayerGone");
    QTest::qWait(250); snapshot("headerIdle");
    QMetaObject::invokeMethod(w, "simulateMedia");
    QTest::qWait(250); snapshot("headerPlayerRestored");
    dismiss();
    QTest::qWaitFor([&] { return w->property("panelHeight").toDouble() == 32
        && w->property("panelWidth").toDouble() == 232; }, 1000);
    snapshot("mediaShapeSettled");
    QTest::qWait(400); snapshot("mediaReturn");
    QMetaObject::invokeMethod(w, "pin");
    const auto mediaHeight = [&]() { return w->property("panelHeight").toDouble(); };
    if (!QTest::qWaitFor([&] { return mediaHeight() >= 32 + 0.1 * 128; }, 500))
        qFatal("Media did not begin expanding");
    QElapsedTimer mediaTravel;
    mediaTravel.start();
    if (!QTest::qWaitFor([&] { return mediaHeight() >= 100; }, 500))
        qFatal("Media did not reach the controls");
    snapshot("mediaGrowing");
    if (!QTest::qWaitFor([&] { return mediaHeight() >= 32 + 0.9 * 128; }, 500))
        qFatal("Media did not reach the expanded controls");
    results["mediaTravel"] = QJsonObject{{"ms", mediaTravel.elapsed()}};
    settle();
    snapshot("playerBeforeOpen");
    toggle(); snapshot("playerOpenStart");
    settle(); snapshot("playerInHeader");
    dismiss(); QTest::qWait(115); snapshot("playerReturning");
    settle();
    QMetaObject::invokeMethod(w, "pin"); settle();
    QMetaObject::invokeMethod(w, "unpin"); QTest::qWait(45);
    snapshot("beforeOsdInterruptsShrink");
    QMetaObject::invokeMethod(w, "osd"); snapshot("osdInterruptsShrink");
    QMetaObject::invokeMethod(w, "clearAlert"); settle();
    QMetaObject::invokeMethod(w, "osd"); snapshot("osdFromMedia");
    QMetaObject::invokeMethod(w, "osdVolume125"); snapshot("osdVolume125");
    QMetaObject::invokeMethod(w, "osdVolume150"); snapshot("osdVolume150");
    QMetaObject::invokeMethod(w, "osdMutedOutput"); snapshot("outputMuted");
    QMetaObject::invokeMethod(w, "osdDark"); snapshot("brightnessWhileMuted");
    QMetaObject::invokeMethod(w, "osdMicOn"); snapshot("micWhileMuted");
    QMetaObject::invokeMethod(w, "osdSilentOutput"); snapshot("outputZero");
    QMetaObject::invokeMethod(w, "osdBrightnessOverflow"); snapshot("osdBrightnessOverflow");
    QMetaObject::invokeMethod(w, "osdInvalid"); snapshot("osdInvalid");
    QMetaObject::invokeMethod(w, "osdMicMuted"); snapshot("osdMicMuted");
    QMetaObject::invokeMethod(w, "osdMicOn"); snapshot("osdMicOn");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Before dashboard")));
    snapshot("notificationReplacesOsd");
    QMetaObject::invokeMethod(w, "osdMicMuted"); snapshot("notificationWinsOverOsd");
    QTest::qWait(260); settle(); snapshot("notificationBeforeDismiss");
    QMetaObject::invokeMethod(w, "clearAlert"); snapshot("notificationDismissStart");
    if (!QTest::qWaitFor([&] {
            auto opacity = w->property("notificationOpacity").toDouble();
            return opacity > 0 && opacity < results["notificationDismissStart"].toObject()["notificationOpacity"].toDouble();
        }, 500)) qFatal("Notification never entered a partial fade");
    snapshot("notificationExiting");
    QTest::qWait(180); settle(); snapshot("notificationDismissed");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Before dashboard")));
    toggle(); snapshot("dashboardClearsAlert");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("During dashboard")));
    snapshot("notificationWhileDashboard");
    QTest::qWait(120);
    dismiss(); QTest::qWait(30); snapshot("dashboardClosingInput");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("During closing")));
    snapshot("notificationWhileClosing");
    settle(); snapshot("dashboardClosedWithoutStaleAlert");
    QMetaObject::invokeMethod(w, "pin");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("During pin")));
    QMetaObject::invokeMethod(w, "osd"); snapshot("pinnedSuppressesAlerts");
    QMetaObject::invokeMethod(w, "unpin"); snapshot("unpinnedRestoresMedia");
    settle();
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::mouseMove(w, capsulePoint());
    if (!QTest::qWaitFor([&] { return w->property("hoverDwellRunning").toBool(); }, 500))
        qFatal("Hover entry did not arm dwell");
    snapshot("hoverBeforeDwell");
    if (!QTest::qWaitFor([&] { return w->property("hoverActive").toBool(); }, 500))
        qFatal("Hover dwell did not expand media");
    snapshot("hoverAfterDwell");
    QTest::mouseMove(w, QPoint(100, 500));
    if (!QTest::qWaitFor([&] { return w->property("hoverGraceRunning").toBool(); }, 500))
        qFatal("Hover exit did not arm grace");
    snapshot("hoverDuringGrace");
    QTest::mouseMove(w, capsulePoint());
    if (!QTest::qWaitFor([&] { return w->property("hoverPointer").toBool()
            && !w->property("hoverGraceRunning").toBool(); }, 500)) qFatal("Reentry did not cancel grace");
    QTest::qWait(w->property("hoverGraceInterval").toInt() + 60);
    snapshot("hoverReentered");
    QTest::mouseMove(w, QPoint(100, 500));
    if (!QTest::qWaitFor([&] { return !w->property("hoverActive").toBool(); }, 600))
        qFatal("Hover grace never expired");
    snapshot("hoverAfterGrace");
    QTest::mouseMove(w, capsulePoint());
    QTest::qWait(200); settle();
    snapshot("hoverSettledBeforePin");
    if (auto seek = w->findChild<QQuickItem *>("mediaSeekTimeline")) {
        const auto middle = seek->mapToScene(QPointF(seek->width() / 2, seek->height() / 2)).toPoint();
        QTest::mouseMove(w, middle);
        QTest::mousePress(w, Qt::LeftButton, Qt::NoModifier, middle);
        const auto outside = middle + QPoint(50, 180);
        QTest::mouseEvent(QTest::MouseMove, w, Qt::LeftButton, Qt::NoModifier, outside, 20);
        QTest::qWait(w->property("hoverGraceInterval").toInt() + 60);
        snapshot("dragPastEdge");
        QMetaObject::invokeMethod(w, "replaceTrack");
        QTest::mouseRelease(w, Qt::LeftButton, Qt::NoModifier, outside);
        snapshot("releaseOnNewTrack");
        QTest::mouseMove(w, middle);
        QTest::mousePress(w, Qt::LeftButton, Qt::NoModifier, middle);
        QMetaObject::invokeMethod(w, "interruptPlayer");
        QTest::mouseRelease(w, Qt::LeftButton, Qt::NoModifier, middle);
        snapshot("releaseAfterPlayerSwitch");
        QTest::mouseMove(w, capsulePoint());
        QTest::qWaitFor([&] { return w->property("hoverActive").toBool(); }, 500);
        settle();
    }
    auto pinButton = w->findChild<QQuickItem*>("islandMediaTrack");
    if (!pinButton) return 6;
    auto pinCenter = pinButton->mapToScene(QPointF(pinButton->width() / 2, pinButton->height() / 2));
    QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, pinCenter.toPoint());
    snapshot("hoverPinnedByClick");
    QTest::qWait(1130); snapshot("pinnedMediaProgressTick");
    QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, QPoint(100, 500));
    QTest::qWait(300); snapshot("hoverDismissedInPlace");
    QTest::qWait(1130); snapshot("unpinnedMediaNoTicks");
    QTest::mouseMove(w, capsulePoint());
    QTest::qWait(240); snapshot("hoverReopenedAfterExit");
    QMetaObject::invokeMethod(w, "pin");
    QMetaObject::invokeMethod(w, "unpin");
    QTest::qWait(310); snapshot("hoverDismissedUnderPointer");
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::mouseMove(w, capsulePoint());
    QTest::qWait(240); snapshot("hoverRearmedAfterExplicitDismiss");
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::qWait(300);
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("First notification")));
    QTest::qWait(900);
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Refreshed notification")));
    snapshot("notificationRefreshed");
    QTest::qWait(3300); snapshot("notificationBeforeExpiry");
    QTest::qWait(1000); snapshot("notificationAfterExpiry");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Notification 88")));
    QTest::qWait(260); settle(); snapshot("notification88");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Superseded")));
    QMetaObject::invokeMethod(w, "notifyWithActions", Q_ARG(QVariant, QVariant("Notification 120")));
    snapshot("notificationReplacementStart");
    QTest::qWait(300); settle(); snapshot("notification120");
    QMetaObject::invokeMethod(w, "clearAlert");
    if (!QTest::qWaitFor([&] { return w->property("retainedNotificationCount").toInt() == 0; }, 500))
        qFatal("Previous notifications failed to retire");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Motion preference old")));
    QMetaObject::invokeMethod(w, "notifyWithActions", Q_ARG(QVariant, QVariant("Motion preference new")));
    if (!QTest::qWaitFor([&] {
        const auto opacity = w->property("notificationOpacity").toDouble();
        const auto olderOffset = w->property("olderNotificationOffset").toDouble();
        return opacity > 0 && opacity < 1 && olderOffset > 0 && olderOffset < 112;
    }, 500)) qFatal("Notification burst had no active entrance and reflow");
    w->setProperty("reduceMotion", true);
    snapshot("notificationMotionReduced");
    w->setProperty("reduceMotion", false);
    QMetaObject::invokeMethod(w, "clearAlert");
    if (!QTest::qWaitFor([&] {
        const auto opacity = w->property("notificationOpacity").toDouble();
        return opacity > 0 && opacity < 1;
    }, 500)) qFatal("Notification burst had no active exit");
    w->setProperty("reduceMotion", true);
    snapshot("notificationExitReduced");
    w->setProperty("reduceMotion", false);
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Notification 88")));
    QMetaObject::invokeMethod(w, "notifyWithActions", Q_ARG(QVariant, QVariant("Notification 120")));
    settle();
    QMetaObject::invokeMethod(w, "notifyWithInvalidActions", Q_ARG(QVariant, QVariant("Invalid actions")));
    settle(); snapshot("notificationInvalidActions");
    QMetaObject::invokeMethod(w, "retireFixtureNotification");
    QTest::qWait(180);
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Notification 88 again")));
    settle(); snapshot("notification88Again");
    QMetaObject::invokeMethod(w, "clearAlert"); settle();
    QMetaObject::invokeMethod(w, "osd"); snapshot("osdClockStart");
    QTest::qWait(2500); snapshot("osdAfterExpiry");
    QTest::mouseMove(w, QPoint(100, 500));
    QMetaObject::invokeMethod(w, "osd");
    QTest::mouseMove(w, capsulePoint());
    QTest::qWait(250); snapshot("hoverDuringAlert");
    if (!QTest::qWaitFor([&] { return w->property("hoverActive").toBool(); }, 3000))
        qFatal("Hover did not rearm after OSD expiry");
    snapshot("hoverAfterAlert");
    QMetaObject::invokeMethod(w, "osd"); snapshot("inlineOsdDuringHover");
    QMetaObject::invokeMethod(w, "osdMutedOutput"); snapshot("inlineMuted");
    QMetaObject::invokeMethod(w, "osdSilentOutput");
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Interrupt hover")));
    snapshot("hoverInterruptedByAlert");
    QMetaObject::invokeMethod(w, "clearAlert");
    if (!QTest::qWaitFor([&] { return w->property("hoverDwellRunning").toBool(); }, 500))
        qFatal("Clearing the alert did not start a fresh dwell");
    snapshot("hoverAfterInterruptionBeforeDwell");
    if (!QTest::qWaitFor([&] { return w->property("hoverActive").toBool(); }, 500))
        qFatal("Fresh dwell did not expand media");
    snapshot("hoverAfterInterruptionDwell");
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::qWait(320);
    QMetaObject::invokeMethod(w, "simulatePausedUntitledMedia");
    settle(); snapshot("pausedUntitledMedia");
    QMetaObject::invokeMethod(w, "simulateMedia");
    QMetaObject::invokeMethod(w, "pin");
    settle(); QTest::qWaitFor([&] { return w->property("mediaControlsReady").toBool(); }, 1000); snapshot("spotifyExpanded");
    QMetaObject::invokeMethod(w, "unpin");
    settle();
    QMetaObject::invokeMethod(w, "simulateYoutubeMedia");
    QMetaObject::invokeMethod(w, "pin");
    settle(); QTest::qWaitFor([&] { return w->property("mediaControlsReady").toBool(); }, 1000); snapshot("youtubeExpanded");
    if (auto back = w->findChild<QQuickItem *>("mediaPreviousButton")) {
        auto center = back->mapToScene(QPointF(back->width() / 2, back->height() / 2));
        QTest::mouseMove(w, center.toPoint());
        snapshot("hoverPrevious");
        QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, center.toPoint());
    }
    snapshot("youtubeSeekBack");
    if (auto forward = w->findChild<QQuickItem *>("mediaNextButton")) {
        auto center = forward->mapToScene(QPointF(forward->width() / 2, forward->height() / 2));
        QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, center.toPoint());
    }
    snapshot("youtubeSeekForward");
    if (auto track = w->findChild<QQuickItem *>("mediaSeekTimeline")) {
        const double left = track->property("leftPadding").toDouble();
        const double available = track->property("availableWidth").toDouble();
        auto handle = qvariant_cast<QQuickItem *>(track->property("handle"));
        if (!handle) return 7;
        const double half = handle->width() / 2;
        const double travel = available - 2 * half;
        auto start = track->mapToScene(QPointF(left + half + travel * 0.25, track->height() / 2));
        auto end = track->mapToScene(QPointF(left + half + travel * 0.75, track->height() / 2));
        QTest::mouseMove(w, end.toPoint());
        snapshot("youtubeSeekHover");
        QTest::mousePress(w, Qt::LeftButton, Qt::NoModifier, start.toPoint());
        QTest::mouseEvent(QTest::MouseMove, w, Qt::LeftButton, Qt::NoModifier, end.toPoint(), 30);
        snapshot("youtubeSeekBeforeRelease");
        QTest::mouseRelease(w, Qt::LeftButton, Qt::NoModifier, end.toPoint());
    }
    snapshot("youtubeSeekDrag");
    if (auto track = w->findChild<QQuickItem *>("mediaSeekTimeline")) {
        track->forceActiveFocus(Qt::TabFocusReason);
        QTest::keyClick(w, Qt::Key_Right);
        snapshot("youtubeSeekKey");
    }
    auto activity = [&](const char *id, const char *kind) {
        return QMetaObject::invokeMethod(w, "addActivity", Q_ARG(QVariant, QVariant(id)),
            Q_ARG(QVariant, QVariant(kind)), Q_ARG(QVariant, QVariant(0.4)));
    };
    activity("Focus", "focus");
    activity("Recording", "recording");
    activity("Build", "build");
    snapshot("recordingDuringPinnedMedia");
    QTest::keyClick(w, Qt::Key_Escape);
    settle(); QTest::qWait(220); snapshot("recordingPrimary");
    toggle(); settle(); snapshot("recordingInHeader");
    QMetaObject::invokeMethod(w, "dropTestRecording");
    QTest::qWait(230); snapshot("activityHeaderChanged");
    dismiss(); settle();
    QMetaObject::invokeMethod(w, "pinTestFocus");
    settle(); QTest::qWait(200); snapshot("expandedFocus");
    QMetaObject::invokeMethod(w, "pinTestBuild");
    snapshot("sameModeRetarget");
    QMetaObject::invokeMethod(w, "pinTestFocus");
    QMetaObject::invokeMethod(w, "pinTestBuild");
    w->setProperty("reduceMotion", true);
    QTest::qWait(10); snapshot("settledReducedActivity");
    QMetaObject::invokeMethod(w, "setTestProgress");
    snapshot("mutablePayload");
    QTest::keyClick(w, Qt::Key_Escape);
    snapshot("dismissedActivity");
    QMetaObject::invokeMethod(w, "pinTestFocus");
    QMetaObject::invokeMethod(w, "dropTestFocus");
    snapshot("removedPinnedActivity");
    QMetaObject::invokeMethod(w, "osd");
    snapshot("osdInterruptsActivity");
    QTest::qWait(2270);
    snapshot("activityRestoredAfterOsd");
    toggle(); snapshot("reducedHeader");
    dismiss(); settle(); snapshot("reducedReturn");
    activity("Focus", "focus");
    activity("OtherFocus", "focus");
    QMetaObject::invokeMethod(w, "pinTestFocus");
    QTest::qWait(50);
    auto resetControl = w->findChild<QQuickItem *>("islandFocusReset");
    if (!resetControl || !resetControl->isVisible()) return 8;
    const auto resetPoint = resetControl->mapToScene(QPointF(resetControl->width() / 2, resetControl->height() / 2)).toPoint();
    QTest::mousePress(w, Qt::LeftButton, Qt::NoModifier, resetPoint);
    QMetaObject::invokeMethod(w, "pinOtherTestFocus");
    QTest::mouseRelease(w, Qt::LeftButton, Qt::NoModifier, resetPoint);
    snapshot("activityStalePress");
    QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, resetPoint);
    snapshot("activityFreshPress");
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::keyClick(w, Qt::Key_Escape);
    QTest::qWait(40);
    if (w->property("islandPresentation").toString() != "split"
        || !w->property("satelliteInteractive").toBool() || w->property("satelliteProgress").toReal() != 1) return 41;
    w->setProperty("tucked", true);
    if (w->property("islandPresentation").toString() != "minimal"
        || w->property("satelliteInteractive").toBool() || w->property("panelWidth").toReal() != 42) return 42;
    w->setProperty("tucked", false);
    QTest::mouseMove(w, capsulePoint());
    QMetaObject::invokeMethod(w, "notify", Q_ARG(QVariant, QVariant("Still visible")));
    QTest::keyClick(w, Qt::Key_Tab);
    QTest::keyClick(w, Qt::Key_Tab, Qt::ShiftModifier);
    if (w->property("hoverTabEnabled").toBool() || w->property("hoverPreview").toBool())
        qFatal("A banner allowed hover keyboard focus");
    QMetaObject::invokeMethod(w, "osdMicMuted");
    QMetaObject::invokeMethod(w, "osdVolume125");
    snapshot("bannerWithLatestOsd");
    QMetaObject::invokeMethod(w, "clearAlert");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabSecondFocus");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabBuild");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabMedia");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabStopwatch");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabWrap");
    QTest::keyClick(w, Qt::Key_Tab, Qt::ShiftModifier);
    QTest::keyClick(w, Qt::Key_Tab, Qt::ShiftModifier);
    snapshot("hoverBacktabMedia");
    QMetaObject::invokeMethod(w, "osd");
    QTest::keyClick(w, Qt::Key_Tab);
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabDuringOsd");
    QTest::mouseMove(w, QPoint(100, 500));
    QTest::qWait(230);
    w->setProperty("osdAlert", QVariant());
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("hoverTabOutside");
    QMetaObject::invokeMethod(w, "clearActivitiesAndMedia");
    QTest::mouseMove(w, capsulePoint());
    QTest::qWait(140);
    snapshot("idleFocusOpened");
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("idleTabMedia");
    QTest::keyClick(w, Qt::Key_Tab, Qt::ShiftModifier);
    snapshot("idleBacktabFocus");
    QTest::qWait(30);
    auto ruler = w->findChild<QQuickItem *>("islandFocusDuration");
    auto startFocus = w->findChild<QQuickItem *>("islandFocusPlay");
    if (!ruler || !startFocus || !startFocus->isVisible()) return 9;
    snapshot("rulerReady");
    ruler->forceActiveFocus(Qt::TabFocusReason);
    for (int i = 0; i < 20; ++i) QTest::keyClick(w, Qt::Key_Right);
    snapshot("rulerEdited");
    const auto playPoint = startFocus->mapToScene(QPointF(startFocus->width() / 2, startFocus->height() / 2)).toPoint();
    QTest::mouseMove(w, playPoint);
    QTest::mouseClick(w, Qt::LeftButton, Qt::NoModifier, playPoint);
    snapshot("idleFocusStartRequested");
    QTest::keyClick(w, Qt::Key_Escape);
    snapshot("idleFocusDismissed");
    QTest::mouseMove(w, QPoint(100, 500));
    QMetaObject::invokeMethod(w, "simulateMedia");
    QTest::mouseMove(w, capsulePoint());
    QTest::keyClick(w, Qt::Key_Tab);
    snapshot("mediaOnlyTabFocus");
    QTest::mouseMove(w, QPoint(100, 500));
    QMetaObject::invokeMethod(w, "enableShelf");
    QTest::qWait(30);
    snapshot("shelfCompact");
    QMetaObject::invokeMethod(w, "pin");
    QTest::qWait(30);
    snapshot("shelfWide");
    w->setWidth(248);
    QMetaObject::invokeMethod(w, "simulateYoutubeMedia");
    QTest::qWait(30);
    if (auto loop = w->findChild<QQuickItem *>("mediaLoopButton")) {
        const auto right = loop->mapToScene(QPointF(loop->width(), 0)).x();
        results["loopFits"] = right <= w->property("capsuleCenterX").toReal() + 116;
    }
    w->setWidth(600);
    QTest::qWait(30);
    snapshot("shelfNarrow");
    QTest::keyClick(w, Qt::Key_Escape);
    QTest::qWait(30);
    snapshot("shelfReleased");
    auto palette = w->findChild<QQuickItem *>("coverPalette");
    if (!palette) return 10;
    const auto neutral = palette->property("ink").value<QColor>();
    QMetaObject::invokeMethod(w, "setCover", Q_ARG(QVariant, QVariant(true)));
    QTest::qWaitFor([&] { return palette->property("colored").toBool(); }, 1000);
    const auto tint = palette->property("ink").value<QColor>();
    results["warmCover"] = tint.red() > tint.green() && tint.green() > tint.blue();
    QMetaObject::invokeMethod(w, "setCover", Q_ARG(QVariant, QVariant(false)));
    QTest::qWaitFor([&] { return !palette->property("colored").toBool(); }, 1000);
    results["restoredInk"] = palette->property("ink").value<QColor>() == neutral;
    fprintf(stdout, "%s\n", QJsonDocument(results).toJson(QJsonDocument::Compact).constData());
    return 0;
}'''
        (base / 'main.cpp').write_text(cpp)
        built = subprocess.run(['c++', '-fPIC', str(base / 'main.cpp'), '-o',
                                str(base / 'check')] + flags.stdout.split(),
                               capture_output=True, text=True, timeout=30)
        if built.returncode:
            raise AssertionError(built.stderr)
        args = [str(base / 'check'), str(base / 'island/main.qml')]
        if os.environ.get('DASHBOARD_MOTION_SCREENSHOT_DIR'):
            args.append(os.environ['DASHBOARD_MOTION_SCREENSHOT_DIR'])
        result = subprocess.run(args,
                                env=environment(base), capture_output=True, text=True, timeout=60)
        if result.returncode:
            raise AssertionError(f'Qt harness exit {result.returncode}: {result.stdout}{result.stderr}')
        cls.rows = json.loads(result.stdout)
        cls.stderr = result.stderr
        # Optional artifact for reviewing the observed geometry, not a test dependency.
        if os.environ.get('DASHBOARD_MOTION_EVIDENCE'):
            Path(os.environ['DASHBOARD_MOTION_EVIDENCE']).write_text(
                json.dumps(cls.rows, indent=2) + '\n')
            Path(os.environ['DASHBOARD_MOTION_EVIDENCE'] + '.stderr').write_text(cls.stderr)

    def test_control_center_opens_the_island_power_menu(self):
        self.assertTrue(self.rows.get('dashboardPower'))
        self.assertTrue(self.rows.get('dashboardPowerReleased'))

    def test_power_keyboard_selection_is_not_confirmation(self):
        self.assertTrue(self.rows['powerDisarmedOnMove'])
        self.assertEqual((self.rows['powerUp'], self.rows['powerDown']), (2, 3))
        self.assertTrue(self.rows['powerNumbers'])
        self.assertEqual(self.rows['powerHeld'], 'shutdown')
        self.assertTrue(self.rows['powerDisarmedOnNumber'])
        self.assertEqual(self.rows['powerCount'], '7 windows open')
        self.assertEqual(self.rows['powerOpen']['panelHeight'], self.rows['powerConfirm']['panelHeight'])

    def test_inhibited_sleep_is_explained(self):
        self.assertIn("blocking Sleep", self.rows['blockedSleep'])

    def test_power_menu_expands_in_place_and_releases_input(self):
        opening, opened = self.rows['powerOpening'], self.rows['powerOpen']
        self.assertEqual(self.rows['powerStart']['panelWidth'], 138)
        self.assertTrue(opening['shapeAnimating'])
        self.assertLess(self.rows['powerStart']['panelWidth'], opening['panelWidth'])
        self.assertLess(opening['panelWidth'], opened['panelWidth'])
        self.assertLess(opening['panelHeight'], opened['panelHeight'])
        self.assertEqual(self.rows['powerLabels'], {
            'lock': 'Lock', 'sleep': 'Sleep', 'logout': 'Log out', 'reboot': 'Restart', 'shutdown': 'Shut down',
        })
        self.assertEqual((opened['mode'], opened['panelWidth']), ('power-menu', 464))
        self.assertGreater(opened['panelHeight'], 116)
        self.assertLessEqual(opened['panelHeight'], 190)
        self.assertLessEqual(opened['panelY'], 18)
        self.assertTrue(opened['scrimInteractive'])
        self.assertEqual(self.rows['powerArmed'], 'logout')
        self.assertTrue(self.rows['powerCancelled'])
        self.assertFalse(self.rows['powerClosing']['scrimInteractive'])
        self.assertTrue(self.rows['powerReopened'])
        self.assertEqual(self.rows['powerDismissed']['mode'], 'idle')
        self.assertEqual(self.rows['powerReduced']['panelWidth'], opened['panelWidth'])
        self.assertFalse(self.rows['powerReduced']['shapeAnimating'])
        self.assertEqual(self.rows['powerOverMedia']['mode'], 'power-menu')
        self.assertEqual(self.rows['powerOverMedia']['compactMediaOpacity'], 0)
        self.assertEqual(self.rows['mediaAfterPower']['mode'], 'media')

    def test_artwork_tint_resets_when_the_cover_disappears(self):
        self.assertTrue(self.rows["warmCover"])
        self.assertTrue(self.rows["restoredInk"])

    def test_pinning_keeps_single_card_without_calendar_or_shortcut_bar(self):
        self.assertTrue(self.rows["loopFits"])
        for key in ("shelfCompact", "shelfReleased"):
            row = self.rows[key]
            self.assertEqual(row["panelWidth"], 148, key)
            self.assertTrue(row["compactTime"], key)
            self.assertFalse(row["shelfRail"] or row["shelfWeek"] or row["pinned"], key)
        for key in ("shelfWide", "shelfNarrow"):
            row = self.rows[key]
            self.assertEqual(row["panelWidth"], 420, key)
            self.assertEqual(row["expandedContentWidth"], 380, key)
            self.assertFalse(row["compactTime"], key)
            self.assertTrue(row["pinned"], key)
            self.assertFalse(row["shelfRail"], key)
            self.assertFalse(row["shelfWeek"], key)

    def test_connectivity_menus_bounce_gently_and_unload_after_closing(self):
        for kind in ('wifi', 'bluetooth', 'hotspot'):
            with self.subTest(menu=kind):
                opened = self.rows['springDrawer_' + kind]
                self.assertGreater(opened['peak'], 1.005, opened)
                self.assertLess(opened['peak'], 1.08, opened)
                self.assertEqual(opened['drawerProgressValue'], 1, opened)
                self.assertGreaterEqual(opened['minimumOpacity'], 0, opened)
                self.assertLessEqual(opened['maximumOpacity'], 1, opened)
                self.assertTrue(opened['drawerHitTest'], opened)
                closed = self.rows['closedSpringDrawer_' + kind]
                self.assertTrue(closed['expanded'], closed)
                self.assertEqual(closed['drawerProgressValue'], 0, closed)
                self.assertFalse(closed['drawerVisible'], closed)
                self.assertFalse(closed['wifiLoaded'] or closed['bluetoothLoaded'], closed)

    def test_content_size_stays_fixed_during_motion(self):
        for name in ('opening45', 'opening100', 'opening200', 'closing45'):
            with self.subTest(frame=name):
                self.assertEqual((self.rows[name]['contentWidth'], self.rows[name]['contentHeight']),
                                 (1040, 552), self.rows[name])
                self.assertTrue(self.rows[name]['viewportClips'], self.rows[name])

    def test_control_center_unfolds_horizontally_then_down_without_zoom(self):
        start, end = self.rows['beforeOpen'], self.rows['opened']
        for name in ('opening45', 'opening100'):
            row = self.rows[name]
            horizontal = (row['panelWidth'] - start['panelWidth']) / (end['panelWidth'] - start['panelWidth'])
            vertical = (row['panelHeight'] - start['panelHeight']) / (end['panelHeight'] - start['panelHeight'])
            self.assertGreater(horizontal, vertical, name)
        for name in ('opening45', 'opening100', 'opening200', 'opened', 'closing45',
                     'closing100', 'beforeReopen', 'afterReopen', 'reopened'):
            row = self.rows[name]
            for prop in ('contentScale', 'headerScale', 'pageScale'):
                self.assertEqual(row[prop], 1, (name, prop))
            self.assertEqual(row['pageHeight'], end['pageHeight'], name)
            if row['contentOpacity'] > 0:
                self.assertLess(row['revealedBottom'], row['panelHeight'], name)

    def test_island_content_fades_into_full_width_control_center_and_returns_on_close(self):
        for name in ("opened", "mediaDashboard", "activityHeaderChanged", "reducedHeader", "reopened"):
            row = self.rows[name]
            self.assertEqual(row["effectiveContentOpacity"], 0, name)
            self.assertEqual(row["compactMediaOpacity"], 0, name)
            self.assertEqual(row["tabsReveal"], 1, name)
            self.assertEqual(row["tabStart"], 16, name)
            self.assertEqual(row["tabEnd"], row["panelWidth"] - 16, name)
        for name in ("beforeOpen", "atOpen", "closedSettled"):
            self.assertEqual(self.rows[name]["labelAlpha"], 1, name)
        for a, b in (("beforeOpen", "atOpen"), ("opened", "closeStart"), ("beforeReopen", "afterReopen")):
            for prop in ("islandLeft", "islandTop", "islandRight", "effectiveContentOpacity", "tabsReveal"):
                self.assertAlmostEqual(self.rows[a][prop], self.rows[b][prop], delta=0.01, msg=(a, prop))
        for name in ("opening45", "opening100", "closing100", "closed230"):
            row = self.rows[name]
            self.assertGreater(row["labelAlpha"] + row["tabsReveal"], 0.1, name)
            self.assertLessEqual(row["tabEnd"], row["panelWidth"], name)
        self.assertLess(self.rows["opening100"]["labelAlpha"], 1)
        self.assertFalse(self.rows["opening45"]["headerInteractive"])
        self.assertTrue(self.rows["opened"]["headerInteractive"])
        self.assertFalse(self.rows["closeStart"]["headerInteractive"])

    def test_open_control_center_hides_media_and_activity_without_losing_state(self):
        for name in ("mediaDashboard", "playerInHeader", "recordingInHeader", "activityHeaderChanged"):
            self.assertEqual(self.rows[name]["effectiveContentOpacity"], 0, name)
            self.assertEqual(self.rows[name]["compactMediaOpacity"], 0, name)
            self.assertFalse(self.rows[name]["mediaInteractive"], name)
            self.assertFalse(self.rows[name]["activityInput"], name)
        self.assertEqual(self.rows["playerOpenStart"]["compactMediaOpacity"], 1)
        self.assertEqual(self.rows["playerOpenStart"]["expandedArtworkWidth"],
                         self.rows["playerBeforeOpen"]["expandedArtworkWidth"])
        self.assertEqual(self.rows["mediaReturn"]["compactMediaOpacity"], 1)
        self.assertEqual(self.rows["recordingInHeader"]["activityShown"], self.rows["recordingPrimary"]["activityShown"])
        self.assertEqual(self.rows["activityHeaderChanged"]["activityShown"], "Focus")
        self.assertEqual(self.rows["activityHeaderChanged"]["contentOpacity"], 1)
        self.assertEqual(self.rows["reducedReturn"]["tabsReveal"], 0)
        self.assertEqual(self.rows["reducedReturn"]["effectiveContentOpacity"], 1)
        self.assertFalse(self.rows["reducedReturn"]["dashboardVisible"])

    def test_control_center_tabs_stay_put_when_the_player_appears_or_disappears(self):
        for name in ("headerPlayerGone", "headerIdle", "headerPlayerRestored"):
            for prop in ("tabStart", "tabEnd", "tabsReveal", "contentOpacity"):
                self.assertEqual(self.rows[name][prop], self.rows["opened"][prop], (name, prop))
            self.assertEqual(self.rows[name]["effectiveContentOpacity"], 0, name)
            self.assertEqual(self.rows[name]["compactMediaOpacity"], 0, name)

    def test_preview_never_seeks_and_changing_track_or_player_cancels_a_drag(self):
        self.assertTrue(self.rows["dragPastEdge"]["hoverActive"])
        self.assertFalse(self.rows["dragPastEdge"]["hoverGraceRunning"])
        for key in ("releaseOnNewTrack", "releaseAfterPlayerSwitch"):
            row = self.rows[key]
            self.assertEqual(row["mediaSeekCalls"], self.rows["hoverSettledBeforePin"]["mediaSeekCalls"], key)
            self.assertEqual(row["seekPreviewValue"], row["mediaPosition"], key)
        self.assertEqual(self.rows["hoverPrevious"]["mediaDetail"], "Back 10 seconds")
        hover = self.rows["youtubeSeekHover"]
        self.assertEqual(hover.get("seekHint"), "3:45")
        self.assertEqual(hover["mediaPosition"], 42)
        self.assertEqual(hover["mediaSeekCalls"], 2)
        self.assertEqual(self.rows["youtubeSeekBeforeRelease"]["seekHint"], hover["seekHint"])
        self.assertEqual(self.rows["youtubeSeekKey"]["mediaSeekCalls"], 4)
        self.assertEqual(self.rows["youtubeSeekKey"]["mediaPosition"], self.rows["youtubeSeekDrag"]["mediaPosition"] + 1)

    def test_expanded_capsule_is_horizontal_and_uses_seek_fallback(self):
        expanded = self.rows["youtubeExpanded"]
        self.assertEqual((expanded["expandedTargetWidth"], expanded["expandedTargetHeight"]), (420, 160))
        self.assertEqual(expanded["expandedContentWidth"], 380)
        self.assertEqual((expanded["expandedArtworkWidth"], expanded["expandedArtworkHeight"]), (54, 54))
        self.assertGreaterEqual(expanded["expandedDetailsX"], expanded["expandedArtworkRight"] + 8, expanded)
        self.assertGreaterEqual(expanded["expandedTimelineY"], expanded["expandedArtworkBottom"], expanded)
        self.assertGreaterEqual(expanded["expandedTimelineX"], 0, expanded)
        self.assertEqual(expanded["previousActionLabel"], "−10s")
        self.assertEqual(expanded["nextActionLabel"], "+10s")
        self.assertTrue(expanded["previousEnabled"])
        self.assertTrue(expanded["nextEnabled"])
        self.assertEqual(self.rows["youtubeSeekBack"]["mediaPosition"], 32)
        self.assertEqual(self.rows["youtubeSeekForward"]["mediaPosition"], 42)
        self.assertEqual(self.rows["youtubeSeekForward"]["mediaSeekCalls"], 2)
        self.assertEqual(self.rows["youtubeSeekForward"]["mediaPreviousCalls"], 0)
        self.assertEqual(self.rows["youtubeSeekForward"]["mediaNextCalls"], 0)
        self.assertAlmostEqual(self.rows["youtubeSeekDrag"]["mediaPosition"], 225, delta=1)
        self.assertEqual(self.rows["youtubeSeekBeforeRelease"]["mediaSeekCalls"], 2)
        self.assertEqual(self.rows["youtubeSeekBeforeRelease"]["mediaPosition"], 42)
        self.assertEqual(self.rows["youtubeSeekDrag"]["mediaSeekCalls"], 3)
        self.assertEqual(self.rows["youtubeSeekDrag"]["mediaPosition"], self.rows["youtubeSeekBeforeRelease"]["seekPreviewValue"])
        spotify = self.rows["spotifyExpanded"]
        self.assertEqual(spotify["previousActionLabel"], "󰒮")
        self.assertEqual(spotify["nextActionLabel"], "󰒭")
        self.assertEqual(spotify["mediaPosition"], 61)
        self.assertTrue(spotify["artworkFallbackVisible"])

    def test_reveal_moves_and_fades_before_final_geometry(self):
        first, middle, opened = (self.rows[name] for name in ('opening45', 'opening100', 'opened'))
        self.assertLess(first['panelHeight'], middle['panelHeight'])
        self.assertLess(middle['panelHeight'], 552)
        self.assertLess(first['contentY'], 0, first)
        self.assertLess(first['contentY'], middle['contentY'])
        self.assertLess(first['contentOpacity'], middle['contentOpacity'])
        self.assertEqual((opened['panelWidth'], opened['panelHeight'], opened['panelY']),
                         (1040, 552, 18))
        self.assertEqual((opened['contentY'], opened['contentOpacity']), (0, 1))
        self.assertNotIn('ReferenceError', self.stderr)
        self.assertNotIn('TypeError', self.stderr)
        self.assertNotIn('Binding loop', self.stderr)

    def test_horizontal_center_during_open_close_and_reversal(self):
        for key in ('opening45', 'opening100', 'opening200', 'opened', 'closeStart',
                    'closing45', 'closing100', 'closed230', 'closedSettled',
                    'beforeReopen', 'afterReopen', 'reopened'):
            row = self.rows[key]
            self.assertAlmostEqual(row['globalCenter'], 960, delta=0.5, msg=key)
        for key in ('springDrawer_wifi', 'drawerOpened', 'closedSpringDrawer_wifi'):
            row = self.rows[key]
            self.assertAlmostEqual(row['globalCenter'] + row['drawerOffsetValue'], 960, delta=0.5, msg=key)

    def test_close_keeps_modal_visible_until_spring_settles(self):
        self.assertTrue(self.rows['closing45']['dashboardVisible'])
        self.assertTrue(self.rows['closing45']['contracting'])
        self.assertTrue(self.rows['closing45']['shapeAnimating'])
        self.assertFalse(self.rows['opening45']['contracting'])
        self.assertLess(self.rows['closed230']['panelHeight'],
                        self.rows['closing45']['panelHeight'])
        self.assertFalse(self.rows['closedSettled']['dashboardVisible'], self.rows['closedSettled'])
        self.assertEqual(self.rows['closedSettled']['panelHeight'], 32)
        self.assertEqual(self.rows['closedSettled']['panelWidth'], 138)

    def test_close_does_not_collapse_most_of_the_surface_in_the_first_frames(self):
        opened = self.rows['opened']['panelHeight']
        target = self.rows['closedSettled']['panelHeight']
        midway = (opened - self.rows['closing100']['panelHeight']) / (opened - target)
        self.assertLess(midway, 0.7,
                        'closing rushes to the target then spends its remaining time creeping')

    def test_collapse_retracts_visibly_then_returns_to_rest(self):
        self.assertEqual(self.rows['opened']['panelY'], 18)
        for frame in ('closing45', 'closing100', 'closed230'):
            with self.subTest(frame=frame):
                row = self.rows[frame]
                self.assertGreaterEqual(row['panelY'], 0)
                self.assertLessEqual(row['panelY'], 18)
                self.assertGreaterEqual(row['layerHeightBudget'], row['panelY'] + row['panelHeight'])
                progress = min(1, max(0, (row['panelHeight'] - 32) / (160 - 32)))
                expected_y = 6 + 12 * progress * progress * (3 - 2 * progress)
                self.assertAlmostEqual(row['panelY'], expected_y, delta=0.15)
        self.assertLess(self.rows['closed230']['panelY'], self.rows['closing100']['panelY'])
        self.assertEqual(self.rows['closedSettled']['panelY'], 6)
        self.assertAlmostEqual(self.rows['beforeReopen']['panelY'],
                               self.rows['afterReopen']['panelY'], delta=0.1)
        self.assertEqual(self.rows['reopened']['panelY'], 18)
        for frame in ('youtubeExpanded', 'spotifyExpanded'):
            row = self.rows[frame]
            self.assertEqual(row['panelY'], 18)
            self.assertGreaterEqual(row['layerHeightBudget'], row['panelY'] + row['panelHeight'])

    def test_compact_media_is_ready_when_the_surface_finishes_contracting(self):
        self.assertEqual(self.rows['mediaShapeSettled']['compactMediaOpacity'], 1,
                         'a second opacity animation must not trail the shrinking surface')

    def test_osd_interrupt_keeps_contracting_from_the_rendered_size(self):
        before = self.rows['beforeOsdInterruptsShrink']
        interrupted = self.rows['osdInterruptsShrink']
        self.assertGreater(before['panelHeight'], 48)
        self.assertTrue(interrupted['contracting'], interrupted)
        self.assertTrue(interrupted['shapeAnimating'])

    def test_reopening_during_close_reverses_without_reset(self):
        self.assertAlmostEqual(self.rows['beforeReopen']['panelHeight'],
                               self.rows['afterReopen']['panelHeight'], delta=1)
        self.assertTrue(self.rows['reopened']['dashboardVisible'], self.rows['reopened'])
        self.assertTrue(self.rows['reopened']['expanded'], self.rows['reopened'])
        self.assertEqual(self.rows['reopened']['panelHeight'], 552)


    def test_activity_motion_retains_outgoing_content_without_input(self):
        self.assertEqual(self.rows["recordingDuringPinnedMedia"]["mode"], "expanded")
        self.assertEqual(self.rows["recordingPrimary"]["activityShown"], "Recording")
        focus = self.rows["expandedFocus"]
        self.assertEqual(focus["activityShown"], "Focus")
        self.assertEqual(focus["panelHeight"], 192)
        self.assertTrue(focus["scrimInteractive"])
        outgoing = self.rows["sameModeRetarget"]
        self.assertEqual(outgoing["activityShown"], "Focus")
        self.assertFalse(outgoing["activityInput"])
        build = self.rows["settledReducedActivity"]
        self.assertEqual(build["activityShown"], "Build")
        self.assertTrue(build["activityInput"])
        self.assertFalse(build["shapeAnimating"])
        for key in ("activityShown", "activityInput", "activityOpacity", "panelHeight"):
            self.assertEqual(self.rows["mutablePayload"][key], build[key])
        self.assertFalse(self.rows["dismissedActivity"]["scrimInteractive"])
        self.assertFalse(self.rows["removedPinnedActivity"]["scrimInteractive"])
        self.assertEqual(self.rows["osdInterruptsActivity"]["mode"], "volume")
        self.assertEqual(self.rows["activityRestoredAfterOsd"]["activityShown"], "Build")
        self.assertEqual(self.rows["activityStalePress"]["activityActionCount"], 0)
        self.assertEqual(self.rows["activityFreshPress"]["activityActionCount"], 1)

    def test_content_fade_and_translation_retarget_without_reset(self):
        middle = self.rows['opening100']
        self.assertGreater(middle['contentOpacity'], 0)
        self.assertLess(middle['contentOpacity'], 1)
        self.assertEqual(middle['contentScale'], 1)
        self.assertGreater(middle['contentY'], -14)
        self.assertLess(middle['contentY'], 0)
        for before, after in (('opened', 'closeStart'), ('beforeReopen', 'afterReopen')):
            for key in ('contentOpacity', 'contentY', 'contentScale'):
                self.assertAlmostEqual(self.rows[before][key], self.rows[after][key], delta=0.001)
        self.assertEqual(self.rows['reopened']['contentScale'], 1)
        self.assertEqual(self.rows['reopened']['contentY'], 0)

    def test_notification_payload_survives_fade_without_retaining_input(self):
        shown = self.rows['notificationBeforeDismiss']
        start = self.rows['notificationDismissStart']
        exiting = self.rows['notificationExiting']
        self.assertEqual(shown['notificationText'], 'Before dashboard')
        self.assertEqual(start['notificationText'], shown['notificationText'])
        self.assertEqual(exiting['notificationText'], shown['notificationText'])
        self.assertEqual(start['notificationOpacity'], shown['notificationOpacity'])
        self.assertGreater(exiting['notificationOpacity'], 0)
        self.assertLess(exiting['notificationOpacity'], start['notificationOpacity'])
        self.assertGreater(exiting['notificationY'], 0)
        self.assertLess(exiting['notificationY'], start['notificationY'])
        self.assertEqual(start['notificationCount'], 0)
        self.assertEqual(start['retainedNotificationCount'], 1)
        self.assertFalse(start['notificationEnabled'])
        self.assertEqual(self.rows['notificationDismissed']['notificationOpacity'], 0)

    def test_notification_burst_retains_previous_card_and_animates_latest(self):
        original = self.rows['notification88']
        replacing = self.rows['notificationReplacementStart']
        latest = self.rows['notification120']
        self.assertEqual(original['notificationText'], 'Notification 88')
        self.assertEqual(replacing['notificationCount'], 2)
        self.assertEqual(replacing['retainedNotificationCount'], 2)
        self.assertEqual(replacing['notificationText'], 'Notification 120')
        self.assertLess(replacing['notificationOpacity'], latest['notificationOpacity'])
        self.assertEqual(latest['notificationOpacity'], 1)
        self.assertTrue(latest['notificationEnabled'])
        self.assertEqual(latest['notificationCount'], 2)

    def test_reduced_motion_settles_active_banner_entrance_reflow_and_exit(self):
        shown = self.rows["notificationMotionReduced"]
        self.assertEqual(shown["notificationOpacity"], 1, shown)
        self.assertEqual(shown["olderNotificationOffset"], 112, shown)
        self.assertEqual(shown["notificationCount"], 2, shown)
        self.assertTrue(shown["notificationTimerRunning"], shown)
        retired = self.rows["notificationExitReduced"]
        self.assertEqual(retired["retainedNotificationCount"], 0, retired)
        self.assertFalse(retired["notificationEnabled"], retired)

    def test_dismiss_cancels_pending_open(self):
        self.assertFalse(self.rows['earlyDismiss']['expanded'], self.rows['earlyDismiss'])
        self.assertFalse(self.rows['doubleToggle']['dashboardVisible'], self.rows['doubleToggle'])
        self.assertFalse(self.rows['doubleToggle']['expanded'], self.rows['doubleToggle'])

    def test_media_does_not_resize_the_hidden_control_center(self):
        rest = self.rows["mediaReturn"]
        grown = self.rows["playerBeforeOpen"]
        self.assertGreater(grown["panelWidth"], rest["panelWidth"])
        self.assertEqual(rest["surfaceResizes"], grown["surfaceResizes"])
        self.assertGreater(self.rows["playerInHeader"]["surfaceResizes"], grown["surfaceResizes"])

    def test_layer_width_and_center_stay_fixed_across_dashboard_modes(self):
        names = ("atOpen", "opening45", "opening100", "opened", "closing45",
                 "closedSettled", "beforeReopen", "afterReopen", "reopened",
                 "mediaRest", "mediaDashboard", "mediaReturn")
        baseline = self.rows["beforeOpen"]
        for name in names:
            row = self.rows[name]
            with self.subTest(mode=name):
                self.assertEqual(row["layerWidthBudget"], baseline["layerWidthBudget"])
                self.assertAlmostEqual(row["globalCenter"], baseline["globalCenter"], delta=0.5)
        self.assertGreaterEqual(baseline["layerRightSpace"],
                                self.rows["playerBeforeOpen"]["panelWidth"] / 2 + 20)
        self.assertGreaterEqual(baseline["layerRightSpace"],
                                self.rows["opened"]["panelWidth"] / 2 + self.rows["opened"]["drawerWidth"])

    def test_media_expansion_has_a_visible_spring_travel(self):
        # The faster media spring travels 10–90% in about 98 ms. Allow two
        # sampling ticks for the offscreen clock while guarding against a snap.
        self.assertGreater(self.rows['mediaTravel']['ms'], 70)
        self.assertLess(self.rows['mediaTravel']['ms'], 155)
        growing = self.rows['mediaGrowing']
        self.assertLess(growing['panelHeight'], 160)
        self.assertLessEqual(growing['mediaControlsBottom'], growing['panelHeight'])

    def test_media_restored_after_dashboard(self):
        self.assertEqual(self.rows['mediaRest']['panelWidth'], 232)
        self.assertEqual(self.rows['mediaDashboard']['panelWidth'], 1040)
        self.assertEqual(self.rows['mediaReturn']['panelWidth'], 232)
        self.assertEqual(self.rows['mediaReturn']['panelHeight'], 32)
        self.assertFalse(self.rows['mediaReturn']['dashboardVisible'])

    def test_sidecar_preserves_content_size(self):
        row = self.rows['drawerOpened']
        self.assertTrue(row['sideDrawerOpen'], row)
        self.assertEqual(row['drawerWidth'], 360)
        self.assertEqual((row['contentWidth'], row['contentHeight']), (1040, 552))

    def test_unknown_drawer_is_ignored_and_non_home_drawer_returns_home(self):
        unknown = self.rows['unknownDrawerIgnored']
        self.assertEqual(unknown['tabName'], 'System')
        self.assertFalse(unknown['sideDrawerOpen'], unknown)
        routed = self.rows['systemDrawerRoutesHome']
        self.assertEqual(routed['tabName'], 'Home')
        self.assertTrue(routed['sideDrawerOpen'], routed)

    def test_dashboard_takes_focus_on_open_and_releases_it_on_close(self):
        self.assertTrue(self.rows['opened']['dashboardActiveFocus'], self.rows['opened'])
        self.assertFalse(self.rows['closing45']['dashboardActiveFocus'], self.rows['closing45'])

    def test_tab_switch_enters_smoothly_and_restores_interaction(self):
        entering = self.rows['systemTabEntering']
        settled = self.rows['systemTabSettled']
        self.assertEqual(entering['tabName'], 'System')
        self.assertGreater(entering['tabOffset'], 0, entering)
        self.assertLess(entering['tabOffset'], 1, entering)
        self.assertGreater(entering['tabOpacity'], 0, entering)
        self.assertLess(entering['tabOpacity'], 1, entering)
        self.assertAlmostEqual(entering['tabOffset'], 4 * (1 - entering['tabOpacity']), delta=0.01)
        self.assertEqual(entering['tabInputEnabled'], entering['tabOpacity'] >= 0.8, entering)
        samples = json.loads(settled['tabProgressTrace'])
        self.assertGreaterEqual(len(samples), 3, samples)
        self.assertAlmostEqual(samples[0], 0.84, delta=0.001)
        self.assertTrue(all(0.84 <= value <= 1 for value in samples), samples)
        self.assertTrue(all(a <= b for a, b in zip(samples, samples[1:])), samples)
        self.assertTrue(any(0.84 < value < 1 for value in samples), samples)
        self.assertEqual(samples[-1], 1)
        self.assertEqual((settled['tabOffset'], settled['tabOpacity']), (0, 1))
        self.assertTrue(settled['tabInputEnabled'], settled)
        self.assertEqual((settled['contentWidth'], settled['contentHeight']), (1040, 552))
        self.assertEqual(self.rows['homeTabRestored']['tabName'], 'Home')
        self.assertEqual(self.rows['homeTabRestored']['tabOpacity'], 1)

    def test_repeated_tab_switch_preserves_motion_and_reduce_motion_settles(self):
        before, after, next_frame = (self.rows[name] for name in
                                     ('tabBeforeRepeat', 'tabAfterRepeat', 'tabRepeatNextFrame'))
        self.assertGreater(before['tabOpacity'], 0.84, before)
        self.assertLess(before['tabOpacity'], 1, before)
        for key in ('tabOpacity', 'tabOffset'):
            self.assertAlmostEqual(before[key], after[key], delta=0.001, msg=key)
        self.assertGreaterEqual(next_frame['tabOpacity'], after['tabOpacity'])
        self.assertLess(next_frame['tabOpacity'], 1, next_frame)
        self.assertLessEqual(next_frame['tabOffset'], after['tabOffset'])
        self.assertEqual(after['tabName'], 'Config')
        for name in ('tabReducedMidflight', 'tabReducedSettled'):
            row = self.rows[name]
            self.assertEqual((row['tabOpacity'], row['tabOffset']), (1, 0), row)
            self.assertTrue(row['tabInputEnabled'], row)
            self.assertEqual(row['tabName'], 'Config')

    def test_tab_switch_dismisses_stale_drawer_and_releases_input(self):
        entering = self.rows['systemTabEntering']
        settled = self.rows['systemTabSettled']
        self.assertFalse(entering['sideDrawerOpen'], entering)
        self.assertGreater(entering['drawerWidth'], 0, entering)
        self.assertFalse(entering['drawerHitTest'], entering)
        self.assertEqual(settled['drawerWidth'], 360)
        self.assertEqual(settled['drawerOpacity'], 0)
        self.assertFalse(settled['drawerVisible'])
        self.assertFalse(settled['wifiLoaded'])
        self.assertFalse(self.rows['homeTabRestored']['sideDrawerOpen'])

    def test_escape_from_focused_drawer_field_closes_drawer_then_dashboard(self):
        self.assertTrue(self.rows['drawerOpened']['sideDrawerOpen'])
        self.assertFalse(self.rows['drawerEscape']['sideDrawerOpen'])
        self.assertTrue(self.rows['drawerEscape']['expanded'])
        self.assertFalse(self.rows['dashboardEscape']['expanded'])

    def test_hover_starts_when_alert_expires_under_stationary_pointer(self):
        self.assertTrue(self.rows['hoverDuringAlert']['hoverPointer'])
        self.assertFalse(self.rows['hoverDuringAlert']['hoverActive'])
        self.assertEqual(self.rows['hoverAfterAlert']['mode'], 'expanded')
        self.assertTrue(self.rows['hoverAfterAlert']['hoverActive'])

    def test_alert_interrupts_media_hover_and_requires_fresh_dwell(self):
        self.assertEqual(self.rows['inlineOsdDuringHover']['mode'], 'expanded')
        self.assertTrue(self.rows['inlineOsdDuringHover']['inlineOsdActive'])
        self.assertTrue(self.rows['inlineOsdDuringHover']['hoverActive'])
        self.assertEqual(self.rows['hoverInterruptedByAlert']['alertType'], 'notification')
        self.assertFalse(self.rows['hoverInterruptedByAlert']['hoverActive'])
        self.assertEqual(self.rows['hoverAfterInterruptionBeforeDwell']['mode'], 'media')
        self.assertFalse(self.rows['hoverAfterInterruptionBeforeDwell']['hoverActive'])
        self.assertEqual(self.rows['hoverAfterInterruptionDwell']['mode'], 'expanded')
        self.assertTrue(self.rows['hoverAfterInterruptionDwell']['hoverActive'])
        before = self.rows['hoverAfterInterruptionBeforeDwell']
        after = self.rows['hoverAfterInterruptionDwell']
        self.assertTrue(before['hoverDwellRunning'])
        self.assertEqual(before['hoverDwellInterval'], 100)
        self.assertFalse(after['hoverDwellRunning'])
        interrupted = self.rows['hoverInterruptedByAlert']
        self.assertFalse(interrupted['hoverDwellRunning'], interrupted)
        # Assert the native Timer's interval and the actual arm that fired. Its
        # animation-clock ticks need not match Date.now in an offscreen replay.
        self.assertGreater(before['probeDwellArm'], interrupted['probeDwellArm'])
        self.assertEqual(before['probeDwellFires'], interrupted['probeDwellFires'])
        self.assertEqual(after['probeDwellFires'], before['probeDwellFires'] + 1)
        self.assertEqual(after['probeDwellFiredArm'], before['probeDwellArm'])

    def test_paused_player_without_title_remains_accessible(self):
        self.assertEqual(self.rows['pausedUntitledMedia']['mode'], 'media')
        self.assertEqual(self.rows['pausedUntitledMedia']['panelWidth'], 232)

    def test_media_position_updates_only_while_expanded(self):
        self.assertGreater(self.rows['pinnedMediaProgressTick']['positionTickCount'],
                           self.rows['hoverPinnedByClick']['positionTickCount'])
        self.assertEqual(self.rows['unpinnedMediaNoTicks']['positionTickCount'],
                         self.rows['hoverDismissedInPlace']['positionTickCount'])

    def test_drawer_uses_overlay_at_1080px(self):
        row = self.rows['drawer1080Viewport']
        self.assertEqual(row['contentWidth'], 1040)
        self.assertTrue(row['drawerOverlay'])
        self.assertEqual(row['drawerWidth'], row['dashboardCardWidth'])
        self.assertGreaterEqual(row['drawerX'], 0)
        self.assertLessEqual(row['drawerX'] + row['drawerWidth'], 1080)

    def test_responsive_dashboard_geometry_at_narrow_viewports(self):
        self.assertLessEqual(self.rows["narrowOpenPeakBottom"]["bottom"], 536)
        for name, screen_width, width, height, overlay in (
                ('drawer1280Viewport', 1280, 1040, 552, True),
                ('drawer960Viewport', 960, 922, 552, True),
                ('drawer768Viewport', 768, 730, 552, True),
                ('drawer640Viewport', 640, 602, 552, True),
                ('drawer640x360Viewport', 640, 602, 344, True)):
            row = self.rows[name]
            self.assertEqual((row['dashboardCardWidth'], row['dashboardCardHeight']), (width, height), row)
            self.assertEqual(row['drawerOverlay'], overlay, row)
            self.assertGreaterEqual(row['drawerX'], 0, row)
            self.assertLessEqual(row['drawerX'] + row['drawerWidth'], screen_width, row)
            self.assertGreaterEqual(row['panelY'], 0, row)
            self.assertLessEqual(row['panelY'] + row['panelHeight'],
                                 360 if name == 'drawer640x360Viewport' else 1080, row)

        normal = self.rows['drawer1280Viewport']
        self.assertEqual(normal['homeLayoutColumns'], 3, normal)
        self.assertEqual(normal['tabScrollInteractive'], normal['tabContentHeight'] > normal['tabViewportHeight'], normal)
        narrow = self.rows['drawer768Viewport']
        self.assertEqual(narrow['homeLayoutColumns'], 2, narrow)
        self.assertGreater(narrow['homeContentHeight'], normal['homeContentHeight'], narrow)
        self.assertLessEqual(narrow['tabContentWidth'], narrow['contentWidth'], narrow)
        self.assertGreater(narrow['tabContentHeight'], narrow['tabViewportHeight'], narrow)
        self.assertTrue(narrow['tabScrollInteractive'], narrow)

    def test_home_content_unloads_when_dashboard_closes(self):
        self.assertTrue(self.rows['opened']['homeLoaded'])
        self.assertTrue(self.rows['closing45']['homeLoaded'])
        self.assertFalse(self.rows['closedSettled']['homeLoaded'])
        self.assertTrue(self.rows['reopened']['homeLoaded'])
        self.assertFalse(self.rows['mediaReturn']['homeLoaded'])

    def test_inactive_side_drawers_are_unloaded_after_close_animation(self):
        self.assertFalse(self.rows['opened']['wifiLoaded'])
        self.assertFalse(self.rows['opened']['bluetoothLoaded'])
        self.assertTrue(self.rows['drawerOpened']['wifiLoaded'])
        self.assertFalse(self.rows['drawerOpened']['bluetoothLoaded'])
        self.assertFalse(self.rows['bluetoothDrawerOpened']['wifiLoaded'])
        self.assertTrue(self.rows['bluetoothDrawerOpened']['bluetoothLoaded'])
        self.assertTrue(self.rows['wifiDrawerRestored']['wifiLoaded'])
        self.assertFalse(self.rows['wifiDrawerRestored']['bluetoothLoaded'])
        self.assertTrue(self.rows['drawerEscape']['wifiLoaded'])
        self.assertFalse(self.rows['dashboardEscape']['sideDrawerOpen'])
        self.assertFalse(self.rows['drawerUnloadedAfterClose']['wifiLoaded'])

    def test_osd_amplification_retains_value_but_clamps_visual_fill(self):
        amplified = self.rows['osdVolume125']
        self.assertEqual(amplified['osdType'], 'volume')
        self.assertEqual(amplified['osdValue'], 1.25)
        self.assertEqual(amplified['osdFillValue'], 1)
        self.assertEqual(amplified['osdReadout'], '125%')
        self.assertEqual(amplified['osdRingProgress'], 1)
        self.assertEqual(self.rows['osdVolume150']['osdValue'], 1.5)
        self.assertEqual(self.rows['osdVolume150']['osdFillValue'], 1)
        self.assertEqual(self.rows['osdBrightnessOverflow']['osdType'], 'brightness')
        self.assertEqual(self.rows['osdBrightnessOverflow']['osdValue'], 1)
        self.assertEqual(self.rows['osdBrightnessOverflow']['osdFillValue'], 1)
        self.assertEqual(self.rows['osdBrightnessOverflow']['osdReadout'], '100%')
        self.assertEqual(self.rows['osdInvalid']['osdValue'], 0)
        self.assertEqual(self.rows['osdInvalid']['osdFillValue'], 0)

    def test_muting_output_is_distinct_from_zero_and_other_devices(self):
        self.assertEqual(self.rows['outputMuted']['osdReadout'], 'Muted')
        self.assertEqual(self.rows['outputMuted']['osdFillValue'], 0)
        self.assertEqual(self.rows['brightnessWhileMuted']['osdReadout'], '0%')
        self.assertEqual(self.rows['micWhileMuted']['osdReadout'], 'On')
        self.assertEqual(self.rows['outputZero']['osdReadout'], '0%')
        self.assertTrue(self.rows['inlineMuted']['inlineOsdActive'])
        self.assertEqual(self.rows['inlineMuted']['osdReadout'], 'Muted')
        self.assertEqual(self.rows['inlineMuted']['mediaDetail'], 'Volume · Muted')

    def test_microphone_osd_label_and_timeout(self):
        muted = self.rows['osdMicMuted']
        self.assertEqual(muted['osdType'], 'microphone')
        self.assertEqual(muted['osdReadout'], 'Muted')
        self.assertEqual(muted['alertTimeout'], 1400)
        self.assertEqual(self.rows['osdMicOn']['osdReadout'], 'On')

    def test_transient_priority_and_lifetimes(self):
        self.assertEqual(self.rows['osdFromMedia']['alertType'], 'volume')
        self.assertEqual(self.rows['osdFromMedia']['alertTimeout'], 2200)
        self.assertEqual(self.rows['notificationReplacesOsd']['alertType'], 'notification')
        self.assertEqual(self.rows['notificationReplacesOsd']['alertTimeout'], 4000)
        self.assertEqual(self.rows['notificationWinsOverOsd']['alertSummary'], 'Before dashboard')
        concurrent = self.rows['bannerWithLatestOsd']
        self.assertEqual(concurrent['alertSummary'], 'Still visible')
        self.assertEqual((concurrent['mode'], concurrent['osdType'], concurrent['osdValue']), ('volume', 'volume', 1.25))

    def test_transient_timers_expire_and_new_notification_restarts_clock(self):
        self.assertEqual(self.rows['notificationRefreshed']['alertSummary'], 'Refreshed notification')
        self.assertEqual(self.rows['notificationRefreshed']['alertTimeout'], 4000)
        self.assertTrue(self.rows['notificationBeforeExpiry']['alertTimerRunning'])
        self.assertEqual(self.rows['notificationBeforeExpiry']['alertType'], 'notification')
        self.assertFalse(self.rows['notificationAfterExpiry']['alertTimerRunning'])
        self.assertEqual(self.rows['notificationAfterExpiry']['alertType'], '')
        self.assertEqual(self.rows['osdClockStart']['alertTimeout'], 2200)
        self.assertTrue(self.rows['osdClockStart']['alertTimerRunning'])
        self.assertFalse(self.rows['osdAfterExpiry']['alertTimerRunning'])
        self.assertEqual(self.rows['osdAfterExpiry']['mode'], 'media')

    def test_notification_actions_do_not_resize_capsule_or_banner(self):
        for key, actions in (('notification88', 0), ('notification120', 1),
                             ('notificationInvalidActions', 0), ('notification88Again', 0)):
            with self.subTest(frame=key):
                row = self.rows[key]
                self.assertEqual(row['panelHeight'], 32)
                self.assertEqual(row['notificationCardHeight'], 104)
                self.assertEqual(row['notificationActionsCount'], actions)
        self.assertEqual(self.rows['notification88Again']['notificationText'], 'Notification 88 again')

    def test_notifications_do_not_resurface_after_modal_close(self):
        for name in ('dashboardClearsAlert', 'notificationWhileDashboard',
                     'notificationWhileClosing', 'dashboardClosedWithoutStaleAlert',
                     'pinnedSuppressesAlerts', 'unpinnedRestoresMedia'):
            with self.subTest(frame=name):
                self.assertEqual(self.rows[name]['alertType'], '', self.rows[name])
                if name == 'pinnedSuppressesAlerts':
                    self.assertTrue(self.rows[name]['inlineOsdActive'])
                else:
                    self.assertFalse(self.rows[name]['alertTimerRunning'], self.rows[name])
        self.assertEqual(self.rows['dashboardClosedWithoutStaleAlert']['mode'], 'media')
        self.assertEqual(self.rows['unpinnedRestoresMedia']['mode'], 'media')

    def test_fullscreen_input_releases_when_dashboard_begins_closing(self):
        self.assertTrue(self.rows['dashboardClearsAlert']['scrimInteractive'])
        self.assertTrue(self.rows['dashboardClosingInput']['dashboardVisible'])
        self.assertFalse(self.rows['dashboardClosingInput']['scrimInteractive'])
        self.assertTrue(self.rows['pinnedSuppressesAlerts']['scrimInteractive'])
        self.assertFalse(self.rows['unpinnedRestoresMedia']['scrimInteractive'])

    def test_media_hover_dwell_grace_and_reentry(self):
        expected = {
            'hoverBeforeDwell': (True, False),
            'hoverAfterDwell': (True, True),
            'hoverDuringGrace': (False, True),
            'hoverReentered': (True, True),
            'hoverAfterGrace': (False, False),
        }
        for name, (pointer, preview) in expected.items():
            with self.subTest(frame=name):
                self.assertEqual(self.rows[name]['hoverPointer'], pointer, self.rows[name])
                self.assertEqual(self.rows[name]['hoverActive'], preview, self.rows[name])
        before, after = self.rows['hoverBeforeDwell'], self.rows['hoverAfterDwell']
        grace, reentry, expired = (self.rows[n] for n in ('hoverDuringGrace', 'hoverReentered', 'hoverAfterGrace'))
        self.assertTrue(before['hoverDwellRunning'])
        self.assertEqual(before['hoverDwellInterval'], 100)
        self.assertFalse(after['hoverDwellRunning'])
        self.assertEqual(after['probeDwellFires'], before['probeDwellFires'] + 1)
        self.assertEqual(after['probeDwellFiredArm'], before['probeDwellArm'])
        self.assertTrue(grace['hoverGraceRunning'])
        self.assertEqual(grace['hoverGraceInterval'], 220)
        self.assertFalse(reentry['hoverGraceRunning'])
        self.assertFalse(expired['hoverGraceRunning'])
        self.assertEqual(reentry['probeGraceFires'], grace['probeGraceFires'])
        self.assertGreater(expired['probeGraceArm'], grace['probeGraceArm'])
        self.assertEqual(expired['probeGraceFires'], reentry['probeGraceFires'] + 1)
        self.assertEqual(expired['probeGraceFiredArm'], expired['probeGraceArm'])

    def test_tab_cycles_hovered_activities_without_opening_a_modal(self):
        expected = {
            'hoverTabSecondFocus': ('activity-expanded', 'OtherFocus'),
            'hoverTabBuild': ('activity-expanded', 'Build'),
            'hoverTabMedia': ('expanded', ''),
            'hoverTabStopwatch': ('activity-expanded', 'Stopwatch'),
            'hoverTabWrap': ('activity-expanded', 'Focus'),
            'hoverBacktabMedia': ('expanded', ''),
            'hoverTabDuringOsd': ('activity-expanded', 'Focus'),
        }
        for frame, (mode, title) in expected.items():
            with self.subTest(frame=frame):
                row = self.rows[frame]
                self.assertEqual((row['mode'], row['activityShown']), (mode, title))
                self.assertEqual((row['panelWidth'], row['panelHeight']), (420, 192 if title in ('Focus', 'OtherFocus') else 160))
                self.assertFalse(row['scrimInteractive'])
        self.assertTrue(self.rows['hoverTabDuringOsd']['inlineOsdActive'])
        outside = self.rows['hoverTabOutside']
        self.assertEqual((outside['mode'], outside['activityShown']), ('activity', 'Focus'))
        self.assertFalse(outside['scrimInteractive'])

    def test_media_pin_outside_dismiss_and_hover_rearms_after_exit(self):
        self.assertEqual(self.rows['hoverSettledBeforePin']['panelHeight'], 160)
        self.assertTrue(self.rows['hoverPinnedByClick']['pinned'], self.rows['hoverSettledBeforePin'])
        self.assertTrue(self.rows['hoverPinnedByClick']['scrimInteractive'])
        self.assertFalse(self.rows['hoverDismissedInPlace']['pinned'])
        self.assertFalse(self.rows['hoverDismissedInPlace']['hoverActive'])
        self.assertFalse(self.rows['hoverDismissedInPlace']['scrimInteractive'])
        self.assertTrue(self.rows['hoverReopenedAfterExit']['hoverActive'])
        self.assertTrue(self.rows['hoverDismissedUnderPointer']['hoverPointer'])
        self.assertFalse(self.rows['hoverDismissedUnderPointer']['hoverActive'])
        self.assertEqual(self.rows['hoverDismissedUnderPointer']['mode'], 'media')
        self.assertTrue(self.rows['hoverRearmedAfterExplicitDismiss']['hoverActive'])

    def test_tab_browses_media_and_focus_even_when_idle(self):
        for frame, mode, title in (
            ('idleFocusOpened', 'activity-expanded', 'Focus timer'),
            ('idleTabMedia', 'activity-expanded', 'Media'),
            ('idleBacktabFocus', 'activity-expanded', 'Focus timer'),
            ('idleFocusDismissed', 'idle', ''),
            ('mediaOnlyTabFocus', 'activity-expanded', 'Focus timer'),
        ):
            with self.subTest(frame=frame):
                row = self.rows[frame]
                self.assertEqual((row['mode'], row['activityShown']), (mode, title))
                self.assertEqual((row['panelWidth'], row['panelHeight']), (138, 32) if mode == 'idle' else (420, 192 if title == 'Focus timer' else 160))
                self.assertFalse(row['scrimInteractive'])
        self.assertEqual(self.rows['rulerReady']['rulerValue'], 25)
        self.assertAlmostEqual(self.rows['rulerReady']['selectionOffset'], 0, delta=1)
        self.assertEqual(self.rows['rulerEdited']['rulerValue'], 45)
        self.assertEqual(self.rows['idleFocusStartRequested']['focusStartMinutes'], 45)


if __name__ == '__main__':
    unittest.main()
