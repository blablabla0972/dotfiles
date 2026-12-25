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
    property var closingSnapshot: null

    onClosingChanged: {
        if (!visible) return;
        if (closing) fade.stop();
        else resultsBody.sync();
        reveal.retarget();
    }
    onReducedMotionChanged: {
        if (!visible || !reducedMotion) return;
        resultsBody.settle();
        reveal.retarget();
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
        "?": [qsTr("Shortcuts"), qsTr("Search shortcuts by name or key")],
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
    signal settingRequested(string route)
    property bool browseAll: false
    readonly property bool homeMode: appMode && !query && !browseAll && selectedCategory === "All"
    readonly property string searchHint: modes[activeRequest.scope === "calculator" ? "=" : mode]?.[1]
        ?? (activeRequest.scope === "web" ? qsTr("Search the web")
        : Search.bySource[activeRequest.scope] ? qsTr("Search %1").arg(categoryLabel(activeRequest.scope).toLowerCase())
        : qsTr("Search apps, files and windows, or type > for commands"))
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
    readonly property bool outlineIcons: Qt.fontFamilies().includes("Phosphor")
    readonly property string interfaceIconFont: outlineIcons ? "Phosphor" : Tokens.iconFamily
    readonly property var iconGlyphs: ({
        search: "\ue30c", back: "\ue058", clear: "\ue4f6", chevron: "\ue136",
        star: "\ue46a", action: "\ue2de",
        "system-run": "\ue5de", "document-open": "\ue5de", "document-preview": "\ue220",
        "document-new": "\ue236", "document-open-recent": "\ue1a0", "document-edit": "\ue3b4",
        "text-x-generic": "\ue23a", "accessories-text-editor": "\ue3b4",
        "accessories-calculator": "\ue538", "utilities-terminal": "\ueae8",
        "utilities-system-monitor": "\ue150", "package-x-generic": "\ue390",
        "applications-graphics": "\ue6c8", "preferences-system": "\ue270",
        folder: "\ue24a", "folder-open": "\ue256", "edit-copy": "\ue1cc",
        "edit-paste": "\ue196", "edit-delete": "\ue4a6", "bookmark-new": "\ue0ea",
        window: "\ue5da", "window-close": "\ue4f6", "view-grid": "\ue464",
        "view-list": "\ue0f6", "list-add": "\ue2f8", "web-browser": "\ue288"
    })
    property var contextApp: null
    property var searchReturn: null
    property var actionPages: []
    readonly property var actionPage: actionPages[actionPages.length - 1] ?? null
    readonly property var actionTarget: actionPage?.target ?? contextApp
    readonly property bool editingLink: actionPage?.kind === "quicklink"
    readonly property bool manageLinks: activeRequest.scope === "links" && sources.enabled("links")
        && !!store?.ready && !!store?.writable
    readonly property string editedLink: editingLink ? actionTarget.target || "" : ""
    readonly property bool linkValid: editingLink && !!editLinkName.text.trim()
        && !!Search.quicklinkTarget(editLinkAddress.text)
    property int actionRevision: 0
    property int session: 0
    property string feedback: ""
    signal quickActionRequested(string action, real argument)
    signal copyResultRequested(string result, string expression)

    component LauncherMotion: NumberAnimation {
        property bool animateChanges: launcherWindow.visible && !launcherWindow.reducedMotion
        readonly property bool frozen: launcherWindow.closing
        property bool ready: false

        function update(): void {
            if (!ready) return;
            stop();
            if (frozen || target[property] === to) return;
            if (animateChanges && (target as Item).visible) start();
            else target[property] = to;
        }

        onToChanged: update()
        onFrozenChanged: update()
        onAnimateChangesChanged: if (!animateChanges) update()
        Component.onCompleted: {
            target[property] = to;
            ready = true;
        }
    }

    // The current Reply runtime cannot register new inline type names during
    // a watched reload. Use existing labels and local rectangles for variants.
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
        active: launcherWindow.visible && !launcherWindow.closing && (launcherWindow.calculatorMode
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

    readonly property alias searchSources: sources
    UniversalSources {
        id: sources
        // Keep the current result identities through a reversal. File previews close separately.
        active: launcherWindow.visible && launcherWindow.universalMode
        warm: launcherWindow.visible && !launcherWindow.closing
        search: launcherWindow.mode === "?" ? {scope: "shortcuts", query: launcherWindow.query.slice(1).trim()}
            : launcherWindow.activeRequest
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
        sources: launcherWindow.searchSources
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
        selectedKey = resultKey(filteredApps[selectedIndex]);
        if (appList && !closing && !resultsBody.switching) appList.positionViewAtBeginning();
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
        const item = displayedRows[index];
        if (!item) return "";
        const page = resultsBody.page;
        if (page.context) return "";
        if (page.mode === ":") {
            if (!page.allActions) return index ? "" : qsTr("Actions");
            return displayedRows[index - 1]?.category === item.category ? "" : item.category || "";
        }
        if (page.mode) return index === 0 && item.kind === "history" ? qsTr("History") : "";
        if (index === 0 && page.topHit) return qsTr("Top Hit");
        const kind = entry => entry?.kind === "quick-action" ? "actions" : entry?.kind || "apps";
        const group = kind(item);
        if (index > 0 && !(index === 1 && page.topHit) && group === kind(displayedRows[index - 1])) return "";
        if (group === "actions") return qsTr("Actions");
        if (index === 0 && page.home) return qsTr("Suggested");
        return group === "apps" && !Search.bySource[page.category] && page.category !== "All"
            ? categoryLabel(page.category) : categoryLabel(group);
    }

    readonly property bool topHit: universalMode && !activeRequest.scope
        && filteredApps.length > 0 && (["calculator", "units", "colors"].includes(filteredApps[0].kind)
            || LauncherSearch.normalize(filteredApps[0].name) === LauncherSearch.normalize(activeRequest.query))

    // Filter desktop entries based on search query and category
    readonly property var allApps: DesktopEntries.applications ? DesktopEntries.applications.values : []
    readonly property var indexedApps: sharedIndex ?? LauncherSearch.indexApps(allApps)
    readonly property var categoryApps: selectedCategory === "All" || Search.bySource[selectedCategory] ? indexedApps
        : indexedApps.filter(record => LauncherSearch.matchesCategory(record.app, selectedCategory))
    readonly property var alphabeticalApps: categoryApps.slice()
        .sort((a, b) => a.order - b.order).map(record => record.app)
    readonly property var zeroStateApps: {
        if (!sources.enabled("apps")) return [];
        const byId = new Map(alphabeticalApps.map(app => [app.id, app]));
        // LauncherStore already keeps recents in MRU order. Re-sorting by total
        // frequency makes stale, frequently-used apps displace what was opened last.
        const recent = (store?.recents || []).slice();
        let priority = (store?.favorites || []).concat(recent).filter(id => byId.has(id));
        if (!priority.length && selectedCategory === "All")
            priority = ["firefox", "org.mozilla.firefox", "org.kde.dolphin", "thunar",
                "kitty", "Alacritty", "org.gnome.Nautilus", "code"].filter(id => byId.has(id));
        const ordered = new Set(priority);
        return Array.from(ordered, id => byId.get(id)).concat(alphabeticalApps.filter(app => !ordered.has(app.id)));
    }
    readonly property var rankedApps: {
        const {scope, query} = activeRequest;
        if (!query || mode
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
    readonly property var actionRows: {
        if (!actionTarget || editingLink) return [];
        if (actionPage?.kind === "workspaces") return universalActions.workspaceActions(actionTarget);
        if (actionPage?.kind === "windows") return universalActions.windowChoices(actionTarget);
        if (actionPage?.kind === "open-with") return universalActions.associatedApps(actionTarget);
        return universalActions.entries(actionTarget);
    }
    readonly property var filteredApps: contextApp ? Search.filterActions(actionRows, actionInput.text) : searchResults
    readonly property var displayedRows: resultsBody.page.rows
    readonly property int homeTileCount: homeMode && zeroStateApps.slice(0, 6).every(app => !!app.icon)
        ? Math.min(6, zeroStateApps.length) : 0
    readonly property var homeTileApps: homeMode ? zeroStateApps.slice(0, homeTileCount) : []
    readonly property int homeListOffset: homeMode && homeTileCount > 2 ? homeTileCount : 0
    readonly property var searchResults: {
        if (calculatorMode) {
            const history = store?.calculations || [];
            if (!calculationRow.expression && history.length) return history.map(entry => ({
                kind: "history", name: entry.value, comment: entry.expression, expression: entry.expression
            }));
            return [calculationRow];
        }
        if (mode === "?") return sources.shortcutRows;
        if (actionsMode) return QuickActions.findActions(query.slice(1), actionStatuses, actionAvailability);
        const focusActions = !mode && QuickActions.focusActions(query);
        if (focusActions) return focusActions;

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
            if (!homeMode) return zeroStateApps;
            if (!sources.enabled("system")) return zeroStateApps.slice(0, 9);
            const pinned = (store?.pinnedActions || []).map(id =>
                QuickActions.findActions(id, actionStatuses, actionAvailability)[0]).filter(item => item && !item.disabled);
            const suggested = zeroStateApps.slice(0, pinned.length ? 7 - pinned.length : 9);
            if (!zeroStateApps.length || pinned.some(item => item.action === "system")) return suggested.concat(pinned);
            return suggested.concat(pinned, QuickActions.findActions("system", actionStatuses, actionAvailability)
                .filter(item => item.action === "system"));
        }

        if (universalMode) {
            const request = activeRequest;
            if (request.scope && request.scope !== "path" && request.scope !== "url" && !sources.enabled(request.scope)) return [];
            if (request.scope === "apps" && !request.query) return zeroStateApps;
            return Search.merge(sources.matches(rankedApps), request.scope, request.query);
        }
        return rankedApps.map(match => match.item);
    }

    function toggle(): void {
        if (closing) {
            session++;
            activationGuard.stop();
            if (contextApp) closeContext();
            feedback = "";
            closing = false;
            closingSnapshot = null;
            Qt.callLater(syncSelection);
            searchInput.forceActiveFocus();
        } else if (visible) dismiss();
        else visible = true;
    }

    function dismiss(): void {
        if (!visible || closing) return;
        cancelConfirmation();
        closingSnapshot = {page: resultsBody.page, index: appList.currentIndex, status: card.status};
        closing = true;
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
        const entry = { command: [terminal, "-e", "bash", "-c", cmd] };
        universalActions.startApplication(LaunchCommand.launchContext(entry, terminal, Quickshell.env("HOME")), "");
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
        return !!app && !app.disabled && (!app.kind || !!app.universal
            || (app.kind === "quick-action" && store?.writable && QuickActions.pinnable(app.action)));
    }

    function openContext(app): void {
        if (contextApp) { closeContext(); return; }
        if (app && app === selectedResult && selectedKey && resultKey(app) !== selectedKey) {
            app = filteredApps.find(row => resultKey(row) === selectedKey);
            if (!app) return;
            syncSelection();
        }
        if (!app && manageLinks)
            app = Search.result("links", "manage", qsTr("Quicklinks"), "");
        if (closing || !canOpenActions(app)) return;
        cancelConfirmation();
        searchReturn = {selection: selectionSnapshot(), preview: previewOpen};
        actionPages = [];
        previewOpen = false;
        actionInput.clear();
        contextApp = app;
        resetSelection();
        actionInput.forceActiveFocus();
    }

    function selectionSnapshot(): var {
        return {key: resultKey(selectedResult), index: selectedIndex, scroll: appList.contentY - appList.originY};
    }

    function restoreSelection(snapshot): void {
        if (!snapshot) { resetSelection(); return; }
        const row = filteredApps.findIndex(item => resultKey(item) === snapshot.key);
        selectedIndex = row >= 0 ? row : Math.min(snapshot.index, filteredApps.length - 1);
        selectedKey = resultKey(filteredApps[selectedIndex]);
        if (row < 0) return;
        const revision = actionRevision;
        Qt.callLater(() => {
            if (closing || !visible || revision !== actionRevision || selectedKey !== snapshot.key) return;
            if (resultsBody.switching) resultsBody.pendingScroll = snapshot.scroll;
            else resultsBody.restoreScroll(snapshot.scroll);
        });
    }

    function closeContext(): void {
        if (!contextApp) return;
        cancelConfirmation();
        const previous = searchReturn;
        contextApp = null;
        actionPages = [];
        searchReturn = null;
        restoreSelection(previous?.selection);
        previewOpen = !!previous?.preview && previewAvailable;
        searchInput.forceActiveFocus();
    }

    function enterActionPage(kind: string, target = actionTarget): void {
        cancelConfirmation();
        actionPages = actionPages.concat({kind, target, query: actionInput.text, selection: selectionSnapshot()});
        actionInput.clear();
        resetSelection();
        if (kind !== "quicklink") actionInput.forceActiveFocus();
    }

    function backFromActions(): void {
        if (!actionPage) { closeContext(); return; }
        cancelConfirmation();
        const previous = actionPage;
        actionPages = actionPages.slice(0, -1);
        actionInput.text = previous.query;
        restoreSelection(previous.selection);
        actionInput.forceActiveFocus();
    }

    function selectMode(prefix: string): void {
        if (contextApp) closeContext();
        searchInput.text = prefix;
        searchInput.cursorPosition = prefix.length;
        searchInput.forceActiveFocus();
    }

    function beginQuicklink(link): void {
        if (!store?.ready || !store.writable) return;
        enterActionPage("quicklink", link ? Object.assign({}, actionTarget, link) : {
            name: qsTr("Quicklinks"), icon: "bookmark-new"
        });
        editLinkName.text = link?.name || "";
        editLinkAddress.text = link?.target || "";
        editLinkName.forceActiveFocus();
        editLinkName.selectAll();
    }

    function saveEditedLink(): void {
        if (!linkValid) return;
        if (!store?.saveQuicklink(editLinkName.text, editLinkAddress.text, editedLink)) {
            feedback = qsTr("The address is already saved or the link is unavailable.");
            return;
        }
        backFromActions();
        feedback = qsTr("Saved to Quicklinks");
    }

    function runContextQuickAction(action): void {
        const latest = QuickActions.findActions(action.action, actionStatuses, actionAvailability)[0];
        if (latest?.action !== action.action || latest.disabled || activationGuard.running) return;
        activationGuard.restart();
        closeContext();
        quickActionRequested(latest.action, latest.argument ?? 0);
    }

    function handleKey(event): void {
        const field = contextApp ? actionInput : searchInput;
        if (field.inputMethodComposing) return;
        const {key, modifiers, isAutoRepeat} = event;
        if (field.consumeImeShortcut(event)) {
            event.accepted = true;
            return;
        }
        if (!contextApp && card.showingPreview && !modifiers) {
            if (key === Qt.Key_Space) {
                previewOpen = false;
                event.accepted = true;
                return;
            }
            // A navigation key can arrive before the outgoing list has faded.
            if (resultsBody.switching && [Qt.Key_Left, Qt.Key_Right, Qt.Key_PageUp, Qt.Key_PageDown].includes(key))
                resultsBody.settle();
            if (previewLoader.pane?.navigateKey(key)) {
                event.accepted = true;
                return;
            }
        }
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
            if (!appMode || contextApp) return;
            cycleCategory(key === Qt.Key_Backtab || (modifiers & Qt.ShiftModifier) ? -1 : 1);
            break;
        default:
            if (key === Qt.Key_A && modifiers & Qt.AltModifier && homeMode) browseAll = true;
            else if (modifiers & Qt.ControlModifier) {
                if (key === Qt.Key_K) { if (!isAutoRepeat) openContext(selectedResult); }
                else if (key === Qt.Key_Space) { if (!isAutoRepeat) togglePreview(selectedResult); }
                else if (key === Qt.Key_P && appMode) { if (!isAutoRepeat) toggleFavorite(selectedResult); }
                else if (key === Qt.Key_N && filteredApps.length)
                    selectedIndex = Math.min(filteredApps.length - 1, selectedIndex + 1);
                else return;
            } else if (key === Qt.Key_Right && !modifiers && searchInput.cursorPosition === searchInput.length
                    && ["path", "folders"].includes(activeRequest.scope) && selectedResult?.directory)
                selectMode(selectedResult.path.replace(/\/$/, "") + "/");
            else return;
        }
        event.accepted = true;
    }

    function actionLabel(item): string {
        if (item.route === "keyboard#shortcuts") return qsTr("↵ Open settings");
        if (item.kind === "history") return "↵ Reuse";
        if (calculatorMode) return "↵ Copy";
        if (item.confirm) return pendingConfirmation === confirmationKey(resultKey(item)) ? "↵ Confirm" : "↵ Review";
        if (item.label) return "↵ " + item.label;
        if (previewOpen && (item.kind === "packages" || item.kind === "system")) return qsTr("↵ Hide preview");
        return item.perform || item.kind === "command" || actionsMode ? "↵ Run" : universalActions.primaryLabel(item);
    }

    function cancelConfirmation(): void {
        if (pendingConfirmation) feedback = "";
        confirmationExpiry.stop();
        actionRevision++;
    }

    function confirmationKey(key): string {
        return JSON.stringify([session, actionRevision, resultKey(actionTarget), key]);
    }

    function needsConfirmation(key, message): bool {
        const identity = confirmationKey(key);
        if (pendingConfirmation === identity) {
            confirmationExpiry.stop();
            feedback = "";
            return false;
        }
        confirmationExpiry.key = identity;
        feedback = message;
        confirmationExpiry.restart();
        return true;
    }

    function launchSelected(): void {
        // An asynchronous result can re-order the list before the next layout pass.
        if (selectedKey && resultKey(selectedResult) !== selectedKey) {
            const present = filteredApps.some(row => resultKey(row) === selectedKey);
            syncSelection();
            if (!present) return;
        }
        const item = selectedResult;
        if (!visible || closing || !item || item.disabled) return;
        if (card.showingPreview && item.path) {
            if (resultsBody.switching || previewLoader.pane?.result !== item) resultsBody.settle();
            if (!previewLoader.pane?.previewAllowed || previewLoader.pane.result !== item) return;
        }
        const guarded = item.kind === "calculator" || item.kind === "quick-action";
        if (guarded && activationGuard.running) return;
        if (item.confirm && needsConfirmation(resultKey(item),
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
        const entry = desktopAction ? {command: item.command, runInTerminal: app.runInTerminal,
            workingDirectory: app.workingDirectory} : app;
        const command = LaunchCommand.launchContext(entry, Quickshell.env("TERMINAL"), Quickshell.env("HOME"));
        try {
            if (command) return universalActions.startApplication(command, app.id);
            else item.execute();
        } catch (error) {
            feedback = qsTr("Could not launch application");
            return;
        }
        // Native D-Bus-only activation does not acknowledge a successful start.
        dismiss();
    }

    function resultKey(item): string {
        if (item?.path) return "path:" + item.path;
        if (item?.action) return "quick:" + item.action + ":" + (item.argument ?? "");
        if (item?.id) return (item.kind || "apps") + ":" + item.id;
        return item?.kind === "history" ? "history:" + item.expression : "";
    }

    function iconSource(icon: string): string {
        if (!icon) return "";
        return icon.includes("/") ? icon : Quickshell.iconPath(icon, true);
    }

    function outlineIcon(item): string {
        if (!outlineIcons || !item?.kind || item.kind === "emoji" || item.swatch) return "";
        const glyph = iconGlyphs[item.icon];
        if (item.kind === "desktop-action") {
            const id = item.id || "";
            if (id === "favorite") return iconGlyphs.star;
            if (id.startsWith("window:")) return iconGlyphs.window;
            if (typeof glyph === "string") return glyph;
            return id.startsWith("copy-") ? iconGlyphs["edit-copy"] : iconGlyphs.action;
        }
        return item.kind !== "windows" && typeof glyph === "string" ? glyph : "";
    }

    function togglePreview(item): void {
        if (universalActions.canPreview(item)) previewOpen = !previewOpen;
    }

    onFilteredAppsChanged: Qt.callLater(syncSelection)

    function syncSelection(): void {
        if (closing) return;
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
        cancelConfirmation();
        if (resultsBody) resultsBody.pendingScroll = -1;
        if (appList && !closing && !resultsBody.switching && selectedIndex >= 0 && selectedIndex < filteredApps.length) {
            const row = selectedIndex - homeListOffset;
            if (row >= 0) appList.positionViewAtIndex(row, ListView.Contain);
        }
    }
    onSelectedKeyChanged: cancelConfirmation()
    onSelectedCategoryChanged: cancelConfirmation()

    onVisibleChanged: {
        cancelConfirmation();
        closing = false;
        closingSnapshot = null;
        if (visible) {
            session++;
            activationGuard.stop();
            universalActions.captureOrigin();
            contextApp = null;
            actionPages = [];
            searchReturn = null;
            previewOpen = false;
            selectedKey = "";
            browseAll = false;
            searchText = "";
            feedback = "";
            selectedCategory = "All";
            resetSelection();
            searchInput.forceActiveFocus();
        } else previewOpen = false;
        resultsBody.settle();
        reveal.retarget();
    }

    component SearchInput: TextField {
        id: field

        property int imeShortcut: 0
        property var pendingEnter: null
        onInputMethodComposingChanged: {
            pendingEnter = null;
            imeShortcut = 0;
            commitGuard.settled = false;
            if (inputMethodComposing) commitGuard.stop();
            else if (activeFocus) {
                commitGuard.restart();
                Qt.callLater(() => commitGuard.settled = true);
            }
        }
        onActiveFocusChanged: if (!activeFocus) {
            commitGuard.stop();
            imeShortcut = 0;
            pendingEnter = null;
        }
        Keys.onReleased: event => {
            const enter = pendingEnter;
            if (event.isAutoRepeat && enter && event.key === enter.key && event.nativeScanCode === enter.scan) return;
            pendingEnter = null;
            if (event.isAutoRepeat) return;
            // A letter can be released after its commit. A separate Space,
            // number or shortcut release finishes the IME interaction.
            if (event.key < Qt.Key_A || event.key > Qt.Key_Z) commitGuard.stop();
            if (enter && activeFocus && !inputMethodComposing && event.key === enter.key
                    && event.nativeScanCode === enter.scan && !(event.modifiers & ~Qt.KeypadModifier)
                    && enter.revision === launcherWindow.actionRevision && enter.item === launcherWindow.selectedResult)
                launcherWindow.launchSelected();
        }

        function consumeImeShortcut(event): bool {
            const { key, isAutoRepeat } = event;
            if (isAutoRepeat && key === imeShortcut) return true;
            pendingEnter = null;
            imeShortcut = 0;
            if (!commitGuard.running) return false;
            commitGuard.stop();
            if (![Qt.Key_Return, Qt.Key_Enter, Qt.Key_Escape, Qt.Key_Tab, Qt.Key_Backtab,
                    Qt.Key_Up, Qt.Key_Down, Qt.Key_Right].includes(key)) return false;
            imeShortcut = key;
            // A mouse commit has no key release. Accept a later, independent
            // Return only on a matching native pair. Fcitx forwards one half
            // with scan code zero, including when a held Return starts repeating.
            if (commitGuard.settled && (key === Qt.Key_Return || key === Qt.Key_Enter) && !isAutoRepeat
                    && !(event.modifiers & ~Qt.KeypadModifier) && event.nativeScanCode && launcherWindow.selectedResult)
                pendingEnter = {key, scan: event.nativeScanCode, item: launcherWindow.selectedResult, revision: launcherWindow.actionRevision};
            return true;
        }

        Timer {
            id: commitGuard
            property bool settled: false
            interval: 1000 // Fcitx can defer a held Return until the first repeat (~500 ms).
        }

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.fillHeight: true
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textTitle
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
    }

    component ShortcutHint: T.AbstractButton {
        id: hint

        required property string keys
        property bool primary: false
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
            color: !hint.enabled ? "transparent"
                : hint.down ? Qt.tint(card.selectionFill, Qt.alpha(card.foreground, 0.10))
                : hint.primary ? hint.hovered ? Qt.tint(card.selectionFill, Qt.alpha(card.foreground, 0.04))
                    : card.selectionFill
                : hint.hovered ? card.hoverFill : "transparent"
            Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
        }
        contentItem: Row {
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: hint.text
                color: hint.enabled && hint.primary ? card.foreground : card.muted
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
            Rectangle {
                width: Math.max(21, keyText.implicitWidth + 10)
                height: 20
                radius: 5
                color: hint.enabled ? card.hoverFill : "transparent"
                border.color: card.line
                Text {
                    id: keyText
                    anchors.centerIn: parent
                    text: hint.keys
                    color: hint.enabled ? card.foreground : card.muted
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
            }
        }
    }

    // Backdrop Scrim catches clicks outside the palette while it owns keyboard focus.
    Item {
        id: scrim
        Accessible.role: Accessible.Pane
        Accessible.name: qsTr("Application launcher")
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
            readonly property color line: Qt.alpha(foreground, Tokens.dark ? 0.08 : 0.10)
            readonly property color hoverFill: Qt.alpha(foreground, Tokens.dark ? 0.06 : 0.06)
            readonly property color selectionFill: Qt.tint(surface, Qt.alpha(Tokens.accent_focus, Tokens.dark ? 0.11 : 0.08))
            readonly property int headerHeight: 56
            readonly property int footerHeight: 43
            readonly property int rowHeight: 44
            readonly property int headingHeight: 25
            readonly property int inset: Tokens.spaceMd
            readonly property int listPadding: 5
            readonly property bool showingPreview: launcherWindow.previewOpen
                && launcherWindow.previewAvailable && !launcherWindow.contextApp
            readonly property bool previewIsPrimary: ["packages", "system"].includes(launcherWindow.selectedResult?.kind)
            readonly property bool splitPreview: resultsBody.page.preview && width >= 536
            readonly property bool searching: launcherWindow.contextApp ? !!universalActions.actionLoading
                : (launcherWindow.universalMode || launcherWindow.mode === "?") && sources.loading
            property bool slowSearch: false
            readonly property bool showEmpty: !launcherWindow.filteredApps.length
                && (!!launcherWindow.contextApp || !!launcherWindow.query || !!sources.error || searching)
            readonly property string emptyText: !showEmpty || (searching && !slowSearch) ? ""
                : launcherWindow.contextApp
                ? (searching ? qsTr("Checking available actions…")
                    : universalActions.actionError || (actionInput.length
                        ? qsTr("No matching actions") : qsTr("No actions available")))
                : searching ? qsTr("Searching…")
                : sources.error || (launcherWindow.actionsMode ? qsTr("No matching actions")
                    : !launcherWindow.activeRequest.query ? launcherWindow.searchHint : qsTr("No matching results"))
            readonly property string status: launcherWindow.closing && launcherWindow.closingSnapshot
                ? launcherWindow.closingSnapshot.status : launcherWindow.feedback
                || (launcherWindow.contextApp && launcherWindow.store?.saveFailed ? qsTr("Launcher state could not be saved") : "")
                || (!launcherWindow.contextApp && appList.rowCount ? sources.error : "")
                || (slowSearch && appList.rowCount ? qsTr("Searching…") : "")
            readonly property string scope: launcherWindow.mode || (launcherWindow.activeRequest.explicit
                ? launcherWindow.activeRequest.scope
                : launcherWindow.browseAll && !launcherWindow.query && launcherWindow.selectedCategory === "All"
                ? "browse" : launcherWindow.selectedCategory)
            readonly property var scopes: ["All"].concat(launcherWindow.homeMode || scope === "browse" ? ["browse"] : [],
                launcherWindow.categories.slice(1), Object.keys(launcherWindow.modes))
            readonly property int actionHeaderHeight: resultsBody.page.context ? 36 : 0
            readonly property int homeTileHeight: launcherWindow.homeTileCount ? 104 : 0
            readonly property real listHeight: {
                if (resultsBody.page.editing) return 96;
                if (launcherWindow.homeMode) {
                    const homeRows = Math.min(appList.rowCount, 7);
                    let homeSize = homeTileHeight + homeRows * rowHeight + 2 * listPadding;
                    for (let i = 0; i < homeRows; i++)
                        if (launcherWindow.groupLabel(i + launcherWindow.homeListOffset)) homeSize += headingHeight;
                    return homeSize;
                }
                const rows = Math.min(appList.rowCount, 7);
                if (!rows) return resultsBody.page.empty ? 60 : 0;
                let size = rows * rowHeight + 2 * listPadding;
                for (let i = 0; i < rows; i++)
                    if (launcherWindow.groupLabel(i)) size += headingHeight;
                return size;
            }
            readonly property real viewportHeight: parent.height || Screen.height
            readonly property real availableBodyHeight: Math.max(0, viewportHeight - y - headerHeight - footerHeight - 16)
            readonly property real listViewport: Math.min(listHeight, resultsBody.page.preview && !splitPreview
                ? Math.max(0, availableBodyHeight - Math.min(216, availableBodyHeight / 2))
                : availableBodyHeight - actionHeaderHeight)
            property real bodyHeight: 0
            property real openProgress: 0
            // Overshoot only the shape. At rest the transform is exactly the identity.
            readonly property real lift: (1 - openProgress) * (1 - 2 * openProgress)
            readonly property real stretch: Math.max(-0.01, Math.min(0.01, reveal.velocity * 0.00055))
                * 4 * openProgress * (1 - openProgress)

            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.round(Math.min(194, Math.max(12, viewportHeight / 8)))
            width: Math.max(0, Math.min(800, (parent.width || Screen.width) - 32))
            height: headerHeight + bodyHeight + footerHeight
            enabled: !launcherWindow.closing
            onEnabledChanged: if (!enabled) scopePicker.popup.close()
            opacity: openProgress
            transform: [
                Scale {
                    origin.x: card.width / 2
                    xScale: 1 - 0.03 * card.lift - card.stretch
                    yScale: 1 - 0.03 * card.lift + card.stretch
                },
                Translate { y: -10 * card.lift }
            ]

            onSearchingChanged: slowSearch = false
            Timer { interval: 140; running: card.searching; onTriggered: card.slowSearch = true }

            LauncherMotion {
                target: card
                property: "bodyHeight"
                to: Math.min(card.availableBodyHeight, card.actionHeaderHeight + (resultsBody.page.preview
                    ? card.splitPreview ? Math.max(272, card.listHeight) : card.listHeight + 216 : card.listHeight))
                duration: resultsBody.opacity < 1 ? 100 : Tokens.fastMotion
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.22, 0.64, 0.24, 1, 1, 1]
            }
            NumberAnimation {
                id: reveal
                target: reveal
                property: "phase"
                from: 0
                to: 1
                property real phase: 0
                property real goal: 0
                property real offset: 0
                property real slope: 0
                property real velocity: 0

                function retarget(): void {
                    stop();
                    goal = launcherWindow.visible && !launcherWindow.closing ? 1 : 0;
                    offset = card.openProgress - goal;
                    if (!launcherWindow.visible || launcherWindow.reducedMotion || !offset) {
                        velocity = 0;
                        card.openProgress = goal;
                        if (launcherWindow.closing) launcherWindow.visible = false;
                        return;
                    }
                    const full = Tokens.fastMotion;
                    duration = Math.max(48, Math.round(full * Math.sqrt(Math.abs(offset))));
                    // Match the incoming velocity on a turn. Seed only a fresh departure.
                    const speed = velocity || (goal ? 15 : -18);
                    slope = 5 * offset + speed * duration / 1000;
                    start();
                }

                onPhaseChanged: {
                    // (offset + slope*t) * (1-t)^5 ends at rest, independent of frame rate.
                    const u = 1 - phase;
                    const u4 = u * u * u * u;
                    const distance = offset + slope * phase;
                    card.openProgress = Math.max(0, Math.min(1, goal + distance * u4 * u));
                    velocity = (slope * u - 5 * distance) * u4 * 1000 / duration;
                }
                onFinished: if (launcherWindow.closing) launcherWindow.visible = false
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
                color: card.surface
                border.color: card.line
                antialiasing: true
            }

            Rectangle {
                id: headerSurface
                x: card.inset - 2
                y: card.headerHeight - 1
                width: card.width - 2 * x
                height: 1
                color: card.line
            }

            RowLayout {
                id: searchRow
                x: card.inset + 6
                width: card.width - 2 * x
                height: card.headerHeight
                spacing: Tokens.spaceSm

                Text {
                    visible: !launcherWindow.contextApp
                    Layout.preferredWidth: 26
                    horizontalAlignment: Text.AlignHCenter
                    text: launcherWindow.outlineIcons ? launcherWindow.iconGlyphs.search : "󰍉"
                    font.family: launcherWindow.interfaceIconFont
                    font.pixelSize: 20
                    color: card.muted
                }
                ToolButton {
                    visible: !!launcherWindow.contextApp
                    Layout.preferredWidth: 26
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Back")
                    contentItem: Text {
                        text: launcherWindow.outlineIcons ? launcherWindow.iconGlyphs.back : "󰁍"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.family: launcherWindow.interfaceIconFont
                        font.pixelSize: 19
                        color: card.foreground
                    }
                    background: null
                    onClicked: launcherWindow.backFromActions()
                }
                SearchInput {
                    id: searchInput
                    visible: !launcherWindow.contextApp
                    placeholderText: launcherWindow.searchHint
                    onTextChanged: {
                        launcherWindow.cancelConfirmation();
                        if (launcherWindow.contextApp) launcherWindow.closeContext();
                        launcherWindow.feedback = "";
                        launcherWindow.resetSelection();
                    }
                    Keys.onPressed: event => launcherWindow.handleKey(event)
                }
                SearchInput {
                    id: actionInput
                    visible: !!launcherWindow.contextApp && !launcherWindow.editingLink
                    placeholderText: qsTr("Search actions")
                    onTextChanged: {
                        launcherWindow.cancelConfirmation();
                        launcherWindow.feedback = "";
                        if (launcherWindow.contextApp) launcherWindow.resetSelection();
                    }
                    Keys.onPressed: event => launcherWindow.handleKey(event)
                }
                LauncherLabel {
                    visible: launcherWindow.editingLink
                    text: launcherWindow.editedLink ? qsTr("Edit Quicklink") : qsTr("New Quicklink")
                    font.pixelSize: Tokens.textTitle
                }
                ToolButton {
                    id: clearButton
                    readonly property var field: launcherWindow.contextApp ? actionInput : searchInput
                    visible: field.visible && field.length > 0
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 30
                    focusPolicy: Qt.NoFocus
                    Accessible.name: qsTr("Clear search")
                    contentItem: Text {
                        text: launcherWindow.outlineIcons ? launcherWindow.iconGlyphs.clear : "󰅖"
                        color: card.muted
                        font.family: launcherWindow.interfaceIconFont
                        font.pixelSize: 15
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: clearButton.hovered ? card.hoverFill : "transparent"
                        Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
                    }
                    onClicked: { field.clear(); field.forceActiveFocus(); }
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
                        text: launcherWindow.outlineIcons ? launcherWindow.iconGlyphs.chevron : "󰅀"
                        color: card.muted
                        font.family: launcherWindow.interfaceIconFont
                        font.pixelSize: 13
                        rotation: scopePicker.popup.visible ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: launcherWindow.reducedMotion ? 0 : 120 } }
                    }
                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: scopePicker.hovered || scopePicker.popup.visible ? card.selectionFill : "transparent"
                        Behavior on color { ColorAnimation { duration: launcherWindow.reducedMotion ? 0 : 90 } }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: parent.height - Tokens.spaceSm
                            color: card.line
                        }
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

            Item {
                id: resultsBody
                x: card.inset - 2
                y: card.headerHeight
                width: card.width - 2 * x
                height: card.bodyHeight
                clip: true
                transform: Translate { y: 3 * (1 - resultsBody.opacity) }

                // Keep one live search model. Only the list being painted lags a semantic switch.
                readonly property string requested: launcherWindow.contextApp
                    ? "actions/" + (launcherWindow.actionPage?.kind || "")
                    : (launcherWindow.browseAll && card.scope === "All" ? "browse" : card.scope)
                        + (card.showingPreview ? "/preview" : "")
                readonly property var current: ({
                    key: requested, rows: launcherWindow.filteredApps,
                    context: launcherWindow.actionTarget, mode: launcherWindow.mode, category: launcherWindow.selectedCategory,
                    home: launcherWindow.homeMode, topHit: launcherWindow.topHit, allActions: launcherWindow.query === ":",
                    preview: card.showingPreview, editing: launcherWindow.editingLink, action: launcherWindow.actionPage?.kind,
                    empty: card.showEmpty, emptyText: card.emptyText, loading: card.searching
                })
                property var committed: ({key: "All", rows: []})
                readonly property bool switching: committed.key !== requested
                readonly property var page: launcherWindow.closing && launcherWindow.closingSnapshot
                    ? launcherWindow.closingSnapshot.page : committed
                property real pendingScroll: -1

                function restoreScroll(offset: real): void {
                    appList.forceLayout();
                    const maximum = Math.max(0, appList.contentHeight - appList.height);
                    appList.contentY = appList.originY + Math.max(0, Math.min(offset, maximum));
                }

                function commit(): void {
                    committed = current;
                    if (pendingScroll >= 0) restoreScroll(pendingScroll);
                    else if (appList.currentIndex >= 0) appList.positionViewAtIndex(appList.currentIndex, ListView.Contain);
                    pendingScroll = -1;
                }

                function settle(): void {
                    fade.stop();
                    if (switching) commit();
                    else committed = current;
                    opacity = 1;
                }

                function sync(): void {
                    if (launcherWindow.closing) return;
                    if (!launcherWindow.visible || launcherWindow.reducedMotion || !card.openProgress || current.editing) {
                        settle();
                        return;
                    }
                    if (switching && opacity === 0) commit();
                    else if (!switching) committed = current;
                    const goal = switching ? 0 : 1;
                    if (fade.running && fade.to === goal) return;
                    fade.stop();
                    if (opacity === goal) return;
                    fade.to = goal;
                    fade.start();
                }

                onCurrentChanged: {
                    if (launcherWindow.closing) return;
                    // Coalesce derived query and source updates before laying out the list.
                    if (launcherWindow.reducedMotion || !card.openProgress) committed = current;
                    else Qt.callLater(sync);
                }
                onSwitchingChanged: if (switching) appList.lastIndex = appList.currentIndex
                onRequestedChanged: pendingScroll = -1
                NumberAnimation {
                    id: fade
                    target: resultsBody
                    property: "opacity"
                    duration: to ? 80 : 36
                    easing.type: to ? Easing.OutCubic : Easing.InQuad
                    onFinished: if (!to) {
                        resultsBody.commit();
                        resultsBody.sync();
                    }
                }

                RowLayout {
                    visible: !!resultsBody.page.context
                    x: 10
                    width: parent.width - 2 * x
                    height: card.actionHeaderHeight
                    spacing: Tokens.spaceSm

                    Image {
                        id: targetIcon
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        sourceSize: Qt.size(24, 24)
                        readonly property string icon: resultsBody.page.context?.icon || ""
                        readonly property string glyph: launcherWindow.outlineIcon(resultsBody.page.context)
                        source: glyph ? "" : launcherWindow.iconSource(icon)
                        fillMode: Image.PreserveAspectFit
                        Text {
                            anchors.centerIn: parent
                            visible: parent.status !== Image.Ready
                            text: targetIcon.glyph || resultsBody.page.context?.glyph || "󰅂"
                            color: card.muted
                            font.family: targetIcon.glyph ? launcherWindow.interfaceIconFont : Tokens.iconFamily
                            font.pixelSize: 16
                        }
                    }
                    LauncherLabel {
                        text: resultsBody.page.context?.name || ""
                        font.pixelSize: Tokens.textBody
                        font.weight: Font.DemiBold
                        Accessible.role: Accessible.Heading
                    }
                    LauncherLabel {
                        Layout.maximumWidth: parent.width * 0.44
                        horizontalAlignment: Text.AlignRight
                        color: card.muted
                        font.pixelSize: Tokens.textSmall
                        text: resultsBody.page.action === "workspaces" ? qsTr("Move to workspace")
                            : resultsBody.page.action === "windows" ? qsTr("Choose a window")
                            : resultsBody.page.context?.comment || resultsBody.page.context?.genericName || ""
                        visible: !!text
                    }
                }
                ListView {
                    id: appList
                    visible: !resultsBody.page.editing
                    y: card.actionHeaderHeight + card.listPadding + card.homeTileHeight
                    width: card.splitPreview ? Math.round(resultsBody.width * 0.53) - 6 : resultsBody.width
                    // Clip the list during resize without re-laying out its delegates on each frame.
                    height: Math.max(0, card.listViewport - 2 * card.listPadding - card.homeTileHeight)
                    readonly property int rowCount: Math.max(0, launcherWindow.displayedRows.length - launcherWindow.homeListOffset)
                    // Resolve the first icon URL before opening, without creating a hidden delegate.
                    readonly property string firstIcon: launcherWindow.iconSource(launcherWindow.displayedRows[launcherWindow.homeListOffset]?.icon || "")
                    model: ScriptModel { values: Array.from({length: appList.rowCount}, (_, i) => i) }
                    // Do not invalidate every row and heading when only the selection moves.
                    property int lastIndex: -1
                    // A selected item can load its icon before this monitor ever shows the launcher.
                    currentIndex: !launcherWindow.visible ? -1
                        : launcherWindow.closing && launcherWindow.closingSnapshot ? launcherWindow.closingSnapshot.index
                        : resultsBody.switching ? lastIndex
                        : launcherWindow.selectedIndex < launcherWindow.homeListOffset ? -1
                        : Math.min(rowCount - 1, launcherWindow.selectedIndex - launcherWindow.homeListOffset)
                    enabled: !resultsBody.switching
                    reuseItems: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollIndicator.vertical: ScrollIndicator {}
                    highlightFollowsCurrentItem: false
                    highlight: Rectangle {
                        id: selectionHighlight
                        readonly property var row: appList.currentItem
                        width: appList.width
                        height: card.rowHeight - 2
                        visible: !!row && appList.currentIndex >= 0
                        radius: Tokens.cardRadius - 2
                        color: card.selectionFill
                        Rectangle {
                            x: 5
                            y: (parent.height - height) / 2
                            width: 3
                            height: 18
                            radius: 1.5
                            color: Tokens.accent_focus
                        }
                        LauncherMotion {
                            target: selectionHighlight
                            property: "y"
                            to: selectionHighlight.row ? selectionHighlight.row.y + selectionHighlight.row.topPadding + 1 : 0
                            animateChanges: launcherWindow.visible && !launcherWindow.reducedMotion && resultsBody.opacity > 0
                            duration: 90
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.25, 0.85, 0.24, 1.04, 1, 1]
                        }
                    }
                    delegate: ItemDelegate {
                        id: appDelegate
                        required property int index
                        readonly property var result: launcherWindow.displayedRows[index + launcherWindow.homeListOffset]
                        readonly property string heading: launcherWindow.groupLabel(index + launcherWindow.homeListOffset)
                        readonly property string detail: result?.kind ? result.comment || "" : ""
                        readonly property bool favorite: !resultsBody.page.mode && !resultsBody.page.context
                            && launcherWindow.isFavorite(result)
                        property var pressedResult: null

                        visible: index >= 0 && !!result
                        width: appList.width
                        height: card.rowHeight + topPadding
                        topPadding: heading ? card.headingHeight : 0
                        bottomPadding: 0
                        topInset: topPadding + 1
                        bottomInset: 1
                        leftPadding: 13
                        rightPadding: 12
                        text: result?.name || ""
                        enabled: visible && !result.disabled
                        highlighted: appList.currentIndex === index
                        focusPolicy: Qt.NoFocus
                        Accessible.role: Accessible.ListItem
                        Accessible.selected: highlighted
                        Accessible.description: detail + (favorite ? qsTr(" · Favorite") : "")
                        hoverEnabled: true
                        onPressed: pressedResult = result
                        onCanceled: pressedResult = null
                        onClicked: {
                            const unchanged = !pressedResult || pressedResult === result;
                            pressedResult = null;
                            if (!unchanged || result !== launcherWindow.filteredApps[index + launcherWindow.homeListOffset]) return;
                            launcherWindow.selectedIndex = index + launcherWindow.homeListOffset;
                            launcherWindow.launchSelected();
                        }

                        background: Rectangle {
                            id: rowFeedback
                            radius: Tokens.cardRadius - 2
                            color: card.foreground
                            LauncherMotion {
                                target: rowFeedback
                                property: "opacity"
                                to: appDelegate.down ? 0.12 : appDelegate.hovered && !appDelegate.highlighted ? 0.07 : 0
                                duration: Tokens.pressMotion
                            }
                        }
                        LauncherLabel {
                            x: appDelegate.leftPadding
                            width: appDelegate.availableWidth
                            height: appDelegate.topPadding
                            visible: height > 0
                            text: appDelegate.heading
                            color: card.muted
                            font.pixelSize: Tokens.textSmall
                            font.weight: Font.DemiBold
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 0.6
                            verticalAlignment: Text.AlignVCenter
                            Accessible.role: Accessible.Heading

                            Rectangle {
                                x: Math.min(parent.width, parent.implicitWidth + Tokens.spaceMd)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, parent.width - x)
                                height: 1
                                visible: width > Tokens.spaceMd
                                color: card.line
                            }
                        }
                        contentItem: RowLayout {
                            id: rowContent
                            spacing: 11
                            LauncherMotion {
                                target: rowContent
                                property: "scale"
                                to: appDelegate.down ? 0.986 : 1
                                duration: Tokens.pressMotion
                                easing.type: Easing.OutCubic
                            }

                            Rectangle {
                                id: iconCell
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                radius: 7
                                readonly property string glyph: launcherWindow.outlineIcon(appDelegate.result)
                                color: appDelegate.result?.swatch || (appDelegate.result?.kind && resultIcon.status !== Image.Ready
                                    ? Qt.alpha(card.foreground, 0.065) : "transparent")
                                Image {
                                    id: resultIcon
                                    anchors.fill: parent
                                    asynchronous: true
                                    readonly property string icon: appDelegate.result?.icon || ""
                                    source: iconCell.glyph ? "" : appDelegate.index === 0
                                        ? appList.firstIcon : launcherWindow.iconSource(icon)
                                    sourceSize: Qt.size(Math.ceil(30 * Screen.devicePixelRatio), Math.ceil(30 * Screen.devicePixelRatio))
                                    fillMode: Image.PreserveAspectFit
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: !appDelegate.result?.swatch && resultIcon.status !== Image.Ready
                                    text: iconCell.glyph || appDelegate.result?.glyph
                                        || (resultsBody.page.context ? "󰅂" : "󰀻")
                                    font.family: iconCell.glyph ? launcherWindow.interfaceIconFont : Tokens.iconFamily
                                    font.pixelSize: iconCell.glyph ? 18 : 19
                                    color: iconCell.glyph && appDelegate.highlighted ? card.foreground : card.muted
                                    Accessible.ignored: true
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
                                text: launcherWindow.outlineIcons ? launcherWindow.iconGlyphs.star : "󰐃"
                                color: card.muted
                                font.family: launcherWindow.interfaceIconFont
                                font.pixelSize: 13
                            }
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            enabled: !launcherWindow.contextApp
                            property var candidate: null
                            onPressedChanged: if (pressed) candidate = appDelegate.result
                            onCanceled: candidate = null
                            onTapped: {
                                const unchanged = candidate === appDelegate.result;
                                candidate = null;
                                if (!unchanged || appDelegate.result !== launcherWindow.filteredApps[appDelegate.index + launcherWindow.homeListOffset]) return;
                                launcherWindow.selectedIndex = appDelegate.index + launcherWindow.homeListOffset;
                                launcherWindow.openContext(appDelegate.result);
                            }
                        }
                    }
                }

                Item {
                    id: homeTiles
                    visible: launcherWindow.homeTileCount > 0 && !resultsBody.page.context
                    y: card.actionHeaderHeight
                    width: parent.width
                    height: card.homeTileHeight

                    LauncherLabel {
                        x: 13
                        y: 3
                        width: parent.width - 25
                        height: 18
                        text: qsTr("Suggested")
                        color: card.muted
                        font.pixelSize: Tokens.textSmall
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.6
                        verticalAlignment: Text.AlignVCenter
                        Accessible.role: Accessible.Heading

                        Rectangle {
                            x: Math.min(parent.width, parent.implicitWidth + Tokens.spaceMd)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, parent.width - x)
                            height: 1
                            visible: width > Tokens.spaceMd
                            color: card.line
                        }
                    }

                    Row {
                        x: 16
                        y: 24
                        width: parent.width - 32
                        height: 76
                        spacing: 6
                        Repeater {
                            model: launcherWindow.homeTileApps
                            delegate: ItemDelegate {
                                id: tile
                                required property int index
                                required property var modelData
                                width: (parent.width - 5 * parent.spacing) / 6
                                height: 76
                                hoverEnabled: true
                                highlighted: launcherWindow.selectedIndex === index
                                onClicked: {
                                    launcherWindow.selectedIndex = index;
                                    launcherWindow.launchSelected();
                                }
                                TapHandler {
                                    acceptedButtons: Qt.RightButton
                                    onTapped: {
                                        launcherWindow.selectedIndex = tile.index;
                                        launcherWindow.openContext(tile.modelData);
                                    }
                                }
                                background: Rectangle {
                                    radius: Tokens.cardRadius - 2
                                    color: tile.highlighted ? card.selectionFill
                                        : tile.hovered ? card.hoverFill : "transparent"
                                    Rectangle {
                                        // Narrow tiles leave no side gutter beside the icon.
                                        readonly property bool narrow: tile.width < 48
                                        visible: tile.highlighted
                                        x: narrow ? (parent.width - width) / 2 : 5
                                        y: narrow ? parent.height - height - 3 : (parent.height - height) / 2
                                        width: narrow ? 18 : 3
                                        height: narrow ? 3 : 18
                                        radius: 1.5
                                        color: Tokens.accent_focus
                                    }
                                }
                                Column {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    spacing: 5
                                    Image {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 30
                                        height: 30
                                        source: launcherWindow.iconSource(tile.modelData.icon || "")
                                        sourceSize: Qt.size(60, 60)
                                        fillMode: Image.PreserveAspectFit
                                    }
                                    LauncherLabel {
                                        width: parent.width
                                        text: tile.modelData.name || ""
                                        horizontalAlignment: Text.AlignHCenter
                                        font.pixelSize: Tokens.textSmall
                                        font.weight: tile.highlighted ? Font.DemiBold : Font.Normal
                                        color: tile.highlighted ? card.foreground : card.muted
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    id: emptyState
                    visible: !resultsBody.page.editing && !!resultsBody.page.emptyText
                    LauncherMotion {
                        target: emptyState
                        property: "opacity"
                        to: emptyState.visible ? 1 : 0
                        animateChanges: launcherWindow.visible && !launcherWindow.reducedMotion && resultsBody.opacity === 1
                        duration: 96
                        easing.type: Easing.OutCubic
                    }
                    x: 10
                    y: card.actionHeaderHeight
                    width: parent.width - 2 * x
                    height: Math.min(card.listViewport, parent.height)
                    spacing: Tokens.spaceMd
                    Text {
                        text: resultsBody.page.loading ? "󰔟" : "󰍉"
                        color: card.muted
                        font.family: Tokens.iconFamily
                        font.pixelSize: 20
                    }
                    LauncherLabel {
                        text: resultsBody.page.emptyText
                        color: card.muted
                        font.pixelSize: Tokens.textBody
                        Accessible.role: Accessible.StaticText
                    }
                }

                ColumnLayout {
                    visible: resultsBody.page.editing
                    enabled: launcherWindow.editingLink
                    x: 9
                    y: card.actionHeaderHeight
                    width: parent.width - 2 * x
                    height: 89
                    spacing: 7
                    SearchInput {
                        id: editLinkName
                        Layout.preferredHeight: 40
                        font.pixelSize: Tokens.textBody
                        placeholderText: qsTr("Quicklink name")
                        maximumLength: 96
                        leftPadding: 9
                        background: Rectangle { color: card.hoverFill; radius: Tokens.controlRadius }
                        onAccepted: launcherWindow.linkValid ? launcherWindow.saveEditedLink() : editLinkAddress.forceActiveFocus()
                        Keys.onEscapePressed: launcherWindow.backFromActions()
                    }
                    SearchInput {
                        id: editLinkAddress
                        Layout.preferredHeight: 40
                        font.pixelSize: Tokens.textBody
                        placeholderText: qsTr("https:// or absolute path")
                        maximumLength: 2048
                        leftPadding: 9
                        background: Rectangle { color: card.hoverFill; radius: Tokens.controlRadius }
                        onAccepted: launcherWindow.saveEditedLink()
                        Keys.onEscapePressed: launcherWindow.backFromActions()
                    }
                }

                Rectangle {
                    visible: resultsBody.page.preview
                    x: card.splitPreview ? appList.width + 6 : 0
                    y: card.splitPreview ? 0 : Math.min(card.listViewport, parent.height)
                    width: card.splitPreview ? 1 : parent.width
                    height: card.splitPreview ? parent.height : 1
                    color: card.line
                }
                Loader {
                    id: previewLoader
                    // Release protected file previews and playing media as soon as focus leaves.
                    active: launcherWindow.visible && resultsBody.page.preview
                        && !((launcherWindow.closing || resultsBody.switching) && selected?.path)
                    readonly property UniversalPreview pane: item as UniversalPreview
                    enabled: !resultsBody.switching
                    readonly property var selected: launcherWindow.displayedRows[appList.currentIndex]
                    readonly property var rows: !active || !selected ? []
                        : selected.path ? launcherWindow.displayedRows.filter(row => !!row.path) : [selected]
                    readonly property int rowIndex: rows.indexOf(selected)
                    function syncPreview(): void {
                        if (pane) pane.setSelection(rows, rowIndex);
                    }
                    onRowsChanged: syncPreview()
                    onRowIndexChanged: syncPreview()
                    onLoaded: syncPreview()
                    x: card.splitPreview ? appList.width + 13 : 0
                    y: card.splitPreview ? card.listPadding : Math.min(card.listViewport, parent.height)
                    width: Math.max(0, parent.width - x)
                    height: Math.max(0, parent.height - y - card.listPadding)
                    sourceComponent: UniversalPreview {
                        exclusions: launcherWindow.store?.excludedPaths || []
                        canOpen: true
                        onOpenRequested: row => {
                            if (row === launcherWindow.selectedResult && !resultsBody.switching)
                                launcherWindow.launchSelected();
                        }
                        onFileChanged: row => {
                            const index = launcherWindow.filteredApps.indexOf(row);
                            if (index >= 0) launcherWindow.selectedIndex = index;
                        }
                        onClosed: { launcherWindow.previewOpen = false; searchInput.forceActiveFocus(); }
                    }
                }
            }

            Rectangle {
                x: card.inset - 2
                y: resultsBody.y + resultsBody.height
                width: card.width - 2 * x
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
                    visible: !card.status && (launcherWindow.canOpenActions(launcherWindow.selectedResult) || launcherWindow.manageLinks)
                        && !launcherWindow.contextApp && card.width >= 410
                    text: qsTr("Actions")
                    keys: "Ctrl+K"
                    onClicked: launcherWindow.openContext(launcherWindow.selectedResult)
                }
                ShortcutHint {
                    visible: !!launcherWindow.contextApp || (!card.status && (card.width >= 510 || !launcherWindow.selectedResult))
                    text: launcherWindow.contextApp || card.showingPreview ? qsTr("Back") : qsTr("Close")
                    keys: "Esc"
                    onClicked: {
                        if (launcherWindow.contextApp) launcherWindow.backFromActions();
                        else if (launcherWindow.previewOpen) launcherWindow.previewOpen = false;
                        else launcherWindow.dismiss();
                    }
                }
                ShortcutHint {
                    primary: true
                    visible: launcherWindow.editingLink || (!!launcherWindow.selectedResult && (enabled || !!launcherWindow.feedback))
                    enabled: launcherWindow.editingLink ? launcherWindow.linkValid
                        : !!launcherWindow.selectedResult && !launcherWindow.selectedResult.disabled
                    text: launcherWindow.editingLink ? qsTr("Save") : launcherWindow.selectedResult
                        ? launcherWindow.actionLabel(launcherWindow.selectedResult).replace(/^↵\s*/, "") : ""
                    keys: "↵"
                    onClicked: launcherWindow.editingLink ? launcherWindow.saveEditedLink() : launcherWindow.launchSelected()
                }
            }
        }
    }
}
