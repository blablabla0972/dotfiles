pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import "QuickActions.js" as QuickActions
import "UniversalSearch.js" as Search

FileView {
    id: store
    path: Quickshell.stateDir + "/launcher.json"
    printErrors: false
    property var stored: ({
        favorites: [], recents: [], frequency: {}, calculations: [],
        history: {apps: true, calculations: true},
        search: {disabled: {}, exclusions: [], quicklinks: [], pinnedActions: []}
    })
    readonly property var favorites: stored.favorites
    readonly property var savedRecents: stored.recents
    readonly property var savedCalculations: stored.calculations
    readonly property var disabledSources: stored.search.disabled
    readonly property var excludedPaths: stored.search.exclusions
    readonly property var quicklinks: stored.search.quicklinks
    readonly property var pinnedActions: stored.search.pinnedActions
    readonly property bool appsAllowed: Quickshell.env("RICE_LAUNCHER_MRU") !== "0"
    readonly property bool calculationsAllowed: Quickshell.env("RICE_LAUNCHER_CALC_HISTORY") !== "0"
    readonly property var recents: appsAllowed ? savedRecents : []
    readonly property var frequency: appsAllowed ? stored.frequency : ({})
    readonly property var calculations: calculationsAllowed ? savedCalculations : []
    readonly property bool rememberApps: appsAllowed && stored.history.apps
    readonly property bool rememberCalculations: calculationsAllowed && stored.history.calculations
    property bool ready: false
    property bool writable: true
    property bool saveFailed: false
    property bool saving: false
    property int calculationRevision: 0
    property bool dirty: false
    property var beforeLoad: []

    function strings(values, limit = Infinity): var {
        return Array.from(new Set(values.filter(value => typeof value === "string"))).slice(0, limit);
    }

    function load(contents: string): void {
        if (ready) return;
        try {
            const data = JSON.parse(contents);
            if (![data.favorites, data.recents, data.calculations].every(value => Array.isArray(value)))
                throw new Error("Invalid fields");
            const recents = strings(data.recents, 32), frequency = Object.create(null);
            for (const id of recents) {
                const count = data.frequency?.[id];
                if (Number.isInteger(count) && count > 0) frequency[id] = Math.min(count, 10000);
            }
            const search = data.search || {}, disabled = Object.create(null);
            for (const key of Object.keys(search.disabled || {}))
                if (/^[a-z]+$/.test(key) && search.disabled[key] === true) disabled[key] = true;
            stored = {
                favorites: strings(data.favorites), recents, frequency,
                calculations: data.calculations.filter(entry => typeof entry?.expression === "string"
                    && typeof entry.value === "string").slice(0, 20),
                history: {apps: data.history?.apps !== false, calculations: data.history?.calculations !== false},
                search: {
                    disabled,
                    exclusions: Array.isArray(search.exclusions)
                        ? search.exclusions.filter(value => typeof value === "string").slice(0, 64) : [],
                    quicklinks: Array.isArray(search.quicklinks) ? search.quicklinks.filter(link =>
                        typeof link?.name === "string" && link.name.trim() && link.name.length <= 96
                        && !!Search.quicklinkTarget(link.target)).slice(0, 50) : [],
                    pinnedActions: Array.isArray(search.pinnedActions)
                        ? strings(search.pinnedActions.filter(QuickActions.pinnable), QuickActions.pinLimit) : []
                }
            };
        } catch (error) {
            writable = false;
            console.warn("Could not read launcher state:", error.message);
        }
        ready = true;
        for (const operation of beforeLoad) update(operation);
        beforeLoad = [];
    }

    function update(operation): void {
        if (!ready) { beforeLoad.push(operation); return; }
        const next = Object.assign({}, stored);
        if (operation(next) === false) return;
        stored = next;
        dirty = true;
        save();
    }

    function save(): void {
        if (!writable || !dirty || saving) return;
        saving = true;
        dirty = false;
        setText(JSON.stringify(stored));
    }

    function setHistoryRecording(kind: string, enabled: bool): void {
        const allowed = kind === "apps" ? appsAllowed : kind === "calculations" && calculationsAllowed;
        if (allowed && stored.history[kind] !== enabled) setPreference("history", kind, enabled);
    }

    function setPreference(section: string, key: string, value): void {
        if (ready && writable) update(next => { next[section] = Object.assign({}, next[section], {[key]: value}); });
    }

    function setSource(key: string, enabled: bool): void {
        if (!/^[a-z]+$/.test(key)) return;
        const disabled = Object.assign(Object.create(null), disabledSources);
        if (enabled) delete disabled[key];
        else disabled[key] = true;
        setPreference("search", "disabled", disabled);
    }

    function setExclusions(paths): void {
        setPreference("search", "exclusions", strings(paths.filter(value => typeof value === "string"
            && /^(?:\/|~\/)/.test(value) && value.length <= 1024), 64));
    }

    function prepend(values, entry, matches, limit): var {
        return [entry].concat(values.filter(value => !matches(value))).slice(0, limit);
    }

    function saveQuicklink(name: string, target: string, previous = ""): bool {
        const address = Search.quicklinkTarget(target);
        const title = name.trim().slice(0, 96);
        if (!ready || !writable || !title || !address) return false;
        const entry = {name: title, target: address};
        let links;
        if (previous) {
            if (!quicklinks.some(link => link.target === previous)
                    || (previous !== address && quicklinks.some(link => link.target === address))) return false;
            links = quicklinks.map(link => link.target === previous ? entry : link);
        } else {
            links = prepend(quicklinks, entry, link => link.target === address, 50);
        }
        setPreference("search", "quicklinks", links);
        return true;
    }

    function removeQuicklink(target: string): void {
        setPreference("search", "quicklinks", quicklinks.filter(link => link.target !== target));
    }

    function togglePinnedAction(id: string): void {
        if (!QuickActions.pinnable(id)) return;
        const other = pinnedActions.filter(value => value !== id);
        setPreference("search", "pinnedActions", pinnedActions.includes(id) ? other
            : [id].concat(other).slice(0, QuickActions.pinLimit));
    }

    function toggleFavorite(id: string): void {
        if (id) update(next => {
            next.favorites = next.favorites.includes(id) ? next.favorites.filter(value => value !== id) : next.favorites.concat(id);
        });
    }

    function recordLaunch(id: string): void {
        if (id && rememberApps) update(next => {
            if (!rememberApps) return false;
            next.recents = prepend(next.recents, id, recent => recent === id, 32);
            const counts = Object.create(null);
            for (const recent of next.recents) counts[recent] = next.frequency[recent] || 0;
            counts[id] = Math.min(10000, counts[id] + 1);
            next.frequency = counts;
        });
    }

    function clearHistory(calculator: bool): void {
        if (calculator) calculationRevision++;
        update(next => Object.assign(next, calculator ? {calculations: []} : {recents: [], frequency: {}}));
    }

    function recordCalculation(expression: string, value: string): void {
        if (rememberCalculations && expression && value) update(next => {
            if (!rememberCalculations) return false;
            next.calculations = prepend(next.calculations, {expression, value}, entry => entry.expression === expression, 20);
        });
    }

    onLoaded: load(text())
    onLoadFailed: error => {
        writable = error === FileViewError.FileNotFound;
        if (!writable) console.warn("Could not load launcher state:", error);
        load('{"favorites":[],"recents":[],"calculations":[]}');
    }
    onSaved: {
        saveFailed = saving = false;
        save();
    }
    onSaveFailed: error => {
        console.warn("Could not save launcher state:", error);
        saveFailed = dirty = true;
        saving = false;
    }
}
