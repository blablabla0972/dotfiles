pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../services"
import "UniversalSearch.js" as Search

Item {
    id: root
    visible: false
    required property var launcher
    required property var sources
    property string origin: ""

    function startApplication(context, appId: string): void {
        if (launch.pending) return;
        launch.pending = true;
        launch.session = launcher.session;
        launch.revision = launcher.actionRevision;
        launch.appId = appId;
        launcher.feedback = launch.startingText;
        launch.workingDirectory = context.workingDirectory;
        launch.exec(context.command);
        Qt.callLater(() => { if (!launch.running && launch.pending) launch.finish(false); });
    }

    Process {
        id: launch
        readonly property string startingText: qsTr("Starting…")
        property bool pending: false
        property int session: -1
        property int revision: -1
        property string appId: ""
        onExited: (code, status) => finish(code === 0 && status === 0)

        function finish(ok: bool): void {
            if (!pending) return;
            pending = false;
            if (ok && appId) root.launcher.store?.recordLaunch(appId);
            // Late matches can change the selection. Editing the query clears the pending feedback.
            if (!root.launcher.visible || root.launcher.closing || session !== root.launcher.session
                    || root.launcher.feedback !== startingText) return;
            if (!ok) root.launcher.feedback = appId ? qsTr("Could not launch application") : qsTr("Could not start the terminal");
            else if (revision === root.launcher.actionRevision) root.launcher.dismiss();
            else root.launcher.feedback = "";
        }
    }
    readonly property string clipboardBackend: Quickshell.shellDir + "/../clipboard-history/clipboard.py"
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
    readonly property var excludedPaths: launcher.store?.excludedPaths ?? null
    readonly property var disabledSources: launcher.store?.disabledSources ?? null
    readonly property var probeRequest: launcher.visible && !launcher.closing && launcher.actionTarget?.path
        && sources.enabled(launcher.actionTarget.kind)
        ? fileRequest(launcher.actionTarget, "probe") : null
    readonly property string probeKey: probeRequest ? JSON.stringify(probeRequest) : ""
    property var fileCapabilities: ({})
    property var pendingFile: null
    property var trayAddContext: null
    Connections {
        target: FileTray
        function onBusyChanged(): void {
            if (FileTray.busy || !root.trayAddContext) return;
            const context = root.trayAddContext;
            root.trayAddContext = null;
            if (root.launcher.visible && !root.launcher.closing && context.session === root.launcher.session
                    && context.revision === root.launcher.actionRevision)
                root.launcher.feedback = FileTray.error || qsTr("Added to tray");
        }
    }
    readonly property bool actionLoading: !!probeRequest && !fileCapabilities.actions && !actionError
    readonly property string actionError: probeRequest ? fileCapabilities.error || "" : ""
    onProbeKeyChanged: fileCapabilities = ({})
    onExcludedPathsChanged: cancelFileAction()
    onDisabledSourcesChanged: cancelFileAction()

    UniversalJob {
        id: fileJob
        request: root.pendingFile?.request ?? root.probeRequest
        onResultChanged: {
            if (!Object.keys(result).length) return;
            if (!root.pendingFile) {
                if (root.probeRequest) root.fileCapabilities = result;
                return;
            }
            const operation = root.pendingFile, response = result;
            Qt.callLater(() => root.finishFileAction(operation, response));
        }
    }

    Connections {
        target: root.launcher
        ignoreUnknownSignals: true
        function onActionRevisionChanged() { root.cancelFileAction(); }
    }
    function fileRequest(item, operation, application = ""): var {
        return {fileAction: operation, path: item.path, originPath: item.originPath, identity: item.identity,
            fileVersion: operation === "add-to-tray" ? item.fileVersion : undefined,
            exclusions: excludedPaths || [], application};
    }

    function fileAction(item, operation: string, application = ""): void {
        if (pendingFile || !launcher.visible || launcher.closing) return;
        if (item.kind && !sources.enabled(item.kind)) {
            launcher.feedback = qsTr("Search source is disabled");
            return;
        }
        pendingFile = {request: fileRequest(item, operation, application), name: item.name, row: item,
            session: launcher.session};
        launcher.feedback = qsTr("Checking file…");
    }

    function cancelFileAction(): void {
        if (!pendingFile) return;
        fileJob.stop();
        pendingFile = null;
        launcher.feedback = "";
    }

    function finishFileAction(operation, response): void {
        if (pendingFile !== operation) return;
        pendingFile = null;
        if (launcher.session !== operation.session || launcher.closing || !launcher.visible) return;
        if (!response.ok) launcher.feedback = response.error || qsTr("File action unavailable");
        else if (response.browse) launcher.selectMode(response.browse);
        else if (response.copied) launcher.feedback = qsTr("Copied to clipboard");
        else if (operation.request.fileAction === "add-to-tray") {
            if (FileTray.busy) launcher.feedback = qsTr("File tray is busy");
            else {
                FileTray.addUrls([operation.row]);
                trayAddContext = {session: launcher.session, revision: launcher.actionRevision};
                launcher.feedback = qsTr("Adding to tray…");
            }
        }
        else if (operation.request.fileAction === "save-link") {
            const saved = launcher.store?.saveQuicklink(operation.name, operation.request.path);
            launcher.feedback = saved ? qsTr("Saved to Quicklinks") : qsTr("Could not save Quicklink");
        }
        else launcher.dismiss();
    }

    function captureOrigin(): void {
        origin = Search.windowSelector(Hyprland.activeToplevel?.address).slice(8);
    }

    function primaryLabel(item): string {
        const action = Search.bySource[item?.kind]?.[4];
        return "↵ " + (action === "Clipboard" ? (origin ? "Paste" : "Copy") : action || "Open");
    }

    function canPreview(item): bool {
        return !!item && (!!item.path || Search.bySource[item.kind]?.[4] === "Preview");
    }

    function run(...args): void {
        launcher.dismiss();
        Quickshell.execDetached(args);
    }

    function copy(value: string, expression = ""): void {
        if (value) launcher.copyResultRequested(value, expression);
    }

    function windowCommand(action: string, address: string, workspace = 0): void {
        const selector = Search.windowSelector(address);
        if (!selector || !Hyprland.toplevels.values.some(client => Search.windowSelector(client.address) === selector
                && client.lastIpcObject?.mapped !== false && client.lastIpcObject?.hidden !== true)) {
            launcher.feedback = qsTr("Window is no longer available");
            return;
        }
        const target = JSON.stringify(selector);
        let command;
        if (action === "focus")
            command = Hyprland.usingLua ? "hl.dsp.focus({window=" + target + "})" : "focuswindow " + selector;
        else if (action === "close")
            command = Hyprland.usingLua ? "hl.dsp.window.close({window=" + target + "})" : "closewindow " + selector;
        else if (action === "move" && (workspace === "emptym"
                || (Number.isSafeInteger(workspace) && workspace > 0 && sources.workspaces.some(ws => ws.id === workspace))))
            command = Hyprland.usingLua
                ? "hl.dsp.window.move({window=" + target + ",workspace=" + JSON.stringify(workspace) + ",follow=false})"
                : "movetoworkspacesilent " + workspace + "," + selector;
        if (!command) {
            launcher.feedback = qsTr("Workspace is no longer available");
            return;
        }
        launcher.dismiss();
        Hyprland.dispatch(command);
    }

    Timer {
        id: pasteTimer
        property string address: ""
        property string payload: ""
        interval: 75
        onTriggered: if (clipboard.session === root.launcher.session && root.origin === address)
            Quickshell.execDetached(root.nativeBackend ? [root.backendDir + "/rice-clipboard", "paste", address + "|" + payload]
                : ["python3", "-S", root.clipboardBackend, "paste", address + "|" + payload])
    }

    Process {
        id: clipboard
        property int session: -1
        property int revision: -1
        property string operation: ""
        onExited: (code) => {
            if (session !== root.launcher.session || revision !== (root.launcher.actionRevision ?? 0)
                    || root.launcher.closing || !root.launcher.visible)
                return;
            if (code) root.launcher.feedback = "Clipboard action failed";
            else if (operation === "paste" || operation === "emoji") {
                pasteTimer.address = root.origin;
                if (!pasteTimer.address) return;
                root.launcher.dismiss();
                const active = Hyprland.activeToplevel?.address;
                if (!active || Search.windowSelector(active) === "address:" + pasteTimer.address) pasteTimer.restart();
            } else if (operation === "delete") {
                root.launcher.closeContext();
                root.launcher.feedback = "Clipboard entry removed";
            } else root.launcher.feedback = "Copied to clipboard";
        }
    }

    function clipboardAction(operation: string, key: string): void {
        if (clipboard.running || (operation !== "emoji" && !/^\d{1,18}$/.test(key))) return;
        pasteTimer.stop();
        pasteTimer.payload = operation === "emoji" ? "raw:" + key : key;
        clipboard.session = launcher.session;
        clipboard.revision = launcher.actionRevision ?? 0;
        clipboard.operation = operation;
        clipboard.command = operation === "emoji" ? ["wl-copy", "--", key]
            : (root.nativeBackend ? [root.backendDir + "/rice-clipboard"]
                : ["python3", "-S", root.clipboardBackend]).concat([operation === "paste" ? "copy" : operation, key]);
        launcher.feedback = operation === "delete" ? "Removing…" : "Copying…";
        clipboard.running = true;
    }

    function activate(item): void {
        if (item.path) { fileAction(item, "open"); return; }
        switch (item.kind) {
        case "windows": windowCommand("focus", item.address); break;
        case "workspaces": {
            const id = item.workspace;
            if (!Number.isSafeInteger(id) || id <= 0) return;
            launcher.dismiss();
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.focus({workspace=" + id + "})" : "workspace " + id);
            break;
        }
        case "settings": launcher.dismiss(); launcher.settingRequested(item.route); break;
        case "clipboard": clipboardAction(origin ? "paste" : "copy", item.key); break;
        case "calculator":
        case "units":
        case "colors":
        case "process": copy(item.kind === "process" ? item.key : item.value, item.expression); break;
        case "emoji":
            if (origin) clipboardAction("emoji", item.value);
            else copy(item.value);
            break;
        case "packages":
        case "system": launcher.togglePreview(item); break;
        case "links":
        case "web": {
            const target = Search.quicklinkTarget(item.target);
            if (item.kind === "links" && !item.direct && !launcher.store?.quicklinks?.some(link => link.target === target)) {
                launcher.feedback = qsTr("Quicklink is no longer available");
                return;
            }
            const url = Search.url(target);
            if (url) run("xdg-open", url);
            else if (target && (sources.enabled("files") || sources.enabled("folders")))
                fileAction({path: target}, "find");
            break;
        }
        }
    }

    function action(id, name, perform, options = {}): var {
        return Object.assign({kind: "desktop-action", id, name, perform}, options);
    }

    function launchDesktop(app, id = ""): void {
        const current = launcher.allApps.find(entry => entry.id === app.id && !entry.noDisplay);
        const entry = id ? Array.from(current?.actions || []).find(candidate => candidate.id === id) : current;
        if (entry) launcher.launchApp(current, id ? entry : null);
        else launcher.feedback = qsTr("Application action is no longer available");
    }

    function applicationEntries(app): var {
        const windows = sources.windowItems().filter(item => item.appId === app.id);
        const window = windows.find(item => item.activated) || windows.find(item => item.current) || windows[0];
        const rows = [
            action("app-open", qsTr("Open %1").arg(app.name), () => launchDesktop(app),
                   {icon: "system-run", aliases: "mở ứng dụng", label: qsTr("Open")}),
            action("favorite", launcher.isFavorite(app) ? qsTr("Remove from favorites") : qsTr("Add to favorites"),
                   () => {
                       if (launcher.allApps.some(entry => entry.id === app.id)) launcher.toggleFavorite(app);
                       else launcher.feedback = qsTr("Application is no longer available");
                   }, {icon: "bookmark-new", aliases: "ghim yêu thích bỏ ghim", disabled: !launcher.store?.ready})
        ];
        if (window) {
            rows.push(action("focus-current:" + Search.windowSelector(window.address), qsTr("Focus current window"),
                () => windowCommand("focus", window.address), {icon: "window", aliases: "chuyển tới cửa sổ", label: qsTr("Focus")}));
            rows.push(action("choose-window", qsTr("Choose window…"),
                () => launcher.enterActionPage("windows"), {icon: "view-list", aliases: "chọn cửa sổ", label: qsTr("Choose")}));
        }
        return rows.concat(Array.from(app.actions || []).filter(entry => !!entry.id).map(entry =>
            action("desktop:" + entry.id, entry.name, () => launchDesktop(app, entry.id), {icon: entry.icon})));
    }

    function windowChoices(app): var {
        return sources.windowItems().filter(item => item.appId === app.id).map(item =>
            action("window:" + Search.windowSelector(item.address), item.name,
                () => launcher.enterActionPage("window", item),
                {comment: item.comment, icon: item.icon, label: qsTr("Choose")}));
    }

    function workspaceActions(item): var {
        return sources.workspaces.filter(ws => ws.id > 0 && ws.id !== item.workspace)
            .sort((a, b) => a.id - b.id).map(ws => action("workspace:" + ws.id, qsTr("Workspace %1").arg(ws.name || ws.id),
                () => windowCommand("move", item.address, ws.id),
                {icon: "view-grid", aliases: "không gian làm việc", label: qsTr("Move")}))
            .concat(action("workspace:empty", qsTr("New empty workspace"),
                () => windowCommand("move", item.address, "emptym"),
                {icon: "list-add", aliases: "workspace mới trống", label: qsTr("Move")}));
    }

    function associatedApps(item): var {
        return (fileCapabilities.applications || []).map(app => action("association:" + app.id, app.name,
            () => fileAction(item, "open-with", app.id), {icon: "system-run", label: qsTr("Open")}));
    }

    function entries(item): var {
        if (item.kind === "quick-action") {
            const pinned = launcher.store?.pinnedActions?.includes(item.action);
            return [
                action("run-quick:" + item.action, item.name, () => launcher.runContextQuickAction(item),
                    {confirm: item.confirm, glyph: item.glyph, label: qsTr("Run")}),
                action("pin-quick:" + item.action, pinned ? qsTr("Unpin from Launcher") : qsTr("Pin to Launcher"),
                    () => launcher.store?.togglePinnedAction(item.action),
                    {icon: "bookmark-new", aliases: "ghim bỏ ghim", disabled: !launcher.store?.writable})
            ];
        }
        if (!item.universal) return applicationEntries(item);
        const rows = [];
        const add = (id, label, callback, options) => rows.push(action(id, label, callback, options));
        const open = (label, aliases) => add("open", label, () => activate(item), {icon: "document-open", aliases, label});
        const preview = () => add("preview", qsTr("Quick Preview"),
            () => { launcher.closeContext(); launcher.previewOpen = true; },
            {icon: "document-preview", aliases: "xem trước", label: qsTr("Preview")});
        const store = launcher.store;
        const canWriteLinks = store?.ready && store.writable && sources.enabled("links");
        const save = (name, target) => {
            if (!canWriteLinks) return;
            add("save-link", qsTr("Save to Quicklinks"), () => {
                const saved = store.saveQuicklink(name, target);
                launcher.feedback = saved ? qsTr("Saved to Quicklinks") : qsTr("Could not save Quicklink");
            }, {icon: "bookmark-new", aliases: "lưu liên kết"});
        };
        if (item.path) {
            const available = fileCapabilities.actions || [];
            const file = (id, name, icon, aliases, label) => {
                if (available.includes(id)) add("file:" + id, name, () => fileAction(item, id), {icon, aliases, label});
            };
            file("open", qsTr("Open"), "document-open", "mở tệp thư mục", qsTr("Open"));
            if (available.includes("preview")) preview();
            if (FileTray.trayEnabled && available.includes("preview"))
                add("file:add-to-tray", qsTr("Add to tray"), () => fileAction(item, "add-to-tray"),
                    {icon: "bookmark-new", aliases: "thêm vào khay"});
            file("browse", qsTr("Browse in Launcher"), "folder-open", "duyệt thư mục", qsTr("Browse"));
            file("open-parent", qsTr("Open containing folder"), "folder-open", "mở thư mục chứa", qsTr("Open"));
            file("edit-text", qsTr("Open in Text Editor"), "accessories-text-editor", "mở chỉnh sửa văn bản", qsTr("Open"));
            file("terminal", qsTr("Open terminal here"), "utilities-terminal", "mở thiết bị đầu cuối tại đây", qsTr("Open"));
            file("copy-path", qsTr("Copy path"), "edit-copy", "sao chép đường dẫn", qsTr("Copy"));
            file("copy-name", qsTr("Copy filename"), "edit-copy", "sao chép tên tệp", qsTr("Copy"));
            file("copy-contents", qsTr("Copy file contents"), "edit-copy", "sao chép nội dung văn bản", qsTr("Copy"));
            file("copy-uri", qsTr("Copy file"), "edit-copy", "sao chép tệp thư mục", qsTr("Copy"));
            if (fileCapabilities.applications?.length)
                add("open-with", qsTr("Open with…"), () => launcher.enterActionPage("open-with"),
                    {icon: "system-run", aliases: "mở bằng ứng dụng", label: qsTr("Choose")});
            if (available.length && canWriteLinks)
                add("save-link", qsTr("Save to Quicklinks"), () => fileAction(item, "save-link"),
                    {icon: "bookmark-new", aliases: "lưu liên kết"});
        } else if (item.kind === "windows") {
            open(qsTr("Focus window"), "chuyển tới cửa sổ");
            add("move-workspace", qsTr("Move to workspace…"), () => launcher.enterActionPage("workspaces"),
                {icon: "view-grid", aliases: "chuyển không gian làm việc", label: qsTr("Choose")});
            add("close-window", qsTr("Close window"), () => windowCommand("close", item.address),
                {icon: "window-close", aliases: "đóng cửa sổ", confirm: true});
        } else if (item.kind === "clipboard") {
            add("clipboard-copy", qsTr("Copy"), () => clipboardAction("copy", item.key),
                {icon: "edit-copy", aliases: "sao chép", label: qsTr("Copy")});
            if (origin) add("clipboard-paste", qsTr("Paste into previous window"), () => clipboardAction("paste", item.key),
                {icon: "edit-paste", aliases: "dán vào cửa sổ trước", label: qsTr("Paste")});
            add("clipboard-delete", qsTr("Delete from clipboard history"), () => clipboardAction("delete", item.key),
                {icon: "edit-delete", aliases: "xóa lịch sử clipboard", confirm: true});
        } else if (item.kind === "links" || item.kind === "web") {
            const target = Search.quicklinkTarget(item.target);
            const saved = store?.quicklinks?.find(link => link.target === target);
            if (target && (Search.url(target) || sources.enabled("files") || sources.enabled("folders")))
                open(target.startsWith("/") ? qsTr("Find path") : qsTr("Open in browser"), "mở liên kết");
            if (Search.url(target)) {
                add("copy-url", qsTr("Copy URL"), () => copy(target),
                    {icon: "edit-copy", aliases: "sao chép liên kết", label: qsTr("Copy")});
                if (!saved) save(item.direct ? item.target.split("/")[2] : launcher.activeRequest.query, item.target);
            }
            if (saved && canWriteLinks) {
                add("edit-link", qsTr("Edit Quicklink…"), () => launcher.beginQuicklink(saved),
                    {icon: "document-edit", aliases: "sửa liên kết", label: qsTr("Edit")});
                add("remove-link", qsTr("Remove Quicklink"), () => {
                    if (!store.quicklinks.some(link => link.target === target)) {
                        launcher.feedback = qsTr("Quicklink is no longer available");
                        return;
                    }
                    store.removeQuicklink(target);
                    launcher.closeContext();
                    launcher.feedback = qsTr("Quicklink removed");
                }, {icon: "edit-delete", aliases: "xóa liên kết", confirm: true});
            }
            if (canWriteLinks)
                add("new-link", qsTr("New Quicklink…"), () => launcher.beginQuicklink(null),
                    {icon: "list-add", aliases: "tạo liên kết mới", label: qsTr("Create")});
        } else if (item.kind === "settings" || item.kind === "workspaces") {
            open(item.kind === "settings" ? qsTr("Open setting") : qsTr("Switch workspace"), "mở chuyển");
        } else if (["packages", "system"].includes(item.kind)) {
            preview();
            if (item.kind === "packages") add("copy-package", qsTr("Copy package name"), () => copy(item.key));
        } else if (item.kind === "colors") {
            item.formats.forEach((format, index) => add("copy-color:" + index, qsTr("Copy %1").arg(format),
                () => copy(format), {icon: "edit-copy", aliases: "sao chép màu", label: qsTr("Copy")}));
        } else if (item.kind === "emoji") {
            add("copy-emoji", qsTr("Copy %1").arg(item.value), () => copy(item.value), {icon: "edit-copy"});
            if (origin && sources.clipboardAvailable)
                add("paste-emoji", qsTr("Insert into previous window"), () => clipboardAction("emoji", item.value),
                    {icon: "edit-paste", aliases: "dán vào cửa sổ trước"});
        } else if (Search.bySource[item.kind]?.[4] === "Copy") {
            add("copy-result", item.kind === "process" ? qsTr("Copy PID") : qsTr("Copy result"),
                () => activate(item), {icon: "edit-copy", aliases: "sao chép kết quả"});
        }
        return rows;
    }
}
