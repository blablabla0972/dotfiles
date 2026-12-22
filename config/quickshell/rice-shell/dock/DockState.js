.pragma library

const margin = 8;
const tileWidth = 48;
const padding = 6;
const plateHeight = 52;

function desktopId(id) {
    return id.endsWith(".desktop") ? id.slice(0, -8) : id;
}

function tiles(favorites, entries, windows) {
    const byId = new Map();
    const aliases = new Map();
    for (const entry of entries) {
        byId.set(entry.id, entry);
        for (const value of [entry.id, entry.startupClass]) {
            if (!value) continue;
            const key = desktopId(value).toLowerCase();
            if (!aliases.has(key)) aliases.set(key, entry);
            else if (aliases.get(key) !== entry) aliases.set(key, null);
        }
    }

    const groups = new Map();
    for (const pinId of favorites) {
        const id = desktopId(pinId);
        const entry = byId.get(pinId) ?? byId.get(id) ?? null;
        const key = entry ? "app:" + entry.id : "missing:" + id;
        if (!groups.has(key)) groups.set(key, {key, entry, pinId, appId: id, windows: []});
    }
    for (const window of windows) {
        const appId = window?.appId;
        if (!appId) continue;
        const id = desktopId(appId);
        const entry = byId.get(appId) ?? byId.get(id) ?? aliases.get(id.toLowerCase()) ?? null;
        const key = entry ? "app:" + entry.id : groups.has("missing:" + id) ? "missing:" + id : "window:" + appId;
        if (!groups.has(key)) groups.set(key, {key, entry, pinId: "", appId, windows: []});
        groups.get(key).windows.push(window);
    }
    return Array.from(groups.values());
}

function onScreen(window, screen) {
    return !!screen && Array.from(window.screens ?? []).some(output => output?.name === screen.name);
}

function activationTarget(windows, screen, active) {
    const local = windows.filter(window => onScreen(window, screen));
    const choices = local.length ? local : windows;
    return choices[(choices.indexOf(active) + 1) % choices.length] ?? null;
}

function fullscreenOn(windows, screen, screenCount) {
    return !!screen && windows.some(window => window?.fullscreen && !window.minimized
        && (onScreen(window, screen) || (screenCount === 1 && !window.screens?.length)));
}

function restingRect(screen, count) {
    const width = Math.max(0, Math.min(count * tileWidth + 2 * padding, screen.width - 2 * margin));
    return {
        x: screen.x + Math.floor((screen.width - width) / 2),
        y: screen.y + screen.height - plateHeight - margin,
        width,
        height: plateHeight
    };
}

function overlaps(a, b) {
    return a.width > 0 && a.height > 0 && b.width > 0 && b.height > 0
        && a.x < b.x + b.width && b.x < a.x + a.width
        && a.y < b.y + b.height && b.y < a.y + a.height;
}

function blocksDock(rect, client) {
    return !!client && client.mapped !== false && !client.hidden && overlaps(rect, {
        x: client.at?.[0], y: client.at?.[1], width: client.size?.[0], height: client.size?.[1]
    });
}
