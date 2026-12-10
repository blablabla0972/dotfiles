pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "UniversalSearch.js" as Search

Item {
    id: root
    visible: false
    required property var launcher
    required property var sources
    property string origin: ""
    readonly property string clipboardBackend: Quickshell.shellDir + "/../clipboard-history/clipboard.py"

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
        if (!selector || !Hyprland.toplevels.values.some(client => Search.windowSelector(client.address) === selector)) {
            launcher.feedback = "Window is no longer available";
            return;
        }
        const target = JSON.stringify(selector);
        let command;
        if (action === "focus")
            command = Hyprland.usingLua ? "hl.dsp.focus({window=" + target + "})" : "focuswindow " + selector;
        else if (action === "close")
            command = Hyprland.usingLua ? "hl.dsp.window.close({window=" + target + "})" : "closewindow " + selector;
        else if (workspace === "emptym" || (Number.isSafeInteger(workspace) && workspace > 0))
            command = Hyprland.usingLua
                ? "hl.dsp.window.move({window=" + target + ",workspace=" + JSON.stringify(workspace) + ",follow=false})"
                : "movetoworkspacesilent " + workspace + "," + selector;
        if (!command) return;
        launcher.dismiss();
        Qt.callLater(() => Hyprland.dispatch(command));
    }

    Timer {
        id: pasteTimer
        property string address: ""
        interval: 75
        onTriggered: if (clipboard.session === root.launcher.session && root.origin === address)
            Quickshell.execDetached(["python3", "-S", root.clipboardBackend, "paste", address])
    }

    Process {
        id: clipboard
        property int session: -1
        property string operation: ""
        onExited: (code) => {
            if (session !== root.launcher.session || root.launcher.closing || !root.launcher.visible)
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
        clipboard.session = launcher.session;
        clipboard.operation = operation;
        clipboard.command = operation === "emoji" ? ["wl-copy", "--", key]
            : ["python3", "-S", clipboardBackend, operation === "paste" ? "copy" : operation, key];
        launcher.feedback = operation === "delete" ? "Removing…" : "Copying…";
        clipboard.running = true;
    }

    function activate(item): void {
        if (item.path) { run("xdg-open", item.path); return; }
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
            const url = Search.url(item.target || "");
            if (url) run("xdg-open", url);
            else if (/^\//.test(item.target || "") && (sources.enabled("files") || sources.enabled("folders")))
                launcher.selectMode(item.target);
            break;
        }
        }
    }

    function action(name, callback, confirm = false, icon = "", disabled = false): var {
        return {kind: "desktop-action", name, perform: callback, confirm, icon, disabled, id: "action:" + name};
    }

    function applicationEntries(app): var {
        const windows = sources.windowItems().filter(item => item.appId === app.id);
        const window = windows.find(item => item.activated) || windows.find(item => item.current) || windows[0];
        const rows = [
            action("Open " + app.name, () => launcher.launchApp(app)),
            action(launcher.isFavorite(app) ? "Remove from favorites" : "Add to favorites",
                   () => launcher.toggleFavorite(app), false, "", !launcher.store?.ready)
        ];
        if (window) rows.push(action("Focus current window", () => windowCommand("focus", window.address)));
        return rows.concat(Array.from(app.actions || [], entry =>
            action(entry.name, () => launcher.launchApp(app, entry), false, entry.icon)));
    }

    function workspaceActions(item): var {
        return sources.workspaces.filter(ws => ws.id > 0 && ws.id !== item.workspace)
            .sort((a, b) => a.id - b.id).map(ws =>
                action("Workspace " + ws.name, () => windowCommand("move", item.address, ws.id)))
            .concat(action("New empty workspace", () => windowCommand("move", item.address, "emptym")));
    }

    function entries(item): var {
        if (!item.universal) return applicationEntries(item);
        const result = [];
        const add = (label, callback, confirm) => result.push(action(label, callback, confirm));
        const afterClose = callback => () => { launcher.closeContext(); callback(); };
        const open = label => add(label, afterClose(() => activate(item)));
        const preview = () => add("Quick Preview", afterClose(() => { launcher.previewOpen = true; }));
        const store = launcher.store;
        const changeLink = (label, change, message) => add(label, () => {
            change();
            launcher.closeContext();
            launcher.feedback = message;
        });
        const save = (name, target) => {
            if (store?.ready && store.writable)
                changeLink("Save to Quicklinks", () => store.saveQuicklink(name, target), "Saved to Quicklinks");
        };
        if (item.path) {
            open("Open");
            preview();
            add("Copy path", () => copy(item.path));
            if (item.directory) {
                add("Browse in Launcher", afterClose(() => launcher.selectMode(item.path === "/" ? "/" : item.path + "/")));
                const command = Search.terminalPath(item.path, sources.terminal);
                if (command.length) add("Open terminal here", () => run(...command));
            } else {
                const parent = item.path.slice(0, item.path.lastIndexOf("/")) || "/";
                add("Open containing folder", () => run("xdg-open", parent));
                if (item.editor) add("Open in Text Editor", () => run(item.editor, item.path));
            }
            if (sources.enabled("links")) save(item.name, item.path);
        } else if (item.kind === "windows") {
            open("Focus window");
            add("Move to workspace…", () => { launcher.movingWindow = true; launcher.selectedIndex = 0; });
            add("Close window", () => windowCommand("close", item.address), true);
        } else if (item.kind === "clipboard") {
            add("Copy", () => clipboardAction("copy", item.key));
            if (origin) add("Paste into previous window", () => clipboardAction("paste", item.key));
            add("Delete from clipboard history", () => clipboardAction("delete", item.key), true);
        } else if (item.kind === "links" || item.kind === "web") {
            open(item.kind === "links" && !item.direct && item.target.startsWith("/") ? "Find path" : "Open in browser");
            const saved = store?.quicklinks?.some(link => link.target === item.target);
            if (Search.url(item.target)) {
                add("Copy URL", () => copy(item.target));
                if (!saved) save(item.direct ? item.target.split("/")[2] : launcher.activeRequest.query, item.target);
            }
            if (saved) changeLink("Remove Quicklink", () => store.removeQuicklink(item.target), "Quicklink removed");
        } else if (item.kind === "settings" || item.kind === "workspaces") {
            open(item.kind === "settings" ? "Open setting" : "Switch workspace");
        } else if (canPreview(item)) {
            preview();
            if (item.kind === "packages") add("Copy package name", () => copy(item.key));
        } else if (item.kind === "colors") {
            for (const format of item.formats) add("Copy " + format, () => copy(format));
        } else if (item.kind === "emoji") {
            add("Copy " + item.value, () => copy(item.value));
            if (origin && sources.clipboardAvailable) add("Insert into previous window", () => clipboardAction("emoji", item.value));
        } else if (Search.bySource[item.kind]?.[4] === "Copy") {
            add(item.kind === "process" ? "Copy PID" : "Copy result", () => activate(item));
        }
        return result;
    }
}
