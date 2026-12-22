pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import "../services"
import "../theme"
import "Registry.js" as Registry

FloatingWindow {
    id: root
    title: qsTr("Rice Settings")
    visible: false
    color: Qt.alpha(Tokens.scrim, Tokens.dark ? 0.92 : 0.84)
    implicitWidth: Math.min(1200, screen ? Math.max(1, screen.width - 32) : 1200)
    implicitHeight: Math.min(780, screen ? Math.max(1, screen.height - 32) : 780)
    minimumSize: Qt.size(Math.min(560, implicitWidth), Math.min(420, implicitHeight))

    property string route: ""
    property int generation: 0
    property var history: []
    property var restore: null
    property Item beforeSearch: null
    property string routeMessage: ""
    property bool categories: false
    property var launcherState: null
    property ShellPresentation shellPresentation: null
    property SettingsPreferences preferences: null
    property WindowLayoutStore layoutState: null
    readonly property bool reducedMotion: !!preferences?.reduceMotion
    readonly property bool compact: !!preferences?.compactRows
    readonly property int sidebarWidth: 240
    // Match Pentad's 720px breakpoint before switching to the compact category view.
    readonly property bool wide: contentItem.width >= 720
    readonly property int pageGutter: wide ? Tokens.spaceXl : Tokens.spaceLg
    readonly property int pageLimit: 820
    readonly property real contentMargin: Math.max(pageGutter,
        (contentItem.width - (wide ? sidebarWidth + 1 : 0) - pageLimit) / 2)
    readonly property var page: Registry.pageFor(route || "appearance")
    readonly property bool showingResults: Registry.normalize(searchField.text).length > 0
    readonly property var matchingRoutes: showingResults ? Registry.search(searchField.text) : []
    readonly property color ink: Registry.readable(Tokens.text_primary, Tokens.background, 4.5)
    readonly property color subdued: Registry.readable(Tokens.text_secondary, Tokens.cardFill, 4.5)
    readonly property color divider: Tokens.panelLine
    readonly property color sidebar: Tokens.dark ? Tokens.cardFill : Tokens.surface_low

    signal dismissed()
    signal openWallpaper()

    onVisibleChanged: if (!visible) dismissed()

    function open(next: string, requestedScreen): void {
        const mapped = visible;
        if (!mapped && requestedScreen) screen = requestedScreen;
        navigate(Registry.canonicalRoute(next));
        visible = true;
        if (mapped && Hyprland.usingLua) {
            Hyprland.dispatch(`(function()
                local address
                for _, window in ipairs(hl.get_windows()) do
                    if window.pid == ${Quickshell.processId} and window.title == ${JSON.stringify(title)}
                        and window.address:match("^0x%x+$") then
                        if address then return end
                        address = window.address
                    end
                end
                if address then return hl.dsp.focus({window = "address:" .. address}) end
            end)()`);
        } else if (mapped) {
            const clients = Hyprland.toplevels.values.filter(client =>
                client.title === title && client.lastIpcObject.pid === Quickshell.processId);
            if (clients.length === 1 && !clients[0].activated)
                clients[0].wayland?.activate();
        }
    }

    function navigate(next: string, saved): void {
        if (route && route !== next && saved === undefined) {
            const focusItem = searchField.activeFocus || results.activeFocus
                ? beforeSearch : contentItem.Window.window?.activeFocusItem;
            let focus = focusItem;
            while (focus && !focus.objectName) focus = focus.parent;
            history = history.slice(-19).concat([{
                route: route, scroll: view.contentY, focus: focus ? focus.objectName : ""
            }]);
        }
        view.linkedRow = null;
        restore = saved || null;
        searchField.clear();
        routeMessage = "";
        categories = false;
        route = next;
        nav.currentIndex = Registry.pages.indexOf(page);
        generation++;
        scheduleFocus();
    }

    function back(): void {
        if (searchField.text.length) {
            endSearch();
        } else if (history.length) {
            const previous = history[history.length - 1];
            history = history.slice(0, -1);
            navigate(previous.route, previous);
        } else if (!wide && !categories) {
            showCategories();
        }
    }

    function showCategories(): void {
        categories = true;
        nav.currentIndex = Registry.pages.indexOf(page);
        nav.forceActiveFocus();
    }

    function endSearch(): void {
        searchField.clear();
        if (beforeSearch && beforeSearch.visible && beforeSearch.enabled) beforeSearch.forceActiveFocus();
        else if (!wide && categories) nav.forceActiveFocus();
        else currentPage.heading.forceActiveFocus();
    }

    function selectCategory(): void {
        const category = Registry.pages[nav.currentIndex];
        if (category) navigate(category.id);
    }

    function openSearchResult(): void {
        const result = matchingRoutes[results.currentIndex];
        if (result) navigate(result.route);
    }

    function revealControl(item: Item): void {
        if (!view.visible || !item || item === currentPage.heading) return;
        for (let owner = item.parent; owner; owner = owner.parent) {
            if (owner !== currentPage) continue;
            const top = item.mapToItem(view, 0, 0).y;
            const bottom = top + item.height;
            const inset = Tokens.spaceSm;
            let dy = 0;
            if (top < inset) dy = top - inset;
            else if (bottom > view.height - inset) dy = bottom - view.height + inset;
            if (dy)
                view.contentY = Math.max(0, Math.min(view.contentY + dy, view.contentHeight - view.height));
            return;
        }
    }

    function scheduleFocus(): void {
        if (!currentPage.loaded) return;
        const request = generation;
        Qt.callLater(() => {
            if (!root || request !== root.generation || !root.visible || !currentPage.loaded
                    || searchField.text.length || (!root.wide && root.categories)) return;
            const target = (restore && restore.focus) || route.split("#")[1];
            const details = Registry.detailTarget(route);
            if (details) currentPage.openConnectionDetails(details);
            const row = (!restore && details && currentPage.findItem(details))
                || (target && currentPage.findItem(target));
            if (!restore && target && !row)
                root.routeMessage = qsTr("The requested setting is no longer available.");
            (row || currentPage.heading).forceActiveFocus(Qt.TabFocusReason);
            if (!restore && row) {
                view.linkedRow = row;
                view.positionLinkedRow();
            } else {
                view.contentY = Math.max(0, Math.min(restore?.scroll ?? 0, view.contentHeight - view.height));
            }
            restore = null;
        });
    }

    Shortcut {
        sequences: [StandardKey.Find, "Ctrl+K"]
        onActivated: searchField.forceActiveFocus(Qt.ShortcutFocusReason)
    }
    Shortcut { sequence: "Alt+Left"; onActivated: root.back() }
    Shortcut { sequences: [StandardKey.Close]; onActivated: root.visible = false }
    Connections {
        target: root.contentItem.Window.window
        function onActiveFocusItemChanged(): void {
            const focusItem = target.activeFocusItem;
            if (view.linkedRow && focusItem !== view.linkedRow) view.linkedRow = null;
            if (focusItem && !searchField.activeFocus && !results.activeFocus)
                root.beforeSearch = focusItem;
            if (focusItem?.focusReason === Qt.TabFocusReason || focusItem?.focusReason === Qt.BacktabFocusReason)
                root.revealControl(focusItem);
        }
    }

    Control {
        Accessible.role: Accessible.Dialog
        Accessible.name: root.title
        anchors.centerIn: parent
        width: Math.max(1, parent.width - 32)
        height: Math.max(1, parent.height - 32)
        focus: true
        clip: true
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSection
        background: Rectangle {
            color: Tokens.background
            radius: Tokens.panelRadius
            border.width: 1
            border.color: Qt.alpha(Tokens.outline, 0.34)
            antialiasing: true
            Rectangle {
                visible: root.wide
                width: root.sidebarWidth
                height: parent.height
                color: root.sidebar
                topLeftRadius: Tokens.panelRadius
                bottomLeftRadius: Tokens.panelRadius
            }
            Rectangle {
                visible: root.wide
                x: root.sidebarWidth
                width: 1
                height: parent.height
                color: root.divider
            }
        }
        palette.window: Tokens.background
        palette.windowText: root.ink
        palette.base: Tokens.surface_low
        palette.text: Registry.readable(Tokens.text_primary, Tokens.surface_low, 4.5)
        palette.button: Tokens.surface_high
        palette.buttonText: Registry.readable(Tokens.text_primary, Tokens.surface_high, 4.5)
        palette.highlight: Tokens.accent
        palette.highlightedText: Registry.readable(Tokens.on_accent, Tokens.accent, 4.5)

        Keys.onEscapePressed: event => {
            if (searchField.activeFocus && searchField.inputMethodComposing) {
                event.accepted = false;
                return;
            }
            if (searchField.text.length) root.endSearch();
            else root.visible = false;
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Slash && !searchField.activeFocus) {
                searchField.forceActiveFocus(Qt.ShortcutFocusReason);
                event.accepted = true;
            }
        }

        contentItem: ColumnLayout {
            spacing: 0

            GridLayout {
                Layout.fillWidth: true
                Layout.leftMargin: Tokens.spaceMd
                Layout.rightMargin: Tokens.spaceLg
                Layout.topMargin: root.wide ? Tokens.spaceLg : Tokens.spaceSm
                Layout.bottomMargin: root.wide ? Tokens.spaceXs : Tokens.spaceSm
                columnSpacing: root.wide ? Tokens.spaceLg : Tokens.spaceSm

                Choice {
                    Layout.leftMargin: root.wide ? root.contentMargin - Tokens.spaceLg : 0
                    Layout.row: 0
                    Layout.column: root.wide ? 1 : 0
                    symbol: "back"
                    opacity: enabled ? 1 : 0.35
                    enabled: root.showingResults || root.history.length > 0 || (!root.wide && !root.categories)
                    Accessible.name: root.wide || root.history.length ? qsTr("Back") : qsTr("Back to categories")
                    onClicked: root.back()
                }
                SettingsField {
                    id: searchField
                    search: true
                    objectName: "settings-search"
                    Layout.row: 0
                    Layout.column: root.wide ? 0 : 1
                    Layout.fillWidth: !root.wide
                    Layout.preferredWidth: root.sidebarWidth - 2 * Tokens.spaceMd
                    Layout.minimumWidth: 100
                    rightPadding: clearSearch.visible ? 38 : shortcut.visible ? shortcut.width + 14 : 10
                    placeholderText: qsTr("Search settings")
                    Accessible.name: placeholderText
                    maximumLength: 128
                    Rectangle {
                        id: shortcut
                        visible: root.wide && !searchField.text.length && !searchField.activeFocus
                            && searchField.width > placeholderMetrics.advanceWidth + width + 48
                        TextMetrics {
                            id: placeholderMetrics
                            text: searchField.placeholderText
                            font: searchField.font
                        }
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: shortcutHint.implicitWidth + 14
                        height: 24
                        radius: 5
                        color: Tokens.surface_low
                        border.color: root.divider

                        Label {
                            id: shortcutHint
                            anchors.centerIn: parent
                            text: "/"
                            font.pixelSize: 11
                            color: root.subdued
                            Accessible.ignored: true
                        }
                    }
                    Choice {
                        id: clearSearch
                        anchors.right: parent.right
                        anchors.rightMargin: 3
                        anchors.verticalCenter: parent.verticalCenter
                        width: 32
                        height: 32
                        visible: searchField.text.length > 0
                        symbol: "close"
                        Accessible.name: qsTr("Clear search")
                        onClicked: root.endSearch()
                    }
                    onAccepted: if (!inputMethodComposing) root.openSearchResult()
                    Keys.onEscapePressed: event => {
                        if (inputMethodComposing) event.accepted = false;
                        else root.endSearch();
                    }
                    Keys.onDownPressed: event => {
                        event.accepted = root.showingResults && !inputMethodComposing && results.count > 0;
                        if (event.accepted)
                            results.currentIndex = Math.min(results.count - 1, results.currentIndex + 1);
                    }
                    Keys.onUpPressed: event => {
                        event.accepted = root.showingResults && !inputMethodComposing && results.count > 0;
                        if (event.accepted)
                            results.currentIndex = Math.max(0, results.currentIndex - 1);
                    }
                }
                ColumnLayout {
                    visible: root.wide
                    Layout.row: 0
                    Layout.column: 2
                    Layout.fillWidth: true
                    Layout.rightMargin: Math.max(0, root.contentMargin - closeButton.implicitWidth - 2 * Tokens.spaceLg)
                    spacing: 2
                    Label {
                        id: pageTitle
                        Layout.fillWidth: true
                        text: root.showingResults ? qsTr("Search results") : root.page.label
                        font.pixelSize: Tokens.textTitle + 2
                        font.weight: Font.DemiBold
                        color: root.ink
                        wrapMode: Text.Wrap
                        Accessible.role: Accessible.Heading
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.showingResults ? resultCount.text : root.page.summary
                        color: Registry.readable(Tokens.text_secondary, Tokens.background, 4.5)
                        font.pixelSize: Tokens.textBody
                        wrapMode: Text.Wrap
                    }
                }
                Choice {
                    Layout.row: 0
                    Layout.column: root.wide ? 3 : 2
                    id: closeButton
                    objectName: "settings-close"
                    symbol: "close"
                    Accessible.name: qsTr("Close Settings")
                    onClicked: root.visible = false
                }
            }

            Rectangle { visible: !root.wide; Layout.fillWidth: true; implicitHeight: 1; color: root.divider }

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: Tokens.spaceMd
                Layout.leftMargin: root.wide ? root.sidebarWidth + root.contentMargin : Tokens.spaceLg
                Layout.rightMargin: root.contentMargin
                // A pending draft is a normal save. Only persistent messages need a row.
                visible: !!root.preferences?.issue
                Label {
                    Layout.fillWidth: true
                    text: root.preferences?.issue ?? ""
                    wrapMode: Text.Wrap
                }
                SettingsActionButton {
                    visible: !!root.preferences?.draft
                    text: qsTr("Retry")
                    enabled: !!root.preferences?.writable
                    onClicked: root.preferences.retry()
                }
                SettingsActionButton {
                    visible: !!root.preferences?.draft
                    text: qsTr("Discard")
                    enabled: !root.preferences?.busy
                    onClicked: root.preferences.discard()
                }
            }
            Label {
                Layout.fillWidth: true
                Layout.margins: Tokens.spaceMd
                Layout.leftMargin: root.wide ? root.sidebarWidth + root.contentMargin : Tokens.spaceLg
                Layout.rightMargin: root.contentMargin
                visible: root.routeMessage.length > 0 && !root.showingResults
                text: root.routeMessage
                wrapMode: Text.Wrap
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    visible: !root.showingResults
                    Layout.preferredWidth: root.wide ? root.sidebarWidth : 56
                    Layout.rightMargin: root.wide ? 1 : 0
                    Layout.fillWidth: false
                    Layout.fillHeight: true
                    color: root.sidebar

                    ListView {
                        id: nav
                        anchors.fill: parent
                        anchors.margins: root.wide ? Tokens.spaceMd : Tokens.spaceSm
                        anchors.topMargin: root.wide ? (root.compact ? Tokens.spaceSm : Tokens.spaceLg) : Tokens.spaceSm
                        spacing: root.compact ? 0 : 2
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true
                        activeFocusOnTab: visible
                        keyNavigationEnabled: true
                        model: Registry.pages
                        Accessible.name: qsTr("Settings categories")
                        Keys.onReturnPressed: root.selectCategory()
                        Keys.onEnterPressed: root.selectCategory()
                        Keys.onSpacePressed: root.selectCategory()
                        delegate: ColumnLayout {
                            id: navRow
                            required property int index
                            required property var modelData
                            width: ListView.view.width
                            spacing: 2

                            Label {
                                Layout.leftMargin: Tokens.spaceSm
                                Layout.topMargin: navRow.index === 0 ? 0 : root.compact ? Tokens.spaceSm : Tokens.spaceMd
                                Layout.bottomMargin: Tokens.spaceXs
                                visible: root.wide && (navRow.index === 0
                                    || Registry.pages[navRow.index - 1].group !== navRow.modelData.group
                                )
                                text: navRow.modelData.group
                                font.pixelSize: Tokens.textSmall
                                font.weight: Font.DemiBold
                                color: root.subdued
                                Accessible.role: Accessible.Heading
                            }

                            Choice {
                                Layout.fillWidth: true
                                objectName: "nav-" + navRow.modelData.id
                                text: root.wide ? navRow.modelData.label : ""
                                symbol: navRow.modelData.icon
                                Accessible.name: navRow.modelData.label
                                selectedPage: !root.showingResults && navRow.modelData.id === root.page.id
                                highlighted: selectedPage
                                keyboardCurrent: nav.activeFocus && navRow.ListView.isCurrentItem
                                Accessible.selected: selectedPage
                                focusPolicy: Qt.NoFocus
                                onClicked: root.navigate(navRow.modelData.id)
                            }
                        }
                        ScrollBar.vertical: ScrollBar {}
                    }
                }

                Flickable {
                    id: view
                    visible: !root.showingResults
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    // Repeater delegates can change the target's position after Loader.Ready.
                    // Follow the link through layout changes until the user takes over.
                    property Item linkedRow
                    function positionLinkedRow(): void {
                        if (!linkedRow || !visible) return;
                        const y = linkedRow.mapToItem(contentItem, 0, 0).y - Tokens.rowHeight;
                        contentY = Math.max(0, Math.min(y, contentHeight - height));
                    }
                    onContentHeightChanged: if (linkedRow) Qt.callLater(positionLinkedRow)
                    onMovementStarted: linkedRow = null
                    contentHeight: currentPage.height + 2 * currentPage.y
                    ScrollBar.vertical: ScrollBar {}

                    SettingsPage {
                        id: currentPage
                        objectName: "settings-page"
                        x: root.contentMargin
                        y: root.compact ? Tokens.spaceMd : Tokens.spaceLg
                        width: Math.max(0, Math.min(root.pageLimit, view.width - 2 * root.pageGutter))
                        page: root.page
                        headerItem: root.wide ? pageTitle : null
                        detailRoute: root.route.split("#")[1] || ""
                        windowActive: root.contentItem.Window.window?.active ?? false
                        onRequestRoute: route => root.navigate(route)
                        launcherState: root.launcherState
                        shellPresentation: root.shellPresentation
                        preferences: root.preferences
                        layoutState: root.layoutState
                        onOpenWallpaper: root.openWallpaper()
                        onReady: root.scheduleFocus()
                        onRevealRequested: item => root.revealControl(item)
                        opacity: loaded ? 1 : 0
                        Behavior on opacity {
                            enabled: !root.reducedMotion
                            onEnabledChanged: if (!enabled && pageFade?.running) pageFade.complete()
                            NumberAnimation { id: pageFade; duration: Tokens.popupEnterMotion; easing.type: Easing.OutCubic }
                        }
                    }

                    Label {
                        anchors.centerIn: parent
                        visible: !currentPage.loaded
                        text: currentPage.failed ? qsTr("Unable to load settings") : qsTr("Loading…")
                    }
                }

                ColumnLayout {
                    visible: root.showingResults
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: Tokens.spaceLg
                    Layout.leftMargin: root.contentMargin
                    Layout.rightMargin: root.contentMargin
                    spacing: 10

                    RowLayout {
                        visible: !root.wide
                        Layout.fillWidth: true
                        spacing: Tokens.spaceMd
                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Search results")
                            font.pixelSize: Tokens.textTitle
                            font.weight: Font.DemiBold
                            Accessible.role: Accessible.Heading
                        }
                        Label {
                            id: resultCount
                            visible: results.count > 0
                            text: results.count === 1 ? qsTr("1 match") : qsTr("%1 matches").arg(results.count)
                            font.pixelSize: Tokens.textSmall
                            color: root.subdued
                        }
                    }
                    ListView {
                        id: results
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        activeFocusOnTab: root.showingResults && count > 0
                        model: root.matchingRoutes
                        onModelChanged: currentIndex = model.length ? 0 : -1
                        onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)
                        keyNavigationEnabled: true
                        Accessible.name: qsTr("Search results")
                        Keys.onReturnPressed: root.openSearchResult()
                        Keys.onEnterPressed: root.openSearchResult()
                        Keys.onSpacePressed: root.openSearchResult()
                        Keys.onEscapePressed: root.endSearch()
                        Keys.onUpPressed: event => {
                            event.accepted = currentIndex === 0;
                            if (event.accepted) searchField.forceActiveFocus();
                        }
                        ScrollBar.vertical: ScrollBar {}
                        delegate: Choice {
                            required property var modelData
                            width: ListView.view.width
                            text: modelData.label
                            subtitle: modelData.page
                            symbol: modelData.icon
                            Accessible.description: modelData.page
                            highlighted: ListView.isCurrentItem
                            keyboardCurrent: results.activeFocus && ListView.isCurrentItem
                            focusPolicy: Qt.NoFocus
                            onClicked: root.navigate(modelData.route)
                        }
                        ColumnLayout {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 16, 300)
                            visible: results.count === 0
                            spacing: 10
                            SettingsIcon {
                                Layout.alignment: Qt.AlignHCenter
                                name: "search"
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                color: root.subdued
                            }
                            Label {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: qsTr("No matching settings")
                                font.weight: Font.DemiBold
                                font.pixelSize: 17
                            }
                            Label {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.Wrap
                                text: qsTr("Try a shorter term, such as wallpaper, volume, or shortcuts.")
                                color: root.subdued
                            }
                        }
                    }
                }
            }
        }
    }

    component Choice: Button {
        id: choice
        property string symbol
        property bool selectedPage: false
        property bool keyboardCurrent: false
        property string subtitle
        // Category hues are stable between the sidebar and search results.
        readonly property color categoryColor: ({
            appearance: "#a45adc", windows: "#5375d6", shell: "#477e93", launcher: "#c95678",
            wifi: "#187ed7", bluetooth: "#5266d7", display: "#11889a", sound: "#d34655",
            keyboard: "#647184", power: "#308451", notifications: "#c45e21", maintenance: "#697286"
        })[symbol] || Tokens.accent
        readonly property color textBase: fill.color.a ? fill.color : root.sidebar
        readonly property color foreground: Registry.readable(Tokens.text_primary, textBase, 4.5)
        implicitWidth: text ? contentItem.implicitWidth + leftPadding + rightPadding : Tokens.rowHeight + 2
        implicitHeight: subtitle ? 56 : root.compact ? 32 : Tokens.rowHeight + 2
        hoverEnabled: true
        leftPadding: text ? Tokens.spaceSm : 0
        rightPadding: text ? Tokens.spaceSm : 0
        contentItem: RowLayout {
            spacing: 10
            Rectangle {
                visible: choice.symbol.length > 0
                implicitWidth: choice.text ? 24 : 20
                implicitHeight: implicitWidth
                Layout.fillWidth: !choice.text
                radius: 7
                color: "transparent"
                border.color: "transparent"

                SettingsIcon {
                    anchors.centerIn: parent
                    name: choice.symbol
                    width: choice.text ? 17 : 19
                    height: width
                    color: choice.foreground
                }
            }
            ColumnLayout {
                visible: choice.text.length > 0
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: choice.text
                    elide: Text.ElideRight
                    font.pixelSize: choice.subtitle ? Tokens.textSection : Tokens.textBody
                    font.weight: choice.highlighted ? Font.DemiBold : Font.Medium
                    color: choice.foreground
                    ToolTip.visible: truncated && choice.hovered
                    ToolTip.delay: 400
                    ToolTip.text: choice.text
                }
                Label {
                    visible: choice.subtitle.length > 0
                    text: choice.subtitle
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    font.pixelSize: Tokens.textSmall
                    color: Registry.readable(Tokens.text_secondary, choice.textBase, 4.5)
                }
            }
        }
        background: Rectangle {
            id: fill
            radius: 18
            color: choice.highlighted
                ? Qt.alpha(Tokens.accent, choice.down ? 0.9 : Tokens.dark ? 0.78 : 0.68)
                : choice.down ? Tokens.pressedFill : choice.hovered ? Tokens.hoverFill : "transparent"
            border.width: choice.visualFocus || choice.keyboardCurrent ? 2 : 0
            border.color: Registry.readable(Tokens.focus_ring, choice.textBase, 3)
            Behavior on color {
                enabled: !root.reducedMotion
                ColorAnimation { duration: Tokens.fastMotion }
            }
        }
    }
}
