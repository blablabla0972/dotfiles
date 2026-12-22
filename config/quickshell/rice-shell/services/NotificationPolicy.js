function appKey(value) {
    if (typeof value !== "string" || /[\x00-\x1f\x7f-\x9f]/.test(value)) return "";
    const key = value.normalize("NFC").trim().toLowerCase().replace(/\s+/g, " ");
    return key.length <= 256 && !["__proto__", "prototype", "constructor"].includes(key) ? key : "";
}

function groupKey(entry) {
    const desktop = appKey(entry.desktopEntry).replace(/\.desktop$/, "");
    return appKey(desktop) || appKey(entry.appName);
}

function isMuted(mutes, entry) {
    const key = groupKey(entry);
    return !!key && mutes?.[key] === true;
}

function groups(entries, enabled = true) {
    const byKey = new Map();
    for (const entry of entries) {
        const key = enabled ? groupKey(entry) : "";
        const rowKey = key ? "app:" + key : "notification:" + entry.id;
        if (!byKey.has(rowKey)) byKey.set(rowKey, { rowKey, key, entries: [] });
        byKey.get(rowKey).entries.push(entry);
    }
    return Array.from(byKey.values());
}

function validReply(text) {
    return typeof text === "string" && text.length <= 4096 && text.trim().length > 0;
}
