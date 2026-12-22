.pragma library
.import "ControlRegistry.js" as Controls

var entries = [
    {id:"profile", labelKey:qsTr("Profile"), icon:"󰀄"},
    {id:"clock", labelKey:qsTr("Clock"), icon:"󰥔"},
    {id:"calendar", labelKey:qsTr("Calendar"), icon:"󰃭"},
    {id:"power", labelKey:qsTr("Power"), icon:"󰁹"},
    {id:"player", labelKey:qsTr("Media"), icon:"󰎆"},
    {id:"system", labelKey:qsTr("System"), icon:"󰍛"},
    {id:"controls", labelKey:qsTr("Quick Settings"), icon:"󰒓"}
];
var defaults = entries.map(row => row.id);
var presets = ["balanced", "compact", "media"];

function preset(name) {
    const layout = {version:1, homePreset:presets.includes(name) ? name : "balanced",
        cardOrder:defaults.slice(), controlOrder:Controls.defaults.slice(),
        hiddenCards:[], hiddenControls:[]};
    if (name === "compact") {
        layout.hiddenCards = ["calendar", "profile"];
        layout.hiddenControls = ["hotspot", "record", "vpn", "airplane"];
    } else if (name === "media") {
        layout.cardOrder = ["clock", "profile", "calendar", "power", "player", "system", "controls"];
        layout.hiddenCards = ["system", "calendar"];
        layout.controlOrder = Controls.normalizeControlOrder(["volume", "audio", "bluetooth"]);
    }
    return layout;
}

function valid(layout) {
    if (!layout || typeof layout !== "object" || Object.keys(layout).length !== 6
            || layout.version !== 1 || !presets.includes(layout.homePreset)) return false;
    function ids(list, choices, full) {
        return Array.isArray(list) && (!full || list.length === choices.length)
            && new Set(list).size === list.length && list.every(id => choices.includes(id));
    }
    return ids(layout.cardOrder, defaults, true) && ids(layout.hiddenCards, defaults, false)
        && ids(layout.controlOrder, Controls.defaults, true) && ids(layout.hiddenControls, Controls.defaults, false);
}

function normalize(layout) {
    const out = preset(layout?.homePreset);
    if (!layout) return out;
    out.controlOrder = Controls.normalizeControlOrder(layout.controlOrder);
    out.cardOrder = Controls.ordered(layout.cardOrder, defaults);
    out.hiddenControls = Controls.defaults.filter(id => layout.hiddenControls?.includes(id));
    out.hiddenCards = defaults.filter(id => layout.hiddenCards?.includes(id));
    return out;
}
