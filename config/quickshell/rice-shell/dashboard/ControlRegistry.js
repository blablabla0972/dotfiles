.pragma library

function entry(id, labelKey, icon, kind, drawer, capability) {
    return {id, labelKey, icon, kind, drawer, capability};
}

var entries = [
    entry("volume", qsTr("Volume"), "󰕾", "slider", "", "output"),
    entry("brightness", qsTr("Brightness"), "󰃠", "slider", "", "backlight"),
    entry("wifi", qsTr("Wi-Fi"), "󰖩", "tile", "wifi", "wifi"),
    entry("bluetooth", qsTr("Bluetooth"), "󰂯", "tile", "bluetooth", "bluetooth"),
    entry("hotspot", qsTr("Hotspot"), "󰀃", "tile", "hotspot", "hotspot"),
    entry("dnd", qsTr("Do Not Disturb"), "󰂛", "tile", "dnd", ""),
    entry("audio", qsTr("Sound"), "󰕾", "tile", "audio", "output"),
    entry("night-light", qsTr("Night Light"), "󰖔", "tile", "night-light", ""),
    entry("awake", qsTr("Awake"), "󰅶", "tile", "awake", ""),
    entry("record", qsTr("Record screen"), "󰻃", "tile", "capture-results", "recorder"),
    entry("power-profile", qsTr("Power profile"), "󰾅", "tile", "", "power"),
    entry("vpn", qsTr("Tailscale"), "󰖂", "tile", "", "tailscale"),
    entry("airplane", qsTr("Airplane mode"), "󰀝", "tile", "", "rfkill")
];
var defaults = entries.map(row => row.id);
var sliderIds = entries.filter(row => row.kind === "slider").map(row => row.id);

function grouped(ids) {
    // Preserve the user's order within the fixed and scrolling sections.
    return { sliders: ids.filter(id => sliderIds.includes(id)),
        tiles: ids.filter(id => !sliderIds.includes(id)) };
}

function ordered(ids, known) {
    const input = Array.isArray(ids) ? ids : [];
    return Array.from(new Set(input.filter(id => known.includes(id)).concat(known)));
}

function normalizeControlOrder(ids) {
    return ordered(ids, defaults);
}
