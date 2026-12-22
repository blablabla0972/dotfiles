.pragma library
.import "LauncherSearch.js" as Match

// Match the sensitive text patterns excluded from previews in universal_search.py.
const sensitiveClipboard = /-----BEGIN [^-\n]{0,40}PRIVATE KEY-----|\b(?:gh[pousr]_[\w]{12,}|github_pat_[\w]{12,}|AKIA[A-Z0-9]{16}|sk-[\w-]{16,}|xox[baprs]-[\w-]{10,}|eyJ[\w-]+\.eyJ[\w-]+\.[\w-]+)\b|\b(?:password|passwd|client[_ -]?secret|api[_ -]?key|access[_ -]?token|authorization)\s*[:=]|\bBearer\s+[\w.\-]{8,}/i;

function clipboardIndex(entries) {
    const rows = [];
    for (const {id, full, group} of entries) {
        if (group === "text" && (sensitiveClipboard.test(full) || !/\s/.test(full.trim()))) continue;
        const name = (group === "text" ? full : full.slice(15, -2)).trim().replace(/\s+/g, " ").normalize("NFC");
        if (name) rows.push({id, name, normalized: Match.normalize(name)});
    }
    return rows;
}

function findClipboard(index, query, limit) {
    const normalized = Match.normalize(query.slice(0, 256));
    const rows = [];
    for (const {id, name, normalized: text} of index) {
        const match = text.indexOf(normalized);
        if (match < 0) continue;
        const start = Math.max(0, match - 48);
        rows.push(result("clipboard", id, (start ? "…" : "") + name.slice(start, start + 220), "Clipboard history", {key: id}));
        if (rows.length === limit) break;
    }
    return rows;
}

function emojiIndex(text) {
    if (text.length > 1000000) return [];
    try {
        return JSON.parse(text).map(item => {
            const glyph = item.emoji, label = item.description;
            const aliases = item.aliases.concat(item.tags).join(" ").replace(/_/g, " ");
            const name = label.charAt(0).toUpperCase() + label.slice(1).toLowerCase();
            return {glyph, name, aliases, search: Match.normalize(label + " " + aliases + " " + glyph)};
        });
    } catch (_) {
        return [];
    }
}

function findEmoji(index, query) {
    const terms = Match.normalize(query.slice(0, 256)).split(" ");
    const rows = [];
    for (const {glyph, name, aliases, search} of index) {
        if (!terms.every(term => search.includes(term))) continue;
        rows.push(result("emoji", glyph, name, glyph, {aliases, glyph, value: glyph, icon: ""}));
        if (rows.length === 48) break;
    }
    return rows;
}

const sources = [
    ["apps", "Applications", "app", "system-run"],
    ["files", "Files", "file", "text-x-generic"],
    ["folders", "Folders", "folder", "folder"],
    ["windows", "Windows", "win", "window", "Focus"],
    ["settings", "Settings", "set", "preferences-system"],
    ["clipboard", "Clipboard", "clip", "edit-paste", "Clipboard"],
    ["emoji", "Emoji", "emoji", "face-smile", "Clipboard"],
    ["links", "Quicklinks", "link", "bookmark-new"],
    ["web", "Web", "web", "web-browser"],
    ["recent", "Recent files", "recent", "document-open-recent"],
    ["workspaces", "Workspaces", "ws", "view-grid"],
    ["calculator", "Calculator", "calc", "accessories-calculator", "Copy"],
    ["units", "Conversions", "unit", "accessories-calculator", "Copy"],
    ["system", "System", "sys", "utilities-system-monitor", "Preview"],
    ["process", "Processes", "process", "utilities-system-monitor", "Copy"],
    ["packages", "Packages", "pkg", "package-x-generic", "Preview"],
    ["colors", "Colors", "color", "applications-graphics", "Copy"]
];
const bySource = Object.create(null);
for (const source of sources) bySource[source[0]] = source;

function request(text) {
    const value = text.trim();
    const explicit = /^([a-z]+)(?::\s*|\s+)(.*)$/i.exec(text.replace(/^\s+/, ""));
    const prefix = explicit?.[1].toLowerCase();
    const source = prefix && sources.find(([id, , alias]) => id === prefix || alias === prefix);
    if (source) return {scope: source[0], query: explicit[2].trim(), explicit: true};
    if (/^(?:\/|~\/|\.\/|\.\.\/)/.test(value))
        return {scope: "path", query: value, explicit: false};
    if (/^https?:\/\//i.test(value)) return {scope: "url", query: value, explicit: false};
    return {scope: "", query: value, explicit: false};
}

function result(source, id, name, comment, extra = {}) {
    return Object.assign({universal: true, kind: source, id: source + ":" + id, name, comment,
                          icon: bySource[source]?.[3] || ""}, extra);
}

function shortcutIndex(bindings) {
    const groups = new Map();
    const modifiers = ["Shift", "Caps Lock", "Ctrl", "Alt", "Mod2", "Mod3", "Super", "Mod5"];
    const symbols = new Map([["Return", "Enter"], ["bracketleft", "["], ["bracketright", "]"]]);
    for (const bind of bindings) {
        if (typeof bind?.description !== "string" || bind.submap || !Number.isInteger(bind.modmask)) continue;
        const title = bind.description.trim().slice(0, 160);
        const code = bind.keycode;
        const key = typeof bind.key === "string" && bind.key ? symbols.get(bind.key) ?? bind.key
            : Number.isInteger(code) && code >= 10 && code <= 19 ? String((code - 9) % 10) : "";
        if (!title || !key) continue;
        const keys = modifiers.filter((_, i) => bind.modmask & (1 << i));
        if (!groups.has(title)) groups.set(title, new Set());
        groups.get(title).add(keys.concat(key).join("+"));
    }
    return Array.from(groups, ([title, keys]) => result("settings", "shortcut:" + title,
        title, Array.from(keys).join("  ·  "), {route: "keyboard#shortcuts", icon: "input-keyboard"}));
}

function filterActions(rows, query) {
    if (!query.trim()) return rows;
    const score = Match.textScorer(query);
    return rows.map(row => ({row, rank: score(row.name, [row.aliases, row.comment, row.id].filter(Boolean))}))
        .filter(match => Number.isFinite(match.rank)).sort((a, b) => a.rank - b.rank).map(match => match.row);
}

function windowSelector(address) {
    return typeof address === "string" && /^(?:0x)?[\da-f]{1,16}$/i.test(address) && !/^(?:0x)?0+$/i.test(address)
        ? "address:0x" + address.replace(/^0x/i, "").toLowerCase() : "";
}

function url(input) {
    const value = input.trim();
    return value.length <= 2048
        && /^https?:\/\/(?:[a-z0-9](?:[a-z0-9.\-]*[a-z0-9])?|\[[\da-f:]+\])(?::\d{1,5})?(?:[/?#][^\s\x00-\x1f\x7f\\]*)?$/i.test(value)
        ? value : "";
}

function quicklinkTarget(target) {
    if (typeof target !== "string" || target.length > 2048) return "";
    return url(target) || (/^\/[^\x00-\x1f\x7f]*$/.test(target) ? target : "");
}

const units = {
    mm: ["length", .001], cm: ["length", .01], m: ["length", 1], km: ["length", 1000],
    in: ["length", .0254], ft: ["length", .3048], yd: ["length", .9144], mi: ["length", 1609.344],
    mg: ["mass", .000001], g: ["mass", .001], kg: ["mass", 1], lb: ["mass", .45359237], oz: ["mass", .028349523125],
    ml: ["volume", .001], l: ["volume", 1], gal: ["volume", 3.785411784],
    ms: ["time", .001], s: ["time", 1], min: ["time", 60], h: ["time", 3600], day: ["time", 86400],
    b: ["storage", 1], kb: ["storage", 1000], mb: ["storage", 1e6], gb: ["storage", 1e9], tb: ["storage", 1e12],
    kib: ["storage", 1024], mib: ["storage", 1024 ** 2], gib: ["storage", 1024 ** 3], tib: ["storage", 1024 ** 4],
    c: ["temperature", 1, 273.15], f: ["temperature", 5 / 9, 273.15 - 32 * 5 / 9], k: ["temperature", 1, 0],
    "km/h": ["speed", 1 / 3.6], "m/s": ["speed", 1], mph: ["speed", .44704]
};

function convert(value) {
    const m = /^([+-]?(?:\d+(?:[.,]\d*)?|[.,]\d+))\s*°?([a-z/]+)\s*(?:to|in|->|sang)\s*°?([a-z/]+)$/i.exec(value);
    const from = m && units[m[2].toLowerCase()], to = m && units[m[3].toLowerCase()];
    if (!from || !to || from[0] !== to[0]) return "";
    const number = (Number(m[1].replace(",", ".")) * from[1] + (from[2] || 0) - (to[2] || 0)) / to[1];
    const unit = m[3].toLowerCase();
    const label = to[0] === "temperature" ? (unit === "k" ? "K" : "°" + unit.toUpperCase())
        : to[0] === "storage" ? unit.toUpperCase().replace("IB", "iB") : unit;
    return isFinite(number) ? Number(number.toPrecision(12)) + " " + label : "";
}

function color(value) {
    const hex = /^#([\da-f]{3}|[\da-f]{6})$/i.exec(value);
    const tuple = /^(rgb|hsl)\(\s*([+-]?[\d.]+)\s*[, ]\s*([\d.]+)(%?)\s*[, ]\s*([\d.]+)(%?)\s*\)$/i.exec(value);
    let rgb;
    if (hex) {
        const digits = hex[1].length === 3 ? hex[1].replace(/./g, char => char + char) : hex[1];
        rgb = [0, 2, 4].map(index => parseInt(digits.slice(index, index + 2), 16));
    } else if (tuple) {
        const parts = [Number(tuple[2]), Number(tuple[3]), Number(tuple[5])];
        if (!parts.every(Number.isFinite)) return null;
        if (tuple[1].toLowerCase() === "rgb" && !tuple[4] && !tuple[6] && parts.every(n => n >= 0 && n <= 255))
            rgb = parts.map(Math.round);
        else if (tuple[1].toLowerCase() === "hsl" && tuple[4] && tuple[6] && parts.slice(1).every(n => n >= 0 && n <= 100)) {
            const [h, s, l] = [((parts[0] % 360) + 360) % 360, parts[1] / 100, parts[2] / 100];
            const a = s * Math.min(l, 1 - l);
            rgb = [0, 8, 4].map(n => {
                const k = (n + h / 30) % 12;
                return Math.round(255 * (l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1))));
            });
        }
    }
    if (!rgb) return null;
    const [r, g, b] = rgb.map(v => v / 255);
    const max = Math.max(r, g, b), min = Math.min(r, g, b), diff = max - min;
    const l = (max + min) / 2;
    const h = !diff ? 0 : max === r ? ((g - b) / diff + 6) % 6 : max === g ? (b - r) / diff + 2 : (r - g) / diff + 4;
    return ["#" + rgb.map(n => ("0" + n.toString(16)).slice(-2)).join("").toUpperCase(),
        "rgb(" + rgb.join(", ") + ")",
        "hsl(" + Math.round(h * 60) + ", " + Math.round(diff ? 100 * diff / (1 - Math.abs(2 * l - 1)) : 0)
            + "%, " + Math.round(100 * l) + "%)"];
}

function mathQuery(text) {
    if (text.length > 160 || !/\d/.test(text) || /^\d{4}-\d{2}-\d{2}$/.test(text)) return false;
    if (/^[+-]?[\d.]+\s*%\s+(?:of|của|cua)\s+[+-]?[\d.]+$/i.test(text)) return true;
    const expression = text.replace(/\b(?:sqrt|cbrt|abs|log|ln|sin|cos|tan|exp)(?=\s*\()/gi, "")
        .replace(/\b(?:pi|e)\b|π/gi, "0").replace(/√/g, "");
    return /^[\d.(+\-][\d.\s()+*/^%−×÷-]*$/.test(expression)
        && (expression !== text || /[+*/^%−×÷]|\d\s*-\s*\d/.test(text));
}

function merge(rows, scope, query = "") {
    const needle = scope ? "" : Match.normalize(query);
    const sorted = rows.filter(entry => Number.isFinite(entry.score)).map(({item, score}) => ({
        item, score,
        tier: !needle ? 0 : score < 0 && ["calculator", "units", "colors"].includes(item.kind) ? -1
            : Match.normalize(item.name) === needle ? 0 : 1
    })).sort((a, b) => a.tier - b.tier || a.score - b.score);
    const keyFor = item => item.path || item.id || item.action || item.name;
    const top = sorted[0];
    const merged = !scope && top && ((!!needle && top.tier <= 0) || top.score <= 2) ? [sorted.shift().item] : [];
    const groups = new Map(), seen = new Set(merged.map(keyFor));
    for (const {item} of sorted) {
        const key = keyFor(item);
        if (seen.has(key)) continue;
        seen.add(key);
        const kind = item.universal ? item.kind : item.kind === "quick-action" ? "system" : "apps";
        if (!groups.has(kind)) groups.set(kind, []);
        const group = groups.get(kind);
        if (group.length < (scope ? 36 : 5)) group.push(item);
    }
    for (const group of groups.values()) merged.push(...group);
    return merged.slice(0, scope ? 36 : 32);
}
