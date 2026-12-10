pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import "material"
import "../island" as Island
import "../island/IslandState.js" as IslandState
import "../services"
import "."

Item {
    id: dashboardWindow
    signal requestSettings()

    required property Item surface
    required property Item shape
    property bool reduceMotion: false
    property var cardDimensions: IslandState.dashboardGeometry(1920, 1080, 7)
    property string currentTab: "Home"
    readonly property var tabItems: [
        { id: "Home", name: qsTr("Home"), icon: "󰋜" },
        { id: "Notifications", name: qsTr("Alerts"), icon: "󰂚" },
        { id: "System", name: qsTr("System"), icon: "󰍹" },
        { id: "Power", name: qsTr("Power"), icon: "󰁹" },
        { id: "Config", name: qsTr("Config"), icon: "󰒓" }
    ]
    property bool expanded: false
    property bool closing: false
    property int pendingNotificationId: 0
    onClosingChanged: {
        if (closing || pendingNotificationId <= 0) return;
        const notificationId = pendingNotificationId;
        pendingNotificationId = 0;
        // Wait for the layer to release exclusive keyboard focus.
        if (!expanded) DesktopControls.notificationActivationRequested(notificationId);
    }
    property real revealProgress: 0
    // Give the Island and dismissal layer two swaps before incubating Home.
    readonly property int homePreparationFrames: 2
    property int openingFrames: 0
    onVisibleChanged: if (!visible) openingFrames = 0
    Connections {
        id: openingFrameUpdates
        enabled: dashboardWindow.expanded && !dashboardWindow.reduceMotion
            && dashboardWindow.openingFrames < dashboardWindow.homePreparationFrames
        target: enabled ? dashboardWindow.Window.window : null
        function onFrameSwapped(): void {
            if (openingFrameUpdates.enabled) dashboardWindow.openingFrames++;
        }
    }
    // Complete a slow cold incubation before the body begins its fade at 0.24.
    readonly property bool homeRevealApproaching: expanded && !reduceMotion && revealProgress >= 0.07
    onHomeRevealApproachingChanged: {
        if (homeRevealApproaching && homeLoader.status === Loader.Loading)
            homeLoader.asynchronous = false;
    }
    readonly property real headerReveal: Math.min(1, revealProgress / 0.70)
    readonly property real bodyReveal: Math.max(0, Math.min(1, (revealProgress - 0.24) / 0.76))
    property real tabEntranceProgress: 1
    NumberAnimation {
        id: tabEntrance
        target: dashboardWindow
        property: "tabEntranceProgress"
        from: 0.84
        to: 1
        duration: 115
        easing.type: Easing.OutCubic
    }
    onReduceMotionChanged: {
        if (reduceMotion) {
            if (expanded) openingFrames = homePreparationFrames;
            tabEntrance.stop();
            tabEntranceProgress = 1;
        }
    }
    property string activeSideDrawer: ""
    property string renderedSideDrawer: ""
    property Item drawerReturnFocus: null
    onCurrentTabChanged: {
        drawerReturnFocus = null;
        activeSideDrawer = "";
        tabScroll.contentY = 0;
        if (expanded && !reduceMotion) tabEntrance.restart();
    }
    onActiveSideDrawerChanged: {
        if (activeSideDrawer.length > 0) renderedSideDrawer = activeSideDrawer;
        Qt.callLater(syncDrawerFocus);
    }

    function syncDrawerFocus(): void {
        if (sideDrawerOpen) {
            if (connectivityLoader.item) connectivityLoader.item.focusPage();
            else sideDrawerContainer.forceActiveFocus(Qt.PopupFocusReason);
            return;
        }

        const previousFocus = drawerReturnFocus;
        drawerReturnFocus = null;
        if (expanded && previousFocus
            && previousFocus.visible && previousFocus.enabled) {
            previousFocus.forceActiveFocus(Qt.OtherFocusReason);
        }
    }
    readonly property bool sideDrawerOpen: expanded && activeSideDrawer.length > 0
    readonly property bool drawerOverlay: !cardDimensions.sideBySide
    readonly property real drawerProgress: drawerSpring.position.x
    readonly property real drawerOffsetDistance: drawerOverlay ? 0 : Math.min(156, cardDimensions.drawerWidth * 0.52)
    readonly property real drawerOffset: drawerOffsetDistance * drawerProgress
    Island.IslandSpring {
        id: drawerSpring
        target: Qt.vector3d(dashboardWindow.sideDrawerOpen ? 1 : 0, 0, 0)
        contracting: !dashboardWindow.sideDrawerOpen
        reduceMotion: dashboardWindow.reduceMotion
        epsilon: 0.001
    }
    readonly property real activeContentHeight: {
        var loaded = currentTab === "Home" ? homeLoader.item
            : currentTab === "Power" ? powerLoader.item
            : currentTab === "System" ? systemLoader.item
            : currentTab === "Notifications" ? notificationLoader.item : configLoader.item;
        return loaded ? Math.max(0, loaded.implicitHeight) : 370;
    }
    readonly property bool connectivityLoaded: connectivityLoader.item !== null
    readonly property bool wifiLoaded: connectivityLoader.item ? connectivityLoader.item.wifiLoaded : false
    readonly property bool bluetoothLoaded: connectivityLoader.item ? connectivityLoader.item.bluetoothLoaded : false
    visible: expanded || closing
    focus: expanded
    onExpandedChanged: {
        if (!expanded) return;
        if (reduceMotion) openingFrames = homePreparationFrames;
        Qt.callLater(() => {
            if (dashboardWindow.expanded) dashboardWindow.forceActiveFocus();
        });
    }

    Keys.onEscapePressed: (event) => {
        handleEscape();
        event.accepted = true;
    }

    // TextInput can consume Escape before it reaches the parent Keys handler.
    Shortcut {
        sequence: "Escape"
        enabled: dashboardWindow.expanded
        context: Qt.WindowShortcut
        onActivated: dashboardWindow.handleEscape()
    }

    function toggleSideDrawer(type: string): void {
        var drawer = IslandState.normalizeSideDrawer(type);
        if (!drawer) {
            console.warn("Ignoring unknown side drawer: " + type);
            return;
        }
        if (!sideDrawerOpen) drawerReturnFocus = dashboardWindow.Window.window?.activeFocusItem ?? null;
        activeSideDrawer = activeSideDrawer === drawer ? "" : drawer;
    }

    function selectSideDrawer(type: string): void {
        var drawer = IslandState.normalizeSideDrawer(type);
        if (!drawer) return;
        activeSideDrawer = drawer;
        renderedSideDrawer = drawer;
    }

    function toggle(tab): void {
        var target = IslandState.normalizeDashboardTab(tab || "Home");
        if (typeof tab === "string" && tab.length > 0 && tab !== target)
            console.warn("Unknown Dashboard tab '" + tab + "'; opening Home");
        if (expanded && currentTab === target) {
            dismiss();
        } else {
            currentTab = target;
            expanded = true;
            closing = false;
        }
    }

    function dismiss(): void {
        if (!expanded) return;
        closing = true;
        activeSideDrawer = "";
        expanded = false;
    }

    function handleEscape(): void {
        if (sideDrawerOpen) {
            if (connectivityLoader.item && typeof connectivityLoader.item.handleEscape === "function" && connectivityLoader.item.handleEscape()) return;
            activeSideDrawer = "";
        } else dismiss();
    }

    function containsDrawer(x: real, y: real): bool {
        return sideDrawerOpen && sideDrawerContainer.visible && x >= sideDrawerContainer.x
            && x <= sideDrawerContainer.x + sideDrawerContainer.width
            && y >= sideDrawerContainer.y
            && y <= sideDrawerContainer.y + sideDrawerContainer.height;
    }

    // Same geometry as the Island; only the contents are owned here.
    Item {
        id: morphContainer
        x: dashboardWindow.surface.x + dashboardWindow.shape.a
        y: dashboardWindow.surface.y
        width: dashboardWindow.shape.pillWidth
        height: dashboardWindow.shape.pillHeight
        clip: true

        MouseArea {
            anchors.fill: parent
            enabled: dashboardWindow.expanded
            onClicked: {}
        }

        // Dashboard Content Layout
        Item {
            id: cardContent
            anchors.horizontalCenter: parent.horizontalCenter
            width: dashboardWindow.cardDimensions.width
            height: dashboardWindow.cardDimensions.height
            visible: dashboardWindow.revealProgress > 0
            enabled: dashboardWindow.expanded && dashboardWindow.revealProgress > 0.9
                && !(dashboardWindow.sideDrawerOpen && dashboardWindow.drawerOverlay)

            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: Tokens.spaceMd + 1
                anchors.bottomMargin: Tokens.spaceMd
                anchors.leftMargin: Tokens.spaceLg
                anchors.rightMargin: Tokens.spaceLg
                spacing: Tokens.spaceMd

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    opacity: dashboardWindow.headerReveal
                    transform: Translate { y: -8 * (1 - dashboardWindow.headerReveal) }

                    SegmentedTabs {
                        Layout.fillWidth: true
                        tabs: dashboardWindow.tabItems
                        currentTab: dashboardWindow.currentTab
                        showLabels: dashboardWindow.cardDimensions.width >= 680
                        reduceMotion: dashboardWindow.reduceMotion
                        onRequested: tab => dashboardWindow.currentTab = tab
                    }

                    Island.IslandButton {
                        id: closeDashboardButton
                        themeColors: Tokens
                        text: qsTr("Close Control Center")
                        glyph: "󰅖"
                        onClicked: dashboardWindow.dismiss()
                    }
                }

                // Tab View Body with Lazy Loading
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Item {
                        id: tabStage
                        anchors.fill: parent
                        clip: true
                        opacity: (dashboardWindow.reduceMotion ? 1 : dashboardWindow.tabEntranceProgress)
                            * dashboardWindow.bodyReveal
                        enabled: opacity >= 0.8
                        transform: Translate {
                            y: -14 * (1 - dashboardWindow.bodyReveal)
                                + (dashboardWindow.reduceMotion ? 0 : 4) * (1 - dashboardWindow.tabEntranceProgress)
                        }

                        Flickable {
                            id: tabScroll
                            anchors.fill: parent
                            clip: true
                            contentWidth: width
                            readonly property bool childScrolls: dashboardWindow.currentTab === "Home"
                                || dashboardWindow.currentTab === "Notifications"
                            contentHeight: childScrolls ? height : Math.max(height, dashboardWindow.activeContentHeight)
                            boundsBehavior: Flickable.StopAtBounds
                            flickableDirection: Flickable.VerticalFlick
                            interactive: !childScrolls && contentHeight > height
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            Item {
                                id: tabContent
                                width: tabScroll.width
                                height: tabScroll.contentHeight

                                Loader {
                                    id: homeLoader
                                    asynchronous: true
                                    onActiveChanged: if (!active) asynchronous = true
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "Home"
                                        && (dashboardWindow.reduceMotion
                                            || dashboardWindow.openingFrames >= dashboardWindow.homePreparationFrames)
                                    sourceComponent: Home {
                                        onRequestSideDrawer: (type) => dashboardWindow.toggleSideDrawer(type)
                                        onRequestTab: (tab) => dashboardWindow.currentTab = tab
                                    }
                                }

                                Loader {
                                    id: systemLoader
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "System"
                                    sourceComponent: System {}
                                }

                                Loader {
                                    id: powerLoader
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "Power"
                                    source: "Power.qml"
                                }

                                Loader {
                                    id: notificationLoader
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "Notifications"
                                    sourceComponent: NotificationCenter {
                                        onOpenRequested: (notificationId) => {
                                            dashboardWindow.pendingNotificationId = notificationId;
                                            dashboardWindow.dismiss();
                                        }
                                    }
                                }

                                Loader {
                                    id: configLoader
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "Config"
                                    sourceComponent: Config {
                                        onRequestSettings: dashboardWindow.requestSettings()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Narrow screens use the drawer as an in-card page; wide screens show a sidecar.
    FocusScope {
        id: sideDrawerContainer
        anchors.top: morphContainer.top
        x: morphContainer.x + (dashboardWindow.drawerOverlay
            ? 24 * (1 - dashboardWindow.drawerProgress)
            : morphContainer.width + 12 * dashboardWindow.drawerProgress)
        width: dashboardWindow.drawerOverlay ? dashboardWindow.cardDimensions.width
            : dashboardWindow.cardDimensions.drawerWidth
        height: dashboardWindow.renderedSideDrawer === "night-light" && !dashboardWindow.drawerOverlay && desktopControlLoader.item
            ? Math.min(morphContainer.height, desktopControlLoader.item.implicitHeight) : morphContainer.height
        clip: true
        visible: dashboardWindow.sideDrawerOpen || drawerSpring.running
        enabled: dashboardWindow.sideDrawerOpen
        opacity: Math.max(0, Math.min(1, dashboardWindow.drawerProgress)) * dashboardWindow.bodyReveal

        // Absorb inner clicks
        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        Item {
            width: parent.width
            height: dashboardWindow.renderedSideDrawer === "night-light" ? parent.height : dashboardWindow.cardDimensions.height

            Loader {
                anchors.fill: parent
                active: sideDrawerContainer.visible && dashboardWindow.renderedSideDrawer === "audio"
                sourceComponent: AudioDrawer {
                    onCloseRequested: dashboardWindow.activeSideDrawer = ""
                }
            }

            Loader {
                id: desktopControlLoader
                anchors.fill: parent
                active: sideDrawerContainer.visible
                    && (dashboardWindow.renderedSideDrawer === "dnd" || dashboardWindow.renderedSideDrawer === "night-light")
                sourceComponent: DesktopControlDrawer {
                    nightLight: dashboardWindow.renderedSideDrawer === "night-light"
                    onCloseRequested: dashboardWindow.activeSideDrawer = ""
                }
            }

            Loader {
                id: connectivityLoader
                anchors.fill: parent
                active: sideDrawerContainer.visible
                    && ["wifi", "bluetooth", "hotspot"].includes(dashboardWindow.renderedSideDrawer)
                sourceComponent: ConnectivityCenter {
                    currentPage: dashboardWindow.renderedSideDrawer
                    drawerOpen: dashboardWindow.sideDrawerOpen
                    onPageSelected: (page) => dashboardWindow.selectSideDrawer(page)
                    onCloseRequested: dashboardWindow.activeSideDrawer = ""
                }
            }
        }
    }
}
