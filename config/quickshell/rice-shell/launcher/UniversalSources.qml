pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../settings/Registry.js" as Registry
import "LauncherSearch.js" as Match
import "UniversalSearch.js" as Search
import "QuickActions.js" as QuickActions

Item {
    id: root
    visible: false
    property bool active: false
    property bool warm: active
    property var search: ({scope: "", query: ""})
    property var store: null
    property var statuses: ({})
    property var availability: ({})
    property var calculation: null
    property bool clipboardAvailable: false
    property var clipboardIndex: []
    property var emojiIndex: []
    readonly property var workspaces: Hyprland.workspaces.values
    readonly property bool queryWindows: active && accepts("windows", 2)
    readonly property var windowResults: queryWindows ? windowItems() : []
    readonly property var queryRows: searchJob.result.rows || []
    readonly property var score: Match.textScorer(search.query)
    readonly property var shortcutRows: Search.filterActions(shortcuts.item?.rows ?? [], search.query)
    readonly property bool loading: shortcuts.active ? !!shortcuts.item?.running : searchJob.loading
    readonly property string error: shortcuts.active ? shortcuts.item?.error ?? "" : searchJob.result.error
        || (searchJob.result.errors?.length ? "Some search results are unavailable" : "")

    Loader {
        id: shortcuts
        active: root.warm && root.search.scope === "shortcuts"
        sourceComponent: Process {
            command: ["timeout", "2s", "hyprctl", "-j", "binds"]
            running: true
            property var rows: []
            property string error: ""
            stdout: StdioCollector { id: bindings }
            onExited: code => {
                try {
                    if (code !== 0 || bindings.text.length > 262144) throw Error();
                    const data = JSON.parse(bindings.text);
                    if (!Array.isArray(data)) throw Error();
                    rows = Search.shortcutIndex(data);
                } catch (_) {
                    error = qsTr("Could not load keyboard shortcuts");
                }
            }
        }
    }

    function enabled(kind: string): bool {
        return (kind !== "clipboard" || clipboardAvailable)
            && store?.disabledSources?.[kind] !== true;
    }

    function accepts(source: string, minLength = 0): bool {
        return enabled(source) && (search.scope ? search.scope === source : search.query.length >= minLength);
    }

    readonly property var conversions: {
        const {scope, query} = search;
        return {unit: (!scope || scope === "units") && Search.convert(query),
                colors: (!scope || scope === "colors") && Search.color(query)};
    }
    readonly property var remoteRequest: {
        if (!active) return null;
        const {scope, query} = search;
        const files = enabled("files"), folders = enabled("folders");
        const sources = [];
        if (scope) {
            if (scope === "path" ? files || folders : enabled(scope) &&
                    (["recent", "process", "packages"].includes(scope) || (query && ["files", "folders"].includes(scope))))
                sources.push(scope);
        } else if (query.length >= 3 && !Search.mathQuery(query) && !conversions.unit && !conversions.colors) {
            if (files || folders) sources.push(files && folders ? "documents" : files ? "files" : "folders");
            if (enabled("recent")) sources.push("recent");
        }
        return sources.length ? {sources, query: query.slice(0, 256), explicit: !!scope, exclusions: store?.excludedPaths || []} : null;
    }

    UniversalJob {
        id: searchJob
        warm: root.warm
        request: root.remoteRequest
    }

    function windowItems(): var {
        const items = [];
        for (const client of Hyprland.toplevels.values) {
            const ipc = client.lastIpcObject || {};
            const selector = Search.windowSelector(client.address || ipc.address);
            if (!selector || ipc.mapped === false || ipc.hidden === true) continue;
            const address = selector.slice(8);
            const appClass = client.wayland?.appId || ipc.initialClass || ipc.class || "";
            const app = DesktopEntries.heuristicLookup(appClass);
            const workspace = client.workspace?.id ?? ipc.workspace?.id;
            items.push(Search.result("windows", address, client.title || ipc.title || app?.name || appClass,
                [app?.name || appClass, "Workspace " + (ipc.workspace?.name ?? workspace ?? "—")].join(" · "),
                {address, workspace, appId: app?.id, icon: app?.icon || "window", aliases: appClass,
                 current: workspace === Hyprland.focusedWorkspace?.id, activated: client.activated}));
        }
        return items;
    }

    function rank(item): real {
        return search.query ? score(item.name, [item.aliases, item.comment].filter(Boolean)) : 0;
    }

    readonly property var localMatches: {
        const {query, scope} = search;
        const rows = [];
        const add = (item, score) => { if (item.name && Number.isFinite(score)) rows.push({item, score}); };
        if (accepts("settings", 2))
            for (const item of query ? Registry.search(query) : Registry.pages) {
                const route = item.route || item.id;
                add(Search.result("settings", route, item.label, item.page ?? item.group, {route}), (item.rank ?? 0) + 1);
            }
        for (const item of windowResults) add(item, rank(item) + (item.current ? 0.3 : 1.1));
        if (accepts("workspaces", 2)) {
            for (const wp of workspaces) {
                if (wp.id <= 0) continue;
                const name = wp.name && wp.name !== String(wp.id) ? wp.name : "Workspace " + wp.id;
                const item = Search.result("workspaces", wp.id, name, wp.monitor?.name || "",
                    {workspace: wp.id, aliases: "workspace desktop khong gian khu vuc " + wp.id});
                add(item, rank(item) + 1);
            }
        }
        if (accepts("links"))
            for (const link of store?.quicklinks || [])
                add(Search.result("links", link.target, link.name, link.target, link),
                    query ? score(link.name, [link.target]) : 0);
        if (accepts("system", 3)) {
            for (const item of QuickActions.findActions(query, statuses, availability))
                add(item, query ? score(item.name, [item.category, item.action]) + 4 : 0);
            const item = Search.result("system", "info", "System information",
                "CachyOS · Hyprland · Quickshell", {aliases: "system about os version rice linux he thong thong tin"});
            add(item, rank(item) + 4);
        }
        if ((scope === "web" && enabled("web") || scope === "url" && enabled("links")) && query) {
            const direct = Search.url(query);
            const target = direct || (scope === "web" ? "https://duckduckgo.com/?q=" + encodeURIComponent(query) : "");
            if (target) add(Search.result(scope === "url" ? "links" : "web", target,
                direct ? "Open website" : "Search the web", direct || "DuckDuckGo", {target, direct: !!direct}), 0);
        }
        const unit = enabled("units") && conversions.unit;
        if (unit) add(Search.result("units", unit, unit, query, {value: unit}), -1);
        const colors = enabled("colors") && conversions.colors;
        if (colors) add(Search.result("colors", colors[0], colors[0], colors.slice(1).join(" · "),
            {value: colors[0], formats: colors, swatch: colors[0]}), -1);
        if (accepts("calculator") && calculation && !calculation.disabled) add(calculation, -1);
        if (accepts("clipboard", 2))
            for (const item of Search.findClipboard(clipboardIndex, query, scope ? 36 : 6)) add(item, scope ? 1 : 2);
        if (accepts("emoji") && (scope || /^[a-z -]{3,36}$/.test(Match.normalize(query))))
            for (const item of Search.findEmoji(emojiIndex, query)) add(item, rank(item) + (scope ? 0 : 7));
        return rows;
    }

    function matches(apps): var {
        const rows = apps.filter(({item, score}) => item.name && Number.isFinite(score)).concat(localMatches);
        const {scope} = search;
        const isPath = scope === "path";
        for (const row of queryRows) {
            if (!enabled(row.kind) || (scope && scope !== row.kind && !isPath)) continue;
            const item = Search.result(row.kind, row.path || row.key, row.name, row.comment, row);
            const score = (isPath ? (row === queryRows[0] ? 0 : 1) : rank(item))
                + (scope ? 0 : row.kind === "recent" ? 2 : 1);
            if (item.name && Number.isFinite(score)) rows.push({item, score});
        }
        return rows;
    }
}
