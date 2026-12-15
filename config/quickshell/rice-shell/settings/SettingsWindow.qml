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
    color: Tokens.background
    implicitWidth: Math.min(1120, screen ? Math.max(1, screen.width - 48) : 1120)
    implicitHeight: Math.min(760, screen ? Math.max(1, screen.height - 48) : 760)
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
    readonly property int sidebarWidth: 244
    // Leave room for two-column controls and their labels beside the sidebar.
    readonly property bool wide: contentItem.width >= sidebarWidth + 2 * Tokens.spaceXl + 600
    readonly property int pageGutter: wide ? Tokens.spaceXl : Tokens.spaceLg
    readonly property int pageLimit: 820
    readonly property var page: Registry.pageFor(route || "appearance")
    readonly property bool showingResults: Registry.normalize(searchField.text).length > 0
    readonly property var matchingRoutes: showingResults ? Registry.search(searchField.text) : []
    readonly property color ink: Registry.readable(Tokens.text_primary, Tokens.background, 4.5)
    readonly property color subdued: Registry.readable(Tokens.text_secondary, Tokens.cardFill, 4.5)
    readonly property color divider: Tokens.panelLine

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
        if (beforeSearch && beforeSearch.visible) beforeSearch.forceActiveFocus();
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

    function revealFocusedControl(item: Item): void {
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
            view.contentY = Math.max(0, Math.min(
                restore ? restore.scroll : row ? row.mapToItem(view.contentItem, 0, 0).y - 8 : 0,
                view.contentHeight - view.height));
            (row || currentPage.heading).forceActiveFocus(Qt.TabFocusReason);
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
            if (focusItem && !searchField.activeFocus && !results.activeFocus)
                root.beforeSearch = focusItem;
            if (focusItem?.focusReason === Qt.TabFocusReason || focusItem?.focusReason === Qt.BacktabFocusReason)
                root.revealFocusedControl(focusItem);
        }
    }

    Control {
        anchors.fill: parent
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSection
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

        contentItem: ColumnLayout {
            spacing: 0

            RowLayout {
                id: header
                Layout.fillWidth: true
                Layout.leftMargin: Tokens.spaceLg
                Layout.rightMargin: Tokens.spaceLg
                Layout.topMargin: Tokens.spaceMd
                Layout.bottomMargin: Tokens.spaceMd
                spacing: Tokens.spaceMd

                Choice {
                    id: backButton
                    symbol: "back"
                    opacity: enabled ? 1 : 0.35
                    enabled: root.showingResults || root.history.length > 0 || (!root.wide && !root.categories)
                    Accessible.name: root.wide ? qsTr("Back") : qsTr("Back to categories")
                    onClicked: root.back()
                }
                Label {
                    visible: root.wide
                    Layout.preferredWidth: root.sidebarWidth + 1 + root.pageGutter
                        - header.Layout.leftMargin - backButton.implicitWidth - 2 * header.spacing
                    text: qsTr("Settings")
                    elide: Text.ElideRight
                    font.pixelSize: Tokens.textTitle
                    font.weight: Font.DemiBold
                    color: root.ink
                    Accessible.role: Accessible.Heading
                }
                TextField {
                    id: searchField
                    objectName: "settings-search"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 400
                    Layout.minimumWidth: 130
                    Layout.maximumWidth: root.wide ? 480 : Infinity
                    implicitHeight: 40
                    leftPadding: 40
                    rightPadding: searchField.text.length ? 44 : (root.wide ? 80 : 14)
                    placeholderText: qsTr("Search settings")
                    placeholderTextColor: root.subdued
                    Accessible.name: placeholderText
                    selectByMouse: true
                    maximumLength: 128
                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: Tokens.panelFill
                        border.width: searchField.activeFocus ? 2 : 1
                        border.color: searchField.activeFocus ? Registry.readable(Tokens.focus_ring, color, 3) : root.divider
                        SettingsIcon {
                            anchors.left: parent.left
                            anchors.leftMargin: 13
                            anchors.verticalCenter: parent.verticalCenter
                            name: "search"
                            color: root.subdued
                        }
                    }
                    Rectangle {
                        visible: root.wide && !searchField.text.length && !searchField.activeFocus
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
                            text: "Ctrl + K"
                            font.pixelSize: 11
                            color: root.subdued
                            Accessible.ignored: true
                        }
                    }
                    Choice {
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 38
                        height: 36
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
                Item { Layout.fillWidth: root.wide; visible: root.wide }
                Choice {
                    objectName: "settings-close"
                    symbol: "close"
                    Accessible.name: qsTr("Close Settings")
                    onClicked: root.visible = false
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.divider }

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: Tokens.spaceMd
                visible: !!root.preferences?.issue || !!root.preferences?.draft
                Label {
                    Layout.fillWidth: true
                    text: root.preferences?.issue || qsTr("Saving preferences…")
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
                Layout.margins: root.wide ? 24 : 16
                visible: root.routeMessage.length > 0 && !root.showingResults
                text: root.routeMessage
                wrapMode: Text.Wrap
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    visible: root.wide || (!root.showingResults && root.categories)
                    Layout.preferredWidth: root.sidebarWidth
                    Layout.fillWidth: !root.wide
                    Layout.fillHeight: true
                    color: Tokens.cardFill

                    ListView {
                        id: nav
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        anchors.topMargin: Tokens.spaceLg
                        spacing: Tokens.spaceXs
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
                            spacing: 3

                            Label {
                                Layout.leftMargin: 12
                                Layout.topMargin: navRow.index === 0 ? Tokens.spaceXs : Tokens.spaceMd
                                Layout.bottomMargin: Tokens.spaceXs
                                visible: navRow.index === 0
                                    || Registry.pages[navRow.index - 1].group !== navRow.modelData.group
                                text: navRow.modelData.group
                                font.pixelSize: Tokens.textSmall
                                font.weight: Font.DemiBold
                                color: root.subdued
                                Accessible.role: Accessible.Heading
                            }

                            Choice {
                                Layout.fillWidth: true
                                objectName: "nav-" + navRow.modelData.id
                                text: navRow.modelData.label
                                symbol: navRow.modelData.icon
                                Accessible.name: text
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
                Rectangle { visible: root.wide; Layout.fillHeight: true; implicitWidth: 1; color: root.divider }

                Flickable {
                    id: view
                    visible: !root.showingResults && (root.wide || !root.categories)
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    contentHeight: currentPage.height + 2 * currentPage.y
                    ScrollBar.vertical: ScrollBar {}

                    SettingsPage {
                        id: currentPage
                        objectName: "settings-page"
                        x: Math.max(root.pageGutter, (view.width - width) / 2)
                        y: root.wide ? Tokens.spaceXl : Tokens.spaceLg
                        width: Math.max(0, Math.min(root.pageLimit, view.width - 2 * root.pageGutter))
                        page: root.page
                        detailRoute: root.route.split("#")[1] || ""
                        windowActive: root.contentItem.Window.window?.active ?? false
                        onRequestRoute: route => root.navigate(route)
                        launcherState: root.launcherState
                        shellPresentation: root.shellPresentation
                        preferences: root.preferences
                        layoutState: root.layoutState
                        onOpenWallpaper: root.openWallpaper()
                        onReady: root.scheduleFocus()
                        opacity: loaded ? 1 : 0
                        Behavior on opacity {
                            enabled: !root.reducedMotion
                            onEnabledChanged: if (!enabled && pageFade?.running) pageFade.complete()
                            NumberAnimation { id: pageFade; duration: Tokens.surfaceMotion; easing.type: Easing.OutCubic }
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
                    Layout.margins: root.pageGutter
                    spacing: 10

                    RowLayout {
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
        readonly property color textBase: fill.color.a ? fill.color : Tokens.cardFill
        readonly property color foreground: Registry.readable(Tokens.text_primary, textBase, 4.5)
        implicitWidth: text ? contentItem.implicitWidth + leftPadding + rightPadding : Tokens.rowHeight + 2
        implicitHeight: subtitle ? 56 : root.compact ? Tokens.rowHeight - 4 : Tokens.rowHeight
        leftPadding: text ? Tokens.spaceMd : 0
        rightPadding: text ? Tokens.spaceSm : 0
        contentItem: RowLayout {
            spacing: Tokens.spaceMd
            Item {
                visible: choice.symbol.length > 0
                implicitWidth: 20
                implicitHeight: 20
                Layout.fillWidth: !choice.text

                SettingsIcon {
                    anchors.centerIn: parent
                    name: choice.symbol
                    width: 19
                    height: 19
                    color: Registry.readable(choice.highlighted ? Tokens.accent : Tokens.text_secondary,
                        choice.textBase, 4.5)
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
            radius: Tokens.controlRadius
            color: choice.down ? Tokens.pressedFill : choice.highlighted ? Tokens.selectedFill
                : choice.hovered ? Tokens.hoverFill : "transparent"
            border.width: choice.visualFocus || choice.keyboardCurrent ? 2 : 0
            border.color: Registry.readable(Tokens.focus_ring, choice.textBase, 3)
            Rectangle {
                anchors.left: parent.left
                anchors.leftMargin: 2
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                height: 16
                radius: 2
                visible: choice.selectedPage
                color: Registry.readable(Tokens.accent, Tokens.selectedFill, 3)
            }
            Behavior on color {
                enabled: !root.reducedMotion
                ColorAnimation { duration: Tokens.fastMotion }
            }
        }
    }
}
