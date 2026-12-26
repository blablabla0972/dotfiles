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
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Dashboard")
    signal requestSettings()
    signal requestRecording()
    signal requestPowerMenu()

    property var shellPresentation: null
    property var dragSession: null
    property bool dragEnabled: false
    property var notificationController: null
    property var previewRequest: null
    readonly property var preferences: shellPresentation?.preferences ?? null
    readonly property bool allowHomeLayout: shellPresentation?.allowHomeLayout !== false
    readonly property var homeLayout: allowHomeLayout ? (editor.item?.draft ?? preferences?.values?.dashboardLayout ?? null) : null
    readonly property string trayOwner: "tray:" + (Window.window?.screen?.name ?? "")
    readonly property bool childWindowOpen: extraDrawer.item?.childWindowOpen === true
    readonly property bool trayOpen: sideDrawerOpen && activeSideDrawer === "file-tray"
    onTrayOpenChanged: {
        if (trayOpen) shellPresentation?.acquireHold(trayOwner, "trayEdit");
        else shellPresentation?.releaseOwner(trayOwner);
    }
    Component.onDestruction: shellPresentation?.releaseOwner(trayOwner)
    function openReply(notificationId: int, generation: int): void {
        if (!expanded || currentTab !== "Notifications") return;
        notificationLoader.item?.openReply(notificationId, generation);
    }

    function previewFiles(rows, index): void {
        if (!expanded || !rows?.length || !rows[index]) return;
        previewRequest = { rows, index, back: activeSideDrawer };
        activeSideDrawer = "";
    }
    function leavePreview(): void {
        const back = previewRequest?.back;
        previewRequest = null;
        if (expanded && back) selectSideDrawer(back);
    }
    onSideDrawerOpenChanged: if (sideDrawerOpen) previewRequest = null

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
        if (closing) previewRequest = null;
        if (closing || pendingNotificationId <= 0) return;
        const notificationId = pendingNotificationId;
        pendingNotificationId = 0;
        // Wait for the layer to release exclusive keyboard focus.
        if (!expanded) DesktopControls.notificationActivationRequested(notificationId);
    }
    property real revealProgress: 0
    // Give the Island two swaps before incubating Home.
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
    // Both directions follow the same rim, even if the spring reverses mid-flight.
    readonly property real islandOpacity: 1 - smoothReveal(0, 0.21)
    readonly property real headerReveal: smoothReveal(0.05, 0.33)
    readonly property real bodyReveal: smoothReveal(0.13, 0.81)

    function smoothReveal(start: real, end: real): real {
        const p = Math.max(0, Math.min(1, (revealProgress - start) / (end - start)));
        return p * p * (3 - 2 * p);
    }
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
        previewRequest = null;
        drawerReturnFocus = null;
        activeSideDrawer = "";
        tabScroll.contentY = 0;
        // Keep the current entrance moving when tabs change again mid-flight.
        if (expanded && !reduceMotion && !tabEntrance.running) tabEntrance.restart();
    }
    onActiveSideDrawerChanged: {
        if (activeSideDrawer.length > 0) renderedSideDrawer = activeSideDrawer;
        Qt.callLater(syncDrawerFocus);
    }

    function syncDrawerFocus(): void {
        if (sideDrawerOpen) {
            if (editor.item) editor.item.forceActiveFocus(Qt.PopupFocusReason);
            else if (activeSideDrawer === "audio" && audioLoader.item) audioLoader.item.initialFocus();
            else if (["dnd", "night-light"].includes(activeSideDrawer) && desktopControlLoader.item)
                desktopControlLoader.item.initialFocus();
            else if (extraDrawer.item?.initialFocus) extraDrawer.item.initialFocus();
            else if (extraDrawer.item) extraDrawer.item.forceActiveFocus(Qt.PopupFocusReason);
            else if (connectivityLoader.item) connectivityLoader.item.focusPage();
            else sideDrawerContainer.forceActiveFocus(Qt.PopupFocusReason);
            return;
        }

        if (previewRequest) return;
        const previousFocus = drawerReturnFocus;
        drawerReturnFocus = null;
        if (expanded && previousFocus?.visible && previousFocus.enabled)
            previousFocus.forceActiveFocus(Qt.OtherFocusReason);
    }
    readonly property bool sideDrawerOpen: expanded && activeSideDrawer.length > 0
    readonly property bool drawerOverlay: !cardDimensions.sideBySide
    readonly property real drawerProgress: drawerSpring.position.x
    readonly property real drawerOffsetDistance: drawerOverlay ? 0 : Math.min(156, cardDimensions.drawerWidth * 0.52)
    readonly property real drawerOffset: drawerOffsetDistance * drawerProgress
    Island.IslandSpring {
        id: drawerSpring
        target: Qt.vector3d(dashboardWindow.sideDrawerOpen ? 1 : 0, 0, 0)
        openingFrequency: 25
        dampingRatio: contracting ? 0.96 : 0.81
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
        enabled: dashboardWindow.expanded && !dashboardWindow.childWindowOpen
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
        if (!sideDrawerOpen && !drawerReturnFocus)
            drawerReturnFocus = dashboardWindow.Window.window?.activeFocusItem ?? null;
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
        if (childWindowOpen) return;
        if (previewRequest) { leavePreview(); return; }
        if (currentTab === "Notifications" && notificationController?.editor) {
            notificationController.cancelReply();
            return;
        }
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

    // Reveal a fixed-size header from the middle of the expanding capsule.
    Item {
        id: morphContainer
        enabled: !dashboardWindow.previewRequest
        opacity: dashboardWindow.previewRequest ? 0 : 1
        // Media, activity and OSD resizes must not lay out a hidden dashboard.
        x: visible ? dashboardWindow.surface.x + dashboardWindow.shape.a : 0
        y: visible ? dashboardWindow.surface.y : 0
        width: visible ? dashboardWindow.shape.pillWidth : dashboardWindow.cardDimensions.width
        height: visible ? dashboardWindow.shape.pillHeight : dashboardWindow.cardDimensions.height
        clip: true

        MouseArea {
            anchors.fill: parent
            enabled: dashboardWindow.expanded
            onClicked: {}
        }

        Item {
            id: header
            x: (parent.width - width) / 2
            y: Tokens.spaceMd + 1 + 5 * (1 - dashboardWindow.headerReveal)
            width: Math.max(0, Math.min(headerRow.width, parent.width - 2 * Tokens.spaceLg))
            readonly property real inset: (headerRow.width - width) / 2
            height: headerRow.implicitHeight
            clip: width < headerRow.width
            opacity: dashboardWindow.headerReveal
            visible: opacity > 0
            enabled: dashboardWindow.expanded && opacity === 1 && width >= headerRow.width - 1
                && !(dashboardWindow.sideDrawerOpen && dashboardWindow.drawerOverlay)

            RowLayout {
                id: headerRow
                x: -header.inset
                width: Math.max(1, dashboardWindow.cardDimensions.width - 2 * Tokens.spaceLg)
                spacing: Tokens.spaceSm
                SegmentedTabs {
                    Layout.fillWidth: true
                    exposedLeft: header.inset
                    exposedWidth: header.width
                    tabs: dashboardWindow.tabItems
                    currentTab: dashboardWindow.currentTab
                    showLabels: width >= 520
                    reduceMotion: dashboardWindow.reduceMotion
                    onRequested: tab => dashboardWindow.currentTab = tab
                }

                Island.IslandButton {
                    visible: dashboardWindow.currentTab === "Home" && FileTray.trayEnabled
                    themeColors: Tokens
                    text: qsTr("File Tray")
                    glyph: "󰉋"
                    onClicked: dashboardWindow.toggleSideDrawer("file-tray")
                }
                Island.IslandButton {
                    objectName: "captureResultsButton"
                    visible: dashboardWindow.currentTab === "Home" && CaptureResults.items.length > 0
                    themeColors: Tokens
                    text: qsTr("Capture results")
                    glyph: "󰄀"
                    onClicked: dashboardWindow.toggleSideDrawer("capture-results")
                }
                Island.IslandButton {
                    objectName: "editHome"
                    visible: dashboardWindow.currentTab === "Home" && dashboardWindow.allowHomeLayout
                    enabled: !!dashboardWindow.preferences?.editable || editor.active
                    themeColors: Tokens
                    text: qsTr("Edit Home")
                    glyph: "󰏫"
                    onClicked: dashboardWindow.toggleSideDrawer("edit-home")
                }
                Island.IslandButton {
                    objectName: "openPowerMenuButton"
                    themeColors: Tokens
                    text: qsTr("Power menu")
                    glyph: "󰐥"
                    onClicked: dashboardWindow.requestPowerMenu()
                }
                Island.IslandButton {
                    id: closeDashboardButton
                    opacity: Math.max(0, 1 - 3 * header.inset / Math.max(1, width))
                    themeColors: Tokens
                    text: qsTr("Close Control Center")
                    glyph: "󰅖"
                    onClicked: dashboardWindow.dismiss()
                }
            }
        }

        Item {
            id: cardContent
            anchors.horizontalCenter: parent.horizontalCenter
            width: dashboardWindow.cardDimensions.width
            height: dashboardWindow.cardDimensions.height
            visible: dashboardWindow.bodyReveal > 0
            enabled: !editor.active && dashboardWindow.expanded && dashboardWindow.revealProgress > 0.95
                && morphContainer.width >= width - 2
                && !(dashboardWindow.sideDrawerOpen && dashboardWindow.drawerOverlay)

            Item {
                id: bodyBounds
                anchors.fill: parent
                anchors.topMargin: Tokens.spaceMd * 2 + 1 + header.height
                anchors.bottomMargin: Tokens.spaceMd
                anchors.leftMargin: Tokens.spaceLg
                anchors.rightMargin: Tokens.spaceLg
                // Keep the lower strip of the glass clear as it opens.
                Item {
                    id: bodyViewport
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.max(0, Math.min(parent.width, morphContainer.width - 2 * Tokens.spaceLg))
                    height: Math.max(0, Math.min(parent.height, morphContainer.height - parent.y - Tokens.spaceMd))
                    clip: width < parent.width || height < parent.height

                    Item {
                        id: tabStage
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: bodyBounds.width
                        height: bodyBounds.height
                        readonly property real reveal: Math.min(dashboardWindow.bodyReveal,
                            dashboardWindow.currentTab === "Home" ? homeLoader.presence : 1)
                        opacity: (dashboardWindow.reduceMotion ? 1 : dashboardWindow.tabEntranceProgress)
                            * reveal
                        enabled: opacity >= 0.8
                        transform: Translate {
                            y: -14 * (1 - tabStage.reveal)
                                + (dashboardWindow.reduceMotion ? 0 : 4) * (1 - dashboardWindow.tabEntranceProgress)
                        }

                        Connections {
                            target: dashboardWindow.Window.window
                            function onActiveFocusItemChanged(): void { focusReveal.reveal(); }
                        }

                        Connections {
                            id: focusReveal
                            target: tabScroll
                            // Wait for responsive layouts to position the focused item.
                            function onHeightChanged(): void { Qt.callLater(focusReveal.reveal); }
                            function onWidthChanged(): void { Qt.callLater(focusReveal.reveal); }
                            function onContentHeightChanged(): void { Qt.callLater(focusReveal.reveal); }
                            function reveal(): void {
                                if (!tabScroll.interactive) return;
                                const item = dashboardWindow.Window.window?.activeFocusItem;
                                for (let ancestor = item; ancestor; ancestor = ancestor.parent) {
                                    if (ancestor !== tabContent) continue;
                                    const top = item.mapToItem(tabContent, 0, 0).y;
                                    const bottom = top + item.height;
                                    if (top < tabScroll.contentY)
                                        tabScroll.contentY = Math.max(0, top - Tokens.spaceXs);
                                    else if (bottom > tabScroll.contentY + tabScroll.height)
                                        tabScroll.contentY = Math.min(Math.max(0, tabScroll.contentHeight - tabScroll.height),
                                            bottom - tabScroll.height + Tokens.spaceXs);
                                    return;
                                }
                            }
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
                                    visible: status === Loader.Ready
                                    // Cold loads may finish partway through the spring.
                                    property real presence: status === Loader.Ready ? 1 : 0
                                    Behavior on presence {
                                        id: homeFade
                                        enabled: homeFade.targetValue === 1
                                            && !dashboardWindow.reduceMotion && dashboardWindow.revealProgress < 1
                                        NumberAnimation { duration: 95; easing.type: Easing.OutQuad }
                                    }
                                    anchors.fill: parent
                                    active: dashboardWindow.visible && dashboardWindow.currentTab === "Home"
                                        && (dashboardWindow.reduceMotion
                                            || dashboardWindow.openingFrames >= dashboardWindow.homePreparationFrames)
                                    sourceComponent: Home {
                                        layout: dashboardWindow.homeLayout
                                        revealProgress: Math.min(dashboardWindow.revealProgress, homeLoader.presence)
                                        exposedWidth: bodyViewport.width
                                        onRequestSideDrawer: (type) => dashboardWindow.toggleSideDrawer(type)
                                        onRequestRecording: dashboardWindow.requestRecording()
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
                                        notificationController: dashboardWindow.notificationController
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

    Loader {
        id: look
        x: morphContainer.x
        y: morphContainer.y
        width: morphContainer.width
        height: morphContainer.height
        clip: true
        focus: active
        active: dashboardWindow.expanded && !!dashboardWindow.previewRequest
        source: active ? "../overlays/QuickLook.qml" : ""
        onLoaded: {
            item.exclusions = Qt.binding(() => FileTray.exclusions);
            item.canOpen = Qt.binding(() => !FileTray.busy);
            item.openRequested.connect(row => FileTray.openReference(row));
            item.active = Qt.binding(() => look.active);
            item.closed.connect(dashboardWindow.leavePreview);
            const selection = dashboardWindow.previewRequest;
            item.setSelection(selection.rows, selection.index);
            item.forceActiveFocus(Qt.PopupFocusReason);
        }
    }

    // Narrow screens use the drawer as an in-card page; wide screens show a sidecar.
    FocusScope {
        id: sideDrawerContainer
        anchors.top: morphContainer.top
        x: !visible ? 0 : morphContainer.x + (dashboardWindow.drawerOverlay
            ? 24 * (1 - dashboardWindow.drawerProgress)
            : morphContainer.width + 12 * dashboardWindow.drawerProgress)
        width: dashboardWindow.drawerOverlay ? dashboardWindow.cardDimensions.width
            : dashboardWindow.cardDimensions.drawerWidth
        height: !visible ? 0 : dashboardWindow.renderedSideDrawer === "night-light" && !dashboardWindow.drawerOverlay && desktopControlLoader.item
            ? Math.min(morphContainer.height, desktopControlLoader.item.implicitHeight) : morphContainer.height
        clip: true
        visible: dashboardWindow.sideDrawerOpen || drawerSpring.running
        enabled: dashboardWindow.sideDrawerOpen
        opacity: visible ? Math.max(0, Math.min(1, dashboardWindow.drawerProgress)) * dashboardWindow.bodyReveal : 0

        Keys.onPressed: event => {
            if (!["audio", "dnd", "night-light", "media-queue"].includes(dashboardWindow.activeSideDrawer)
                    || ![Qt.Key_Tab, Qt.Key_Backtab].includes(event.key)
                    || (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) return;
            const forward = event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier);
            const source = dashboardWindow.Window.window?.activeFocusItem;
            if (!source) return;
            const first = source.nextItemInFocusChain(forward);
            let item = first;
            while (item) {
                let ancestor = item;
                while (ancestor && ancestor !== sideDrawerContainer) ancestor = ancestor.parent;
                if (ancestor === sideDrawerContainer) {
                    item.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
                    break;
                }
                item = item.nextItemInFocusChain(forward);
                if (item === first) break;
            }
            event.accepted = true;
        }

        // Absorb inner clicks
        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        Item {
            width: parent.width
            height: dashboardWindow.renderedSideDrawer === "night-light" ? parent.height : dashboardWindow.cardDimensions.height

            Loader {
                id: audioLoader
                anchors.fill: parent
                active: sideDrawerContainer.visible && dashboardWindow.renderedSideDrawer === "audio"
                sourceComponent: AudioDrawer {
                    onCloseRequested: dashboardWindow.activeSideDrawer = ""
                }
            }

            Loader {
                id: editor
                anchors.fill: parent
                active: dashboardWindow.sideDrawerOpen && dashboardWindow.activeSideDrawer === "edit-home"
                source: active ? "ControlGallery.qml" : ""
                onLoaded: {
                    item.preferences = dashboardWindow.preferences;
                    item.closeRequested.connect(() => dashboardWindow.activeSideDrawer = "");
                    item.begin();
                }
            }

            Loader {
                id: extraDrawer
                anchors.fill: parent
                readonly property string drawer: dashboardWindow.activeSideDrawer
                readonly property var paths: ({
                    "file-tray": "FileTrayDrawer.qml", "awake": "AwakeDrawer.qml",
                    "capture-results": "../overlays/CaptureResult.qml", "media-queue": "MediaQueueDrawer.qml"
                })
                active: dashboardWindow.sideDrawerOpen && !!paths[drawer]
                source: active ? paths[drawer] : ""
                onLoaded: {
                    if (drawer === "file-tray") {
                        item.dragSession = dashboardWindow.dragSession;
                        item.dragEnabled = dashboardWindow.dragEnabled;
                    }
                    if (drawer === "capture-results" || drawer === "media-queue")
                        item.active = Qt.binding(function() { return extraDrawer.active && extraDrawer.item === this; });
                    if (drawer === "file-tray" || drawer === "capture-results")
                        item.previewRequested.connect(dashboardWindow.previewFiles);
                    item.closeRequested.connect(() => dashboardWindow.activeSideDrawer = "");
                    Qt.callLater(dashboardWindow.syncDrawerFocus);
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
