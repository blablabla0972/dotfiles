pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Templates as T
import Quickshell
import Quickshell.Wayland
import "../theme"
import "LaunchCommand.js" as LaunchCommand
import "LauncherSearch.js" as LauncherSearch
import "QuickActions.js" as QuickActions
import "UniversalSearch.js" as Search

PanelWindow {
    id: launcherWindow

    required property ShellScreen targetScreen
    screen: targetScreen
    color: "transparent"
    visible: false
    property bool closing: false

    Timer {
        id: closeTimer
        interval: launcherWindow.reducedMotion ? 0 : Tokens.fastMotion + 12
        onTriggered: launcherWindow.visible = false
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    exclusiveZone: 0
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-launcher"
    WlrLayershell.keyboardFocus: visible && !closing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    mask: Region {
        item: launcherWindow.visible && !launcherWindow.closing ? scrim : null
    }

    property alias searchText: searchInput.text
    readonly property string query: searchText.trim()
    readonly property var modes: ({
        ":": ["Quick Actions", qsTr("Search system actions")],
        "=": ["Calculator", qsTr("Enter an expression")],
        ">": ["Terminal command", qsTr("Enter a command")]
    })
    readonly property string mode: modes[query[0]] ? query[0] : ""
    property int selectedIndex: 0
    property string selectedCategory: "All"
    readonly property bool calculatorMode: mode === "="
    readonly property bool actionsMode: mode === ":"
    readonly property bool appMode: !mode && !contextApp
    readonly property var searchRequest: Search.request(searchText)
    readonly property var activeRequest: !searchRequest.scope && Search.bySource[selectedCategory]
        ? {scope: selectedCategory, query: searchRequest.query, explicit: true} : searchRequest
    readonly property bool universalMode: !mode && (!!activeRequest.scope || (selectedCategory === "All" && !!query))
    readonly property var selectedResult: filteredApps?.[selectedIndex] ?? null
    property string selectedKey: ""
    property bool clipboardAvailable: false
    property var clipboardIndex: []
    property var emojiIndex: []
    property bool previewOpen: false
    readonly property bool previewAvailable: universalActions.canPreview(selectedResult)
    property bool movingWindow: false
    signal settingRequested(string route)
    property bool browseAll: false
    readonly property bool homeMode: appMode && !query && !browseAll && selectedCategory === "All"
    readonly property string searchHint: modes[activeRequest.scope === "calculator" ? "=" : mode]?.[1]
        ?? (activeRequest.scope === "web" ? qsTr("Search the web")
        : Search.bySource[activeRequest.scope] ? qsTr("Search %1").arg(categoryLabel(activeRequest.scope).toLowerCase())
        : qsTr("Search apps, files, and settings"))
    property bool reduceMotion: false
    readonly property bool reducedMotion: reduceMotion || Quickshell.env("RICE_LAUNCHER_REDUCED_MOTION") === "1"
    readonly property string pendingConfirmation: confirmationExpiry.running ? confirmationExpiry.key : ""
    Timer {
        id: confirmationExpiry
        property string key: ""
        interval: 5000
        onTriggered: launcherWindow.feedback = "Confirmation expired"
    }
    property var store: null
    property var sharedIndex: null
    property var actionStatuses: ({})
    property var actionAvailability: ({})
    property var contextApp: null
    property int returnIndex: 0
    property int session: 0
    property string feedback: ""
    signal quickActionRequested(string action, real argument)
    signal copyResultRequested(string result, string expression)

    component LauncherLabel: Text {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        textFormat: Text.PlainText
        font.family: Tokens.fontFamily
        color: card.foreground
        elide: Text.ElideRight
    }

    LauncherCalculator {
        id: calculator
        active: launcherWindow.visible && (launcherWindow.calculatorMode
            || (launcherWindow.universalMode && sources.enabled("calculator")
                && (launcherWindow.activeRequest.scope === "calculator"
                    || (!launcherWindow.activeRequest.scope && Search.mathQuery(launcherWindow.activeRequest.query)))))
        expression: launcherWindow.calculatorMode ? launcherWindow.query.slice(1)
            : launcherWindow.activeRequest.query
    }

    Timer {
        id: activationGuard
        interval: 500
    }

    UniversalSources {
        id: sources
        active: launcherWindow.visible && launcherWindow.universalMode
        warm: launcherWindow.visible
        search: launcherWindow.activeRequest
        store: launcherWindow.store
        statuses: launcherWindow.actionStatuses
        availability: launcherWindow.actionAvailability
        calculation: calculator.active && !launcherWindow.calculatorMode ? launcherWindow.calculationRow : null
        clipboardAvailable: launcherWindow.clipboardAvailable
        clipboardIndex: launcherWindow.clipboardIndex
        emojiIndex: launcherWindow.emojiIndex
    }

    UniversalActions {
        id: universalActions
        launcher: launcherWindow
        sources: sources
    }

    readonly property var appCategories: ["Internet", "Development", "Multimedia", "System", "Settings"]
    readonly property var categories: ["All"].concat(
        Search.sources.filter(source => sources.enabled(source[0])).map(source => source[0]),
        sources.enabled("apps") ? appCategories : [])

    function categoryLabel(category: string): string {
        if (category === "All") return qsTr("All sources");
        if (category === "browse") return qsTr("All apps");
        return modes[category]?.[0] || Search.bySource[category]?.[1] || qsTr("%1 apps").arg(category);
    }

    function resetSelection(): void {
        selectedIndex = filteredApps.length ? 0 : -1;
        selectedKey = "";
        if (appList) appList.positionViewAtBeginning();
    }

    function selectCategory(category: string): void {
        if (searchRequest.explicit || (searchRequest.scope && category !== "All"))
            searchInput.text = searchRequest.query;
        selectedCategory = category;
        if (category === "All" && !query) browseAll = false;
        resetSelection();
        searchInput.forceActiveFocus();
    }

    function groupLabel(index: int): string {
        const item = filteredApps[index];
        if (!item) return "";
        if (contextApp) return index ? "" : movingWindow ? qsTr("Move to workspace") : qsTr("Actions for %1").arg(contextApp.name);
        if (actionsMode) {
            if (query !== ":") return index ? "" : qsTr("Actions");
            return filteredApps[index - 1]?.category === item.category ? "" : item.category || "";
        }
        if (mode) return index === 0 && item.kind === "history" ? qsTr("History") : "";
        if (index === 0 && topHit) return qsTr("Top Hit");
        const kind = entry => entry?.kind === "quick-action" ? "actions" : entry?.kind || "apps";
        const group = kind(item);
        if (index > 0 && !(index === 1 && topHit) && group === kind(filteredApps[index - 1])) return "";
        if (group === "actions") return qsTr("Actions");
        if (index === 0 && homeMode) return qsTr("Suggested");
        return group === "apps" && !Search.bySource[selectedCategory] && selectedCategory !== "All"
            ? categoryLabel(selectedCategory) : categoryLabel(group);
    }

    readonly property bool topHit: universalMode && !activeRequest.scope
        && filteredApps.length > 0 && (["calculator", "units", "colors"].includes(filteredApps[0].kind)
            || LauncherSearch.normalize(filteredApps[0].name) === LauncherSearch.normalize(activeRequest.query))

    // Filter desktop entries based on search query and category
    readonly property var allApps: DesktopEntries.applications ? DesktopEntries.applications.values : []
    readonly property var indexedApps: sharedIndex ?? LauncherSearch.indexApps(allApps)
    readonly property var categoryApps: selectedCategory === "All" || Search.bySource[selectedCategory] ? indexedApps
        : indexedApps.filter(record => LauncherSearch.matchesCategory(record.app, selectedCategory))
    readonly property var alphabeticalApps: categoryApps.map(record => record.app)
        .sort((a, b) => a.name.localeCompare(b.name))
    readonly property var zeroStateApps: {
        const byId = new Map(alphabeticalApps.map(app => [app.id, app]));
        const recent = (store?.recents || []).slice()
            .sort((a, b) => (store?.frequency?.[b] || 0) - (store?.frequency?.[a] || 0));
        let priority = (store?.favorites || []).concat(recent).filter(id => byId.has(id));
        if (!priority.length && selectedCategory === "All")
            priority = ["firefox", "org.mozilla.firefox", "org.kde.dolphin", "thunar",
                "kitty", "Alacritty", "org.gnome.Nautilus", "code"].filter(id => byId.has(id));
        const ordered = new Set(priority);
        return Array.from(ordered, id => byId.get(id)).concat(alphabeticalApps.filter(app => !ordered.has(app.id)));
    }
    readonly property var rankedApps: {
        const {scope, query} = activeRequest;
        if (!query || contextApp || mode
                || (universalMode && (!sources.enabled("apps") || (scope && scope !== "apps")))) return [];
        return LauncherSearch.searchRankedApps(categoryApps, query, store?.favorites, store?.recents, store?.frequency);
    }
    readonly property var calculationRow: {
        const expression = calculator.expression.trim();
        const {value, display, error} = calculator.result;
        const row = Search.result("calculator", expression, display ?? value ?? error, expression || "Calculator",
            {value, expression, disabled: value === undefined});
        if (calculatorMode) row.icon = "";
        return row;
    }
    readonly property var filteredApps: {
        if (contextApp)
            return movingWindow ? universalActions.workspaceActions(contextApp) : universalActions.entries(contextApp);
        if (calculatorMode) {
            const history = store?.calculations || [];
            if (!calculationRow.expression && history.length) return history.map(entry => ({
                kind: "history", name: entry.value, comment: entry.expression, expression: entry.expression
            }));
            return [calculationRow];
        }
        if (actionsMode) return QuickActions.findActions(query.slice(1), actionStatuses, actionAvailability);

        if (mode === ">") {
            const command = query.slice(1).trim();
            return [{
                kind: "command",
                id: "cmd-runner",
                name: command ? ("Run: " + command) : "Run command in terminal...",
                comment: command ? ("Execute '" + command + "' in terminal") : "Type a shell command after '>'",
                icon: "utilities-terminal",
                command
            }];
        }

        if (!universalMode && !query) {
            if (!homeMode || !zeroStateApps.length) return zeroStateApps;
            return zeroStateApps.slice(0, 9).concat(QuickActions.findActions("system", actionStatuses, actionAvailability)
                .filter(item => item.action === "system"));
        }

        if (universalMode) {
            const request = activeRequest;
            if (request.scope && request.scope !== "path" && request.scope !== "url" && !sources.enabled(request.scope)) return [];
            if (request.scope === "apps" && !request.query) return zeroStateApps;
            return Search.merge(sources.matches(rankedApps), request.scope);
        }
        return rankedApps.map(match => match.item);
    }

    function toggle(): void {
        if (closing) {
            closeTimer.stop();
            session++;
            activationGuard.stop();
            feedback = "";
            closing = false;
            searchInput.forceActiveFocus();
        } else if (visible) dismiss();
        else visible = true;
    }

    function dismiss(): void {
        if (!visible || closing) return;
        closing = true;
        closeTimer.restart();
    }

    function cycleCategory(step: int): void {
        var count = categories.length;
        var idx = categories.indexOf(activeRequest.explicit ? activeRequest.scope : selectedCategory);
        if (idx < 0) idx = 0;
        var nextIdx = (idx + step + count) % count;
        selectCategory(categories[nextIdx]);
    }

    function executeCommand(cmd: string): void {
        if (!cmd) return;
        const terminal = (Quickshell.env("TERMINAL") || "").trim() || "alacritty";
        const args = ["uwsm", "app", "--", terminal, "-e", "bash", "-c", cmd];
        try {
            Quickshell.execDetached(args);
            dismiss();
        } catch (e) {
            console.warn("Command execution failed: " + e);
        }
    }

    function isFavorite(app): bool {
        return !!app && !app.kind && !!store && store.favorites.includes(app.id);
    }

    function toggleFavorite(app): void {
        if (!store?.ready || !app?.id || app.kind) return;
        const adding = !isFavorite(app);
        store.toggleFavorite(app.id);
        feedback = adding ? "Added to favorites" : "Removed from favorites";
        if (appMode) selectedIndex = filteredApps.indexOf(app);
    }

    function canOpenActions(app): bool {
        return !!app && !app.disabled && (!app.kind || !!app.universal);
    }

    function openContext(app): void {
        if (contextApp) { closeContext(); return; }
        if (closing || !canOpenActions(app)) return;
        previewOpen = false;
        returnIndex = selectedIndex;
        contextApp = app;
        resetSelection();
    }

    function closeContext(): void {
        movingWindow = false;
        const key = resultKey(contextApp);
        contextApp = null;
        const row = filteredApps.findIndex(item => resultKey(item) === key);
        selectedIndex = row >= 0 ? row : Math.min(returnIndex, filteredApps.length - 1);
        searchInput.forceActiveFocus();
    }

    function backFromActions(): void {
        if (movingWindow) { movingWindow = false; selectedIndex = 0; }
        else closeContext();
    }

    function selectMode(prefix: string): void {
        if (contextApp) closeContext();
        searchInput.text = prefix;
        searchInput.cursorPosition = prefix.length;
        searchInput.forceActiveFocus();
    }

    function handleKey(event): void {
        const {key, modifiers, isAutoRepeat} = event;
        switch (key) {
        case Qt.Key_Escape:
            if (contextApp) backFromActions();
            else if (previewOpen) previewOpen = false;
            else dismiss();
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (!isAutoRepeat) {
                if (modifiers & Qt.AltModifier) openContext(selectedResult);
                else launchSelected();
            }
            break;
        case Qt.Key_Up:
        case Qt.Key_Down:
            if (filteredApps.length) selectedIndex = Math.max(0, Math.min(filteredApps.length - 1,
                selectedIndex + (key === Qt.Key_Up ? -1 : 1)));
            break;
        case Qt.Key_Tab:
        case Qt.Key_Backtab:
            if (appMode) cycleCategory(key === Qt.Key_Backtab || (modifiers & Qt.ShiftModifier) ? -1 : 1);
            break;
        default:
            if (key === Qt.Key_A && modifiers & Qt.AltModifier && homeMode) browseAll = true;
            else if (modifiers & Qt.ControlModifier) {
                if (key === Qt.Key_K) { if (!isAutoRepeat) openContext(selectedResult); }
                else if (key === Qt.Key_Space) { if (!isAutoRepeat) togglePreview(selectedResult); }
                else if (key === Qt.Key_P && appMode) { if (!isAutoRepeat) toggleFavorite(selectedResult); }
                else return;
            } else if (key === Qt.Key_Right && !modifiers && searchInput.cursorPosition === searchInput.length
                    && ["path", "folders"].includes(activeRequest.scope) && selectedResult?.directory)
                selectMode(selectedResult.path.replace(/\/$/, "") + "/");
            else return;
        }
        event.accepted = true;
    }

    function actionLabel(item): string {
        if (item.kind === "history") return "↵ Reuse";
        if (calculatorMode) return "↵ Copy";
        if (item.confirm) return pendingConfirmation === (item.perform ? item.id : item.action) ? "↵ Confirm" : "↵ Review";
        if (previewOpen && (item.kind === "packages" || item.kind === "system")) return qsTr("↵ Hide preview");
        return item.perform || item.kind === "command" || actionsMode ? "↵ Run" : universalActions.primaryLabel(item);
    }

    function needsConfirmation(key, message): bool {
        if (pendingConfirmation === key) {
            confirmationExpiry.stop();
            return false;
        }
        confirmationExpiry.key = key;
        feedback = message;
        confirmationExpiry.restart();
        return true;
    }

    function launchSelected(): void {
        const item = selectedResult;
        if (!visible || closing || !item || item.disabled) return;
        const guarded = item.kind === "calculator" || item.kind === "quick-action";
        if (guarded && activationGuard.running) return;
        if (item.confirm && needsConfirmation(item.perform ? item.id : item.action,
                "Press Enter again to confirm · 5s · " + item.name)) return;
        if (guarded) activationGuard.restart();
        if (mode === ">" && item.kind === "command") {
            if (item.command && !needsConfirmation(query, "Press Enter again to run in terminal · 5s"))
                executeCommand(item.command);
        } else if (item.perform) item.perform();
        else if (item.universal) universalActions.activate(item);
        else if (item.kind === "history") selectMode("= " + item.expression);
        else if (item.kind === "quick-action") quickActionRequested(item.action, item.argument ?? 0);
        else launchApp(item);
    }

    function launchApp(app, desktopAction = null): void {
        const item = desktopAction || app;
        if (typeof item.execute !== "function") return;
        const command = !desktopAction && LaunchCommand.launchContext(app, Quickshell.env("TERMINAL"), Quickshell.env("HOME"));
        if (command) Quickshell.execDetached(command);
        else item.execute();
        store?.recordLaunch(app.id);
        dismiss();
    }

    function resultKey(item): string {
        return item?.id || item?.action || "";
    }

    function togglePreview(item): void {
        if (universalActions.canPreview(item)) previewOpen = !previewOpen;
    }

    onFilteredAppsChanged: Qt.callLater(syncSelection)

    function syncSelection(): void {
        if (!selectedKey) {
            const first = filteredApps.length ? 0 : -1;
            if (selectedIndex !== first) resetSelection();
            return;
        }
        const retained = filteredApps.findIndex(item => resultKey(item) === selectedKey);
        selectedIndex = retained >= 0 ? retained : filteredApps.length === 0 ? -1
            : Math.max(0, Math.min(selectedIndex, filteredApps.length - 1));
        selectedKey = resultKey(filteredApps[selectedIndex]);
    }

    onSelectedIndexChanged: {
        selectedKey = resultKey(filteredApps[selectedIndex]);
        if (pendingConfirmation) feedback = "";
        confirmationExpiry.stop();
        if (appList && selectedIndex >= 0 && selectedIndex < filteredApps.length) {
            appList.positionViewAtIndex(selectedIndex, ListView.Contain);
        }
    }

    onVisibleChanged: {
        closeTimer.stop();
        confirmationExpiry.stop();
        closing = false;
        if (visible) {
            session++;
            activationGuard.stop();
            universalActions.captureOrigin();
            contextApp = null;
            previewOpen = false;
            movingWindow = false;
            selectedKey = "";
            browseAll = false;
            searchText = "";
            feedback = "";
            selectedCategory = "All";
            resetSelection();
            searchInput.forceActiveFocus();
        }
    }

    component ShortcutHint: T.AbstractButton {
        id: hint

        required property string keys
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        leftPadding: 5
        rightPadding: 5
        topPadding: 4
        bottomPadding: 4
        implicitWidth: implicitContentWidth + leftPadding + rightPadding
        implicitHeight: implicitContentHeight + topPadding + bottomPadding
        Accessible.name: qsTr("%1 (%2)").arg(text).arg(keys)

        background: Rectangle {
            radius: Tokens.controlRadius
            color: hint.down ? card.selectionFill : hint.hovered ? card.hoverFill : "transparent"
            Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
        }
        contentItem: Row {
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: hint.text
                color: hint.enabled ? card.foreground : card.muted
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
            Rectangle {
                width: Math.max(21, keyText.implicitWidth + 10)
                height: 20
                radius: 5
                color: card.hoverFill
                Text {
                    id: keyText
                    anchors.centerIn: parent
                    text: hint.keys
                    color: card.muted
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
            }
        }
    }

    // Backdrop Scrim catches clicks outside the palette while it owns keyboard focus.
    Item {
        id: scrim
        anchors.fill: parent

        TapHandler {
            onTapped: point => {
                const pos = card.mapFromItem(scrim, point.position);
                if (!card.contains(pos)) launcherWindow.dismiss();
            }
        }

        Item {
            id: card

            readonly property var neutral: Tokens.fixedColors(Tokens.mode)
            readonly property color foreground: neutral.text_primary ?? (Tokens.dark ? "#f5f5f5" : "#24262b")
            readonly property color muted: neutral.text_secondary ?? (Tokens.dark ? "#c4c4c4" : "#4c515a")
            readonly property color surface: neutral[Tokens.dark ? "surface_low" : "surface"]
                ?? (Tokens.dark ? "#191919" : "#f3f4f6")
            readonly property color line: Qt.alpha(foreground, Tokens.dark ? 0.10 : 0.11)
            readonly property color hoverFill: Qt.alpha(foreground, Tokens.dark ? 0.09 : 0.07)
            readonly property color selectionFill: Qt.alpha(foreground, Tokens.dark ? 0.16 : 0.11)
            readonly property int headerHeight: 64
            readonly property int footerHeight: 43
            readonly property int rowHeight: 44
            readonly property int headingHeight: 25
            readonly property int inset: Tokens.spaceMd
            readonly property int listPadding: 5
            readonly property bool showingPreview: launcherWindow.previewOpen
                && launcherWindow.previewAvailable && !launcherWindow.contextApp
            readonly property bool previewIsPrimary: ["packages", "system"].includes(launcherWindow.selectedResult?.kind)
            readonly property bool splitPreview: showingPreview && width >= 536
            readonly property bool searching: launcherWindow.universalMode && sources.loading
            property bool slowSearch: false
            readonly property bool showEmpty: appList.rowCount === 0
                && (!!launcherWindow.query || !!sources.error || searching)
            readonly property string status: launcherWindow.feedback || (appList.rowCount ? sources.error : "")
                || (slowSearch && appList.rowCount ? qsTr("Searching…") : "")
            readonly property string scope: launcherWindow.mode || (launcherWindow.activeRequest.explicit
                ? launcherWindow.activeRequest.scope
                : launcherWindow.browseAll && !launcherWindow.query && launcherWindow.selectedCategory === "All"
                ? "browse" : launcherWindow.selectedCategory)
            readonly property var scopes: ["All"].concat(launcherWindow.homeMode || scope === "browse" ? ["browse"] : [],
                launcherWindow.categories.slice(1), Object.keys(launcherWindow.modes))
            readonly property real listHeight: {
                const rows = Math.min(appList.rowCount, 7);
                if (!rows) return showEmpty ? 60 : 0;
                let size = rows * rowHeight + 2 * listPadding;
                for (let i = 0; i < rows; i++)
                    if (launcherWindow.groupLabel(i)) size += headingHeight;
                return size;
            }
            readonly property real viewportHeight: parent.height || Screen.height
            readonly property real availableBodyHeight: Math.max(0, viewportHeight - y - headerHeight - footerHeight - 16)
            property real bodyHeight: Math.min(availableBodyHeight, showingPreview
                ? splitPreview ? Math.max(272, listHeight) : listHeight + 216 : listHeight)
            property real openProgress: launcherWindow.visible && !launcherWindow.closing ? 1 : 0

            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.round(Math.min(194, Math.max(12, (viewportHeight - 466) * 0.36)))
            width: Math.max(0, Math.min(608, (parent.width || Screen.width) - 24))
            height: headerHeight + bodyHeight + footerHeight
            enabled: !launcherWindow.closing
            onEnabledChanged: if (!enabled) scopePicker.popup.close()
            transformOrigin: Item.Top
            opacity: openProgress
            scale: 0.982 + 0.018 * openProgress

            onSearchingChanged: slowSearch = false
            Timer { interval: 140; running: card.searching; onTriggered: card.slowSearch = true }

            Behavior on bodyHeight {
                enabled: launcherWindow.visible && !launcherWindow.reducedMotion
                NumberAnimation { duration: 225; easing.type: Easing.OutBack; easing.overshoot: 0.28 }
            }
            Behavior on openProgress {
                NumberAnimation {
                    duration: launcherWindow.reducedMotion ? 0 : launcherWindow.closing ? Tokens.fastMotion : 180
                    easing.type: Easing.OutCubic
                }
            }

            RectangularShadow {
                anchors.fill: frostedSurface
                radius: frostedSurface.radius
                blur: 25
                spread: 1
                offset: Qt.vector2d(0, 8)
                color: Qt.rgba(0, 0, 0, Tokens.dark ? 0.42 : 0.26)
            }
            Rectangle {
                id: frostedSurface
                anchors.fill: parent
                radius: Tokens.panelRadius + 2
                color: Qt.alpha(card.surface, Tokens.dark ? 0.88 : 0.91)
                border.color: card.line
                antialiasing: true
            }

            RowLayout {
                id: searchRow
                x: card.inset + 4
                width: card.width - 2 * x
                height: card.headerHeight
                spacing: Tokens.spaceSm

                Text {
                    visible: !launcherWindow.contextApp
                    Layout.preferredWidth: 26
                    horizontalAlignment: Text.AlignHCenter
                    text: "󰍉"
                    font.family: Tokens.iconFamily
                    font.pixelSize: 22
                    color: card.muted
                }
                ToolButton {
                    visible: !!launcherWindow.contextApp
                    Layout.preferredWidth: 26
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Back")
                    contentItem: Text {
                        text: "󰁍"
                        horizontalAlignment: Text.AlignHCenter
                        font.family: Tokens.iconFamily
                        font.pixelSize: 20
                        color: card.foreground
                    }
                    background: null
                    onClicked: launcherWindow.backFromActions()
                }
                TextField {
                    id: searchInput
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle
                    placeholderText: launcherWindow.searchHint
                    placeholderTextColor: card.muted
                    Accessible.name: placeholderText
                    color: card.foreground
                    selectionColor: Qt.tint(card.surface, Qt.alpha(card.foreground, 0.27))
                    selectedTextColor: card.foreground
                    selectByMouse: true
                    verticalAlignment: TextInput.AlignVCenter
                    leftPadding: 0
                    rightPadding: 0
                    background: null
                    onTextChanged: {
                        confirmationExpiry.stop();
                        if (launcherWindow.contextApp) launcherWindow.closeContext();
                        launcherWindow.feedback = "";
                        launcherWindow.resetSelection();
                    }
                    Keys.onPressed: event => launcherWindow.handleKey(event)
                }
                ToolButton {
                    id: clearButton
                    visible: searchInput.length > 0
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 30
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Clear search")
                    contentItem: Text {
                        text: "󰅖"
                        color: card.muted
                        font.family: Tokens.iconFamily
                        font.pixelSize: 17
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: clearButton.hovered ? card.hoverFill : "transparent"
                        Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
                    }
                    onClicked: { searchInput.clear(); searchInput.forceActiveFocus(); }
                }
                ComboBox {
                    id: scopePicker
                    visible: !launcherWindow.contextApp
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Search scope")
                    model: card.scopes.map(scope => launcherWindow.categoryLabel(scope))
                    currentIndex: card.scopes.indexOf(card.scope)
                    displayText: launcherWindow.categoryLabel(card.scope)
                    Layout.preferredWidth: Math.min(146, card.width * 0.36, scopeText.implicitWidth + 35)
                    Layout.preferredHeight: 30
                    leftPadding: 10
                    rightPadding: 24
                    topPadding: 0
                    bottomPadding: 0
                    contentItem: LauncherLabel {
                        id: scopeText
                        text: scopePicker.displayText
                        font.pixelSize: Tokens.textSmall
                        font.weight: Font.Medium
                        verticalAlignment: Text.AlignVCenter
                        color: card.foreground
                    }
                    indicator: Text {
                        x: scopePicker.width - width - 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰅀"
                        color: card.muted
                        font.family: Tokens.iconFamily
                        font.pixelSize: 16
                        rotation: scopePicker.popup.visible ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: launcherWindow.reducedMotion ? 0 : 120 } }
                    }
                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: scopePicker.hovered || scopePicker.popup.visible ? card.selectionFill : card.hoverFill
                        Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
                    }
                    delegate: ItemDelegate {
                        id: scopeOption
                        required property int index
                        required property string modelData
                        text: modelData
                        width: ListView.view?.width ?? 0
                        height: 33
                        highlighted: scopePicker.highlightedIndex === index
                        contentItem: LauncherLabel {
                            text: scopeOption.text
                            color: card.foreground
                            font.pixelSize: Tokens.textBody
                            verticalAlignment: Text.AlignVCenter
                            font.weight: scopeOption.index === scopePicker.currentIndex ? Font.DemiBold : Font.Normal
                        }
                        background: Rectangle {
                            radius: Tokens.controlRadius
                            color: scopeOption.highlighted || scopeOption.hovered ? card.selectionFill : "transparent"
                        }
                    }
                    popup: Popup {
                        x: scopePicker.width - width
                        y: scopePicker.height + 7
                        width: Math.min(220, card.width - 2 * card.inset)
                        height: Math.min(308, scopePicker.count * 33 + 12,
                            Math.max(80, launcherWindow.height - card.y - card.headerHeight - 14))
                        padding: 6
                        onClosed: if (launcherWindow.visible && !launcherWindow.closing) searchInput.forceActiveFocus()
                        contentItem: ListView {
                            clip: true
                            model: scopePicker.popup.visible ? scopePicker.delegateModel : null
                            currentIndex: scopePicker.highlightedIndex
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollIndicator.vertical: ScrollIndicator {}
                        }
                        background: Rectangle {
                            radius: Tokens.cardRadius
                            color: card.surface
                            border.color: card.line
                        }
                        enter: Transition {
                            NumberAnimation {
                                property: "opacity"; from: 0; to: 1
                                duration: launcherWindow.reducedMotion ? 0 : 120
                            }
                        }
                        exit: Transition {
                            NumberAnimation {
                                property: "opacity"; to: 0
                                duration: launcherWindow.reducedMotion ? 0 : 90
                            }
                        }
                    }
                    onActivated: index => {
                        const scope = card.scopes[index];
                        if (scope === "browse") {
                            launcherWindow.browseAll = true;
                            launcherWindow.resetSelection();
                            searchInput.forceActiveFocus();
                        } else if (launcherWindow.modes[scope]) launcherWindow.selectMode(scope);
                        else {
                            if (!launcherWindow.appMode) launcherWindow.selectMode("");
                            launcherWindow.selectCategory(scope);
                        }
                    }
                }
            }

            Rectangle {
                visible: card.bodyHeight > 0
                x: 1
                y: card.headerHeight - 1
                width: card.width - 2
                height: 1
                color: card.line
            }

            Item {
                id: resultsBody
                x: card.inset - 2
                y: card.headerHeight
                width: card.width - 2 * x
                height: card.bodyHeight
                clip: true

                ListView {
                    id: appList
                    y: card.listPadding
                    width: card.splitPreview ? Math.round(resultsBody.width * 0.53) - 6 : resultsBody.width
                    // Clip the list during resize without re-laying out its delegates on each frame.
                    height: Math.max(0, Math.min(card.listHeight, card.availableBodyHeight) - 2 * card.listPadding)
                    readonly property int rowCount: launcherWindow.filteredApps.length
                    model: ScriptModel { values: Array.from({length: appList.rowCount}, (_, i) => i) }
                    currentIndex: launcherWindow.selectedIndex
                    reuseItems: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollIndicator.vertical: ScrollIndicator {}
                    highlightFollowsCurrentItem: false
                    highlight: Rectangle {
                        readonly property var row: appList.currentItem
                        width: appList.width
                        height: card.rowHeight
                        y: row ? row.y + row.topPadding : 0
                        visible: !!row && appList.currentIndex >= 0
                        radius: Tokens.controlRadius + 1
                        color: card.selectionFill
                        Behavior on y {
                            enabled: launcherWindow.visible && !launcherWindow.reducedMotion
                            NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                        }
                    }
                    delegate: ItemDelegate {
                        id: appDelegate
                        required property int index
                        readonly property var result: launcherWindow.filteredApps[index]
                        readonly property string heading: launcherWindow.groupLabel(index)
                        readonly property string detail: result?.kind ? result.comment || "" : ""
                        readonly property bool favorite: launcherWindow.appMode && launcherWindow.isFavorite(result)
                        property var pressedResult: null

                        visible: index >= 0 && !!result
                        width: appList.width
                        height: card.rowHeight + topPadding
                        topPadding: heading ? card.headingHeight : 0
                        bottomPadding: 0
                        topInset: topPadding
                        leftPadding: 10
                        rightPadding: 12
                        text: result?.name || ""
                        enabled: visible && !result.disabled
                        highlighted: appList.currentIndex === index
                        focusPolicy: Qt.NoFocus
                        Accessible.role: Accessible.ListItem
                        Accessible.selected: highlighted
                        Accessible.description: detail + (favorite ? qsTr(" · Favorite") : "")
                        onPressed: pressedResult = result
                        onCanceled: pressedResult = null
                        onClicked: {
                            const unchanged = !pressedResult || pressedResult === result;
                            pressedResult = null;
                            if (!unchanged) return;
                            launcherWindow.selectedIndex = index;
                            launcherWindow.launchSelected();
                        }

                        background: Rectangle {
                            radius: Tokens.controlRadius + 1
                            color: appDelegate.hovered && !appDelegate.highlighted ? card.hoverFill : "transparent"
                            Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
                        }
                        LauncherLabel {
                            x: appDelegate.leftPadding
                            width: appDelegate.availableWidth
                            height: appDelegate.topPadding
                            visible: height > 0
                            text: appDelegate.heading
                            verticalAlignment: Text.AlignVCenter
                            color: card.muted
                            font.pixelSize: Tokens.textSmall
                            font.weight: Font.DemiBold
                            Accessible.role: Accessible.Heading
                        }
                        contentItem: RowLayout {
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                radius: 7
                                color: appDelegate.result?.swatch || "transparent"
                                Image {
                                    id: resultIcon
                                    anchors.fill: parent
                                    asynchronous: true
                                    source: appDelegate.result?.icon
                                        ? Quickshell.iconPath(appDelegate.result.icon) || appDelegate.result.icon : ""
                                    sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
                                    fillMode: Image.PreserveAspectFit
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: !appDelegate.result?.swatch && resultIcon.status !== Image.Ready
                                        text: appDelegate.result?.glyph || (launcherWindow.contextApp ? "󰅂" : "󰀻")
                                    font.family: Tokens.iconFamily
                                    font.pixelSize: 19
                                    color: card.muted
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 0
                                LauncherLabel {
                                    text: appDelegate.text
                                    color: card.foreground
                                    font.pixelSize: Tokens.textSection
                                    font.weight: appDelegate.highlighted ? Font.DemiBold : Font.Medium
                                }
                                LauncherLabel {
                                    text: appDelegate.detail.replace(/[\r\n]+/g, " ")
                                    visible: !!text && text !== appDelegate.text
                                    color: card.muted
                                    font.pixelSize: Tokens.textSmall
                                }
                            }
                            Text {
                                visible: appDelegate.favorite
                                text: "󰐃"
                                color: card.muted
                                font.family: Tokens.iconFamily
                                font.pixelSize: 15
                            }
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            enabled: !launcherWindow.contextApp
                            onTapped: {
                                launcherWindow.selectedIndex = appDelegate.index;
                                launcherWindow.openContext(appDelegate.result);
                            }
                        }
                    }
                }

                RowLayout {
                    visible: appList.count === 0 && card.showEmpty && (!card.searching || card.slowSearch)
                    x: 10
                    width: parent.width - 2 * x
                    height: Math.min(card.listHeight, parent.height)
                    spacing: Tokens.spaceMd
                    Text {
                        text: card.searching ? "󰔟" : "󰍉"
                        color: card.muted
                        font.family: Tokens.iconFamily
                        font.pixelSize: 20
                    }
                    LauncherLabel {
                        text: card.searching ? qsTr("Searching…")
                            : sources.error || (launcherWindow.actionsMode ? qsTr("No matching actions")
                                : !launcherWindow.activeRequest.query ? launcherWindow.searchHint : qsTr("No matching results"))
                        color: card.muted
                        font.pixelSize: Tokens.textBody
                        Accessible.role: Accessible.StaticText
                    }
                }

                Rectangle {
                    visible: card.showingPreview
                    x: card.splitPreview ? appList.width + 6 : 0
                    y: card.splitPreview ? 0 : Math.min(card.listHeight, parent.height)
                    width: card.splitPreview ? 1 : parent.width
                    height: card.splitPreview ? parent.height : 1
                    color: card.line
                }
                Loader {
                    active: card.showingPreview
                    x: card.splitPreview ? appList.width + 13 : 0
                    y: card.splitPreview ? card.listPadding : Math.min(card.listHeight, parent.height)
                    width: Math.max(0, parent.width - x)
                    height: Math.max(0, parent.height - y - card.listPadding)
                    sourceComponent: UniversalPreview {
                        result: launcherWindow.selectedResult
                        exclusions: launcherWindow.store?.excludedPaths || []
                        onClosed: { launcherWindow.previewOpen = false; searchInput.forceActiveFocus(); }
                    }
                }
            }

            Rectangle {
                x: 1
                y: resultsBody.y + resultsBody.height
                width: card.width - 2
                height: 1
                color: card.line
            }

            RowLayout {
                x: card.inset + 3
                y: card.height - card.footerHeight
                width: card.width - 2 * x
                height: card.footerHeight
                spacing: Tokens.spaceSm

                ShortcutHint {
                    visible: launcherWindow.appMode && !card.status && card.width >= 385
                    text: qsTr("Sources")
                    keys: "Tab"
                    onClicked: scopePicker.popup.open()
                }
                LauncherLabel {
                    text: card.status
                    color: card.muted
                    font.pixelSize: Tokens.textSmall
                }
                ShortcutHint {
                    visible: !card.status && launcherWindow.previewAvailable && !card.previewIsPrimary && card.width >= 485
                    text: card.showingPreview ? qsTr("Hide preview") : qsTr("Preview")
                    keys: "Ctrl+Space"
                    onClicked: launcherWindow.togglePreview(launcherWindow.selectedResult)
                }
                ShortcutHint {
                    visible: !card.status && launcherWindow.canOpenActions(launcherWindow.selectedResult)
                        && !launcherWindow.contextApp && card.width >= 410
                    text: qsTr("Actions")
                    keys: "Ctrl+K"
                    onClicked: launcherWindow.openContext(launcherWindow.selectedResult)
                }
                ShortcutHint {
                    visible: !card.status && (card.width >= 510 || !launcherWindow.selectedResult)
                    text: launcherWindow.contextApp || card.showingPreview ? qsTr("Back") : qsTr("Close")
                    keys: "Esc"
                    onClicked: {
                        if (launcherWindow.contextApp) launcherWindow.backFromActions();
                        else if (launcherWindow.previewOpen) launcherWindow.previewOpen = false;
                        else launcherWindow.dismiss();
                    }
                }
                ShortcutHint {
                    visible: !!launcherWindow.selectedResult && (enabled || !!launcherWindow.feedback)
                    enabled: !!launcherWindow.selectedResult && !launcherWindow.selectedResult.disabled
                    text: launcherWindow.selectedResult
                        ? launcherWindow.actionLabel(launcherWindow.selectedResult).replace(/^↵\s*/, "") : ""
                    keys: "↵"
                    onClicked: launcherWindow.launchSelected()
                }
            }
        }
    }
}
