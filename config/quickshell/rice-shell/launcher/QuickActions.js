.pragma library
.import "LauncherSearch.js" as Match
.import "../settings/Registry.js" as Registry

function calculate(expression, certify = false) {
    if (expression.length > 512) return {error: "Expression is too long"};
    let rest = expression;
    let exact = true, divideByZero = false;
    const operators = [/^[+-]/, /^[*/]/];
    function take(pattern) {
        rest = rest.replace(/^\s+/, "");
        const token = pattern.exec(rest)?.[0] || "";
        rest = rest.slice(token.length);
        return token;
    }
    function checked(value) {
        if (!Number.isFinite(value)) throw new Error("Number out of range");
        if (Number.isInteger(value) && !Number.isSafeInteger(value))
            throw new Error("Exact calculation requires qalc");
        // ponytail: certify small integer intermediates; qalc handles exact fractions and large numbers.
        exact = exact && Number.isInteger(value) && Math.abs(value) <= 999999999;
        return value;
    }
    function parse(level) {
        if (level === operators.length) {
            const sign = take(/^[+-]/);
            if (sign) return (sign === "-" ? -1 : 1) * parse(level);
            if (take(/^\(/)) {
                const value = parse(0);
                if (!take(/^\)/)) throw new Error("Expected a closing parenthesis");
                return value;
            }
            const number = take(/^(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?/i);
            if (!number) throw new Error("Expected a number or parenthesis");
            exact = exact && /^\d+(?:\.0*)?(?:e[+-]?0+)?$/i.test(number);
            return checked(Number(number));
        }
        let value = parse(level + 1);
        for (let op; (op = take(operators[level])); ) {
            const next = parse(level + 1);
            if (op === "/" && next === 0) {
                divideByZero = true;
                value = 0;
            } else {
                if (op === "/") exact = exact && value % next === 0;
                value = checked(op === "+" ? value + next : op === "-" ? value - next
                    : op === "*" ? value * next : value / next);
            }
        }
        return value;
    }
    try {
        if (!rest.trim()) return {error: "Enter an expression"};
        const value = parse(0);
        if (rest.trim()) throw new Error("Unexpected input");
        if (certify && !exact && !divideByZero) return {error: "Exact calculation requires qalc"};
        const rounded = Number(value.toPrecision(15));
        const result = divideByZero ? {error: "Cannot divide by zero"}
            : {value: String(Number.isSafeInteger(value) || !Number.isFinite(rounded) ? value : rounded)};
        if (certify && exact) result.exact = true;
        return result;
    } catch (error) {
        return {error: divideByZero ? "Cannot divide by zero" : error.message};
    }
}

const actions = [
    {action: "volume-up", name: "Volume up", aliases: "vol louder tang am luong", comment: "+5 percentage points", icon: "󰎈", category: "Audio & media"},
    {action: "volume-down", name: "Volume down", aliases: "vol quieter giam am luong", comment: "-5 percentage points", icon: "󰎈", category: "Audio & media"},
    {action: "volume-mute", name: "Toggle output mute", aliases: "volume speaker audio mute", icon: "󰎈", category: "Audio & media"},
    {action: "mic-mute", name: "Toggle microphone mute", aliases: "mic input", icon: "󰎈", category: "Audio & media"},
    {action: "audio", name: "Open Audio", aliases: "speaker sound devices", comment: "Control Center", icon: "󰎈", category: "Audio & media"},
    {"action": "volume-mute-on", "name": "Mute output", "aliases": "silence speaker audio tat tieng", "icon": "󰝟", "category": "Audio & media"},
    {"action": "volume-mute-off", "name": "Unmute output", "aliases": "speaker audio bat tieng", "icon": "󰕾", "category": "Audio & media"},
    {"action": "mic-mute-on", "name": "Mute microphone", "aliases": "mic input tat mic", "icon": "󰍭", "category": "Audio & media"},
    {"action": "mic-mute-off", "name": "Unmute microphone", "aliases": "mic input bat mic", "icon": "󰍬", "category": "Audio & media"},
    {"action": "mic-up", "name": "Microphone louder", "aliases": "mic input gain tang am luong mic", "icon": "󰍬", "category": "Audio & media"},
    {"action": "mic-down", "name": "Microphone quieter", "aliases": "mic input gain giam am luong mic", "icon": "󰍬", "category": "Audio & media"},
    {"action": "media-toggle", "name": "Play / pause media", "aliases": "music play pause toggle nhac phat dung", "icon": "󰐎", "category": "Audio & media"},
    {"action": "media-play", "name": "Play media", "aliases": "resume music phat nhac", "icon": "󰐊", "category": "Audio & media"},
    {"action": "media-pause", "name": "Pause media", "aliases": "stop playing music dung nhac", "icon": "󰏤", "category": "Audio & media"},
    {"action": "media-next", "name": "Next track", "aliases": "next song skip bai tiep", "icon": "󰒭", "category": "Audio & media"},
    {"action": "media-prev", "name": "Previous track", "aliases": "previous song back bai truoc", "icon": "󰒮", "category": "Audio & media"},
    {"action": "media-loop", "name": "Cycle repeat mode", "aliases": "music loop repeat lap lai", "icon": "󰑖", "category": "Audio & media"},
    {action: "brightness-up", name: "Brightness up", aliases: "backlight brighter", comment: "+10 percentage points", icon: "󰃠", category: "Display & appearance"},
    {action: "brightness-down", name: "Brightness down", aliases: "backlight dimmer", comment: "-10 percentage points", icon: "󰃠", category: "Display & appearance"},
    {action: "night-light", name: "Toggle Night Light", aliases: "redshift warm", icon: "󰃠", category: "Display & appearance"},
    {action: "night-light-on", name: "Turn Night Light on", aliases: "night light", icon: "󰃠", category: "Display & appearance"},
    {action: "night-light-off", name: "Turn Night Light off", aliases: "night light", icon: "󰃠", category: "Display & appearance"},
    {action: "wallpaper", name: "Open Wallpaper Switcher", aliases: "background wallpaper hinh nen", icon: "󰸉", category: "Display & appearance"},
    {"action": "theme-dark", "name": "Use dark theme", "aliases": "dark mode theme toi giao dien toi", "icon": "󰖔", "category": "Display & appearance"},
    {"action": "theme-light", "name": "Use light theme", "aliases": "light mode theme sang giao dien sang", "icon": "󰖨", "category": "Display & appearance"},
    {"action": "wifi", "name": "Open Wi-Fi", "aliases": "wireless internet mang ket noi", "icon": "󰖩", "category": "Connectivity"},
    {"action": "wifi-on", "name": "Turn Wi-Fi on", "aliases": "wifi wireless bat wifi", "icon": "󰖩", "category": "Connectivity"},
    {"action": "wifi-off", "name": "Turn Wi-Fi off", "aliases": "wifi wireless tat wifi", "icon": "󰖪", "category": "Connectivity", "confirm": true},
    {"action": "bluetooth", "name": "Open Bluetooth", "aliases": "pair devices ghep doi", "icon": "󰂯", "category": "Connectivity"},
    {"action": "bluetooth-on", "name": "Turn Bluetooth on", "aliases": "bluetooth bat bluetooth", "icon": "󰂯", "category": "Connectivity"},
    {"action": "bluetooth-off", "name": "Turn Bluetooth off", "aliases": "bluetooth tat bluetooth", "icon": "󰂲", "category": "Connectivity", "confirm": true},
    {"action": "hotspot", "name": "Open Hotspot", "aliases": "tethering share internet chia se mang", "icon": "󰀂", "category": "Connectivity"},
    {action: "awake", name: "Toggle Awake", aliases: "caffeine idle inhibit", icon: "󰐥", category: "Power & session"},
    {action: "awake-on", name: "Turn Awake on", aliases: "caffeine", icon: "󰐥", category: "Power & session"},
    {action: "awake-off", name: "Turn Awake off", aliases: "caffeine", icon: "󰐥", category: "Power & session"},
    {action: "power", name: "Open Power", aliases: "battery profiles", comment: "Control Center", icon: "󰐥", category: "Power & session"},
    {"action": "profile-saver", "name": "Use power saver", "aliases": "battery power profile tiet kiem pin", "icon": "󰁹", "category": "Power & session"},
    {"action": "profile-balanced", "name": "Use balanced power mode", "aliases": "battery power profile can bang", "icon": "󰾅", "category": "Power & session"},
    {"action": "profile-performance", "name": "Use performance mode", "aliases": "power profile high performance hieu nang", "icon": "󰓅", "category": "Power & session"},
    {"action": "profile-gaming", "name": "Use gaming mode", "aliases": "gaming game performance choi game", "icon": "󰊗", "category": "Power & session"},
    {"action": "profile-coding-focus", "name": "Use coding focus mode", "aliases": "coding focus lap trinh tap trung", "icon": "󰆍", "category": "Power & session"},
    {"action": "profile-auto", "name": "Use automatic Rice profiles", "aliases": "automatic auto adaptive tu dong", "icon": "󰖩", "category": "Power & session"},
    {"action": "session", "name": "Open Power Menu", "aliases": "session shutdown reboot restart logout sign out suspend sleep tat may khoi dong lai dang xuat", "icon": "󰐥", "category": "Power & session"},
    {"action": "lock", "name": "Lock screen", "aliases": "lock session khoa man hinh", "icon": "󰌾", "category": "Power & session"},
    {action: "home", name: "Open Home", aliases: "dashboard", comment: "Control Center", icon: "󰕰", category: "Desktop & tools"},
    {action: "system", name: "Open System", aliases: "system controls", comment: "Control Center", icon: "󰕰", category: "Desktop & tools"},
    {action: "notifications", name: "Open Notifications", aliases: "notification history", comment: "Control Center", icon: "󰕰", category: "Desktop & tools"},
    {action: "config", name: "Open Shell Settings", aliases: "config session preferences", comment: "Control Center", icon: "󰕰", category: "Desktop & tools"},
    {action: "clipboard", name: "Open Clipboard History", aliases: "clipboard paste bo nho tam", icon: "󰅇", category: "Desktop & tools"},
    {action: "screenshot", name: "Capture Screen Region", aliases: "screenshot print screen chup man hinh", icon: "󰹑", category: "Desktop & tools"},
    {action: "screen-ocr", name: "Copy Text from Screen", aliases: "ocr vie eng nhan dang chu sao chep van ban", icon: "󰊄", category: "Desktop & tools"},
    {action: "screen-qr", name: "Scan QR Code", aliases: "qr code scan quet ma", icon: "󰐲", category: "Desktop & tools"},
    {action: "windows", name: "Switch Windows", aliases: "window switcher tasks", icon: "󰖲", category: "Desktop & tools"},
    {action: "open-settings", name: "Open Settings", aliases: "rice settings preferences system cai dat", comment: "Rice Settings", icon: "󰕰", category: "Desktop & tools"},
    {"action": "screenshot-full", "name": "Capture full screen", "aliases": "fullscreen screenshot print screen chup toan man hinh", "icon": "󰹑", "category": "Desktop & tools"},
    {"action": "workspace-next", "name": "Next workspace", "aliases": "desktop workspace tiep theo", "icon": "󰒭", "category": "Desktop & tools"},
    {"action": "workspace-prev", "name": "Previous workspace", "aliases": "desktop workspace truoc", "icon": "󰒮", "category": "Desktop & tools"},
    {"action": "workspace-empty", "name": "Open empty workspace", "aliases": "desktop workspace trong", "icon": "󰝦", "category": "Desktop & tools"},
    {"action": "scratchpad", "name": "Toggle special workspace", "aliases": "scratchpad special desktop", "icon": "󰘔", "category": "Desktop & tools"},
    {action: "dnd", name: "Toggle Do Not Disturb", aliases: "dnd silence khong lam phien", icon: "󰂛", category: "Notifications"},
    {action: "dnd-on", name: "Turn Do Not Disturb on", aliases: "bat khong lam phien", icon: "󰂛", category: "Notifications"},
    {action: "dnd-off", name: "Turn Do Not Disturb off", aliases: "tat khong lam phien", icon: "󰂚", category: "Notifications"},
    {"action": "clear-notifications", "name": "Clear notification history", "aliases": "delete notifications xoa thong bao", "icon": "󰂚", "category": "Notifications", "confirm": true},
    ...Registry.launcherActions(),
    {action: "clear-recents", name: "Clear Recent Apps", aliases: "clear usage history", icon: "󰒔", category: "Maintenance"},
    {action: "clear-calculations", name: "Clear Calculator History", aliases: "clear math history", icon: "󰒔", category: "Maintenance"},
    {action: "reload", name: "Reload Rice Shell", aliases: "refresh shell", comment: "Apply shell configuration", icon: "󰒔", category: "Maintenance"},
    {"action": "regenerate-theme", "name": "Regenerate adaptive palette", "aliases": "matugen wallpaper colors bang mau", "icon": "󰏘", "category": "Maintenance", "confirm": true},
    {"action": "reload-hyprland", "name": "Reload Hyprland", "aliases": "compositor refresh reload config", "icon": "󰒔", "category": "Maintenance", "confirm": true}
];

const actionById = new Map(actions.map(item => [item.action, item]));
const pinLimit = 4;

function pinnable(id) {
    return actionById.has(id);
}

const levels = [
    [["vol", "volume"], "volume", 0, 150, "󰕾"],
    [["brightness", "backlight"], "brightness", 5, 100, "󰃠"],
    [["mic", "microphone"], "mic", 0, 100, "󰍬"]
];

const searchableActions = actions.map(item => {
    const name = Match.normalize(item.name), aliases = Match.normalize(item.aliases);
    const haystack = [name, aliases, item.action.replace(/-/g, " "), Match.normalize(item.comment)].join(" ");
    return {item, name, aliases: aliases.split(" "), haystack};
});

function actionMatches(key, terms) {
    if (!key) return actions;
    const exact = actionById.get(key) || actionById.get(key.replace(/ /g, "-"));
    if (exact) return [exact];
    const buckets = [[], [], [], []];
    for (const {item, name, aliases, haystack} of searchableActions) {
        if (name === key) buckets[0].push(item);
        else if (name.startsWith(key)) buckets[1].push(item);
        else if (aliases.includes(key)) buckets[2].push(item);
        else if (terms.every(term => haystack.includes(term))) buckets[3].push(item);
    }
    return buckets[0].concat(buckets[1], buckets[2], buckets[3]);
}

function focusActions(query) {
    const match = /^(?:focus|timer)(?: (.*))?$/.exec(Match.normalize(query));
    if (!match) return null;
    const presets = [15, 25, 45, 60];
    const minutes = Number(match[1]);
    if (match[1] !== undefined && (!/^\d{1,3}$/.test(match[1]) || (minutes < 1 || minutes > 180)))
        return [{ kind: "message", name: "Invalid focus duration", comment: "Enter 1–180 minutes", disabled: true }];
    return (match[1] === undefined ? presets : [minutes]).map(duration => ({
        kind: "quick-action", action: "focus-start", argument: duration,
        name: "Focus for " + duration + " minutes", glyph: "󰔛", comment: "Start focus timer"
    }));
}

function findActions(query, statuses, availability) {
    const focus = focusActions(query);
    if (focus) return focus;
    const key = Match.normalize(query)
        .replace(/^am luong\b/, "volume").replace(/^do sang\b/, "brightness")
        .replace(/^(?:dnd|do not disturb) (on|off)$/, "dnd-$1")
        .replace(/^night light (on|off)$/, "night-light-$1")
        .replace(/^(?:awake|caffeine) (on|off)$/, "awake-$1")
        .replace(/^wi-fi\b/, "wifi")
        .replace(/^microphone (?=\d)/, "mic ");
    const terms = key.split(" ");
    const level = levels.find(entry => entry[0].includes(terms[0]));
    if (level && terms.length > 1 && /^[+-]?(?:\d|\.)/.test(terms[1])) {
        const [, label, min, max, glyph] = level;
        const percent = Number(terms[1].replace(/%$/, ""));
        if (terms.length !== 2 || !/^\d+(?:\.\d+)?%?$/.test(terms[1]) || !Number.isFinite(percent) || percent < min || percent > max)
            return [{kind: "message", name: "Invalid " + label, comment: "Enter " + min + "-" + max + "%", disabled: true}];
        return [{kind: "quick-action", action: label + "-set", argument: percent,
                 name: "Set " + (label === "mic" ? "microphone" : label) + " to " + percent + "%",
                 comment: statuses?.[label + "-up"] || statuses?.[label] || "", disabled: availability?.[label + "-up"] === false,
                 glyph}];
    }

    const matches = actionMatches(key, terms).map(item => {
        const status = statuses?.[item.action] || statuses?.[item.action.replace(/-(?:on|off)$/, "")];
        const toggle = item.action === "dnd" || item.action === "night-light" || item.action === "awake";
        const name = toggle && (status === "On" || status === "Off")
            ? "Turn " + item.name.slice(7) + (status === "On" ? " off" : " on") : item.name;
        return {kind: "quick-action", action: item.action, name, glyph: item.icon || "›",
                category: key ? "" : item.category,
                confirm: !!item.confirm || item.action === "reload" || item.action.startsWith("clear-"),
                disabled: availability?.[item.action] === false,
                comment: [status, item.action.startsWith("dnd") ? statuses?.dndReason : "",
                    item.comment || item.category].filter(Boolean).join(" · ")};
    });
    if (level && terms.length === 1) {
        const [, label, , , glyph] = level;
        matches.push({kind: "message", name: "Set " + label, comment: "Type :" + label + " 50", disabled: true, glyph});
    }
    return matches;
}
