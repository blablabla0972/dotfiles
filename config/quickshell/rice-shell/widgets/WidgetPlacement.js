.pragma library

var defaults = [
    {id:"clock", kind:"clock", output:"", x:24, y:24, width:268, height:92},
    {id:"calendar", kind:"calendar", output:"", x:24, y:128, width:268, height:248},
    {id:"focus", kind:"focus", output:"", x:24, y:388, width:268, height:86}
];

function valid(rows) {
    if (!Array.isArray(rows) || rows.length > defaults.length) return false;
    const ids = new Set();
    for (const row of rows) {
        if (!row || typeof row !== "object" || Object.keys(row).length !== 7 || row.id !== row.kind
                || ids.has(row.id) || !defaults.some(item => item.kind === row.kind)
                || typeof row.output !== "string" || row.output.length > 128 || /[\x00-\x1f\x7f-\x9f]/.test(row.output)
                || ![row.x, row.y, row.width, row.height].every(v => Number.isInteger(v) && Math.abs(v) <= 65535)
                || row.width < 1 || row.height < 1) return false;
        ids.add(row.id);
    }
    return true;
}

function owner(row, outputs) {
    return outputs.includes(row.output) ? row.output : outputs[0] ?? "";
}

// x and y belong to a logical work area, even on outputs left of the origin.
function fit(row, width, height) {
    const w = Math.min(Math.max(1, Math.floor(width)), Math.max(214, Math.round(row.width)));
    const h = Math.min(Math.max(1, Math.floor(height)), Math.max(row.kind === "calendar" ? 238 : 84, Math.round(row.height)));
    return Object.assign({}, row, {width:w, height:h, x:Math.max(0, Math.min(Math.round(row.x), Math.floor(width) - w)),
        y:Math.max(0, Math.min(Math.round(row.y), Math.floor(height) - h))});
}
