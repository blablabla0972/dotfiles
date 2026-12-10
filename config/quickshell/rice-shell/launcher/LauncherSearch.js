const categoryTokens = {
    Internet: ["Network"],
    Development: ["Development"],
    Multimedia: ["AudioVideo", "Audio", "Video", "Graphics"],
    System: ["System", "Utility"],
    Settings: ["Settings"]
};

function normalize(text) {
    return (text || "").toLowerCase().normalize("NFD")
        .replace(/[\u0300-\u036f]/g, "").replace(/\u0111/g, "d")
        .trim().replace(/\s+/g, " ");
}

function matchesCategory(app, category) {
    if (!category || category === "All") return true;
    const tokens = categoryTokens[category];
    return Array.isArray(tokens) && !!app?.categories?.some(token => tokens.includes(token));
}

function indexApps(apps) {
    const records = apps.filter(app => app && app.name && !app.noDisplay).map(app => {
        const metadata = [app.id, app.genericName, app.comment].concat(Array.from(app.keywords || []));
        const record = textRecord(app.name, metadata);
        record.app = app;
        record.id = app.id;
        return record;
    });
    const alphabetical = records.slice().sort((a, b) => a.name.localeCompare(b.name)
        || (a.app.id || "").localeCompare(b.app.id || ""));
    alphabetical.forEach((record, index) => { record.order = index; });
    return records;
}

function textRecord(text, metadata) {
    const name = normalize(text);
    const words = name.match(/[a-z0-9\u0080-\uffff]+/g) || [];
    return {name, words, mask: textMask(name), wordStarts: "\n" + words.join("\n"),
        acronym: words.map(word => word[0]).join(""), metadata: metadata.map(normalize).join("\n")};
}

function oneEditAway(a, b) {
    if (Math.abs(a.length - b.length) > 1) return false;
    let left = 0;
    while (left < a.length && left < b.length && a[left] === b[left]) left++;
    if (a.length === b.length)
        return a.slice(left + 1) === b.slice(left + 1)
            || (a[left] === b[left + 1] && a[left + 1] === b[left] && a.slice(left + 2) === b.slice(left + 2));
    return a.length > b.length ? a.slice(left + 1) === b.slice(left)
                               : a.slice(left) === b.slice(left + 1);
}

function textMask(text) {
    let mask = 0;
    for (let index = 0; index < text.length; index++) mask |= 1 << (text.charCodeAt(index) & 31);
    return mask;
}

function matchTerm(record, {term, characters, mask, wordPrefix}) {
    if (record.name.startsWith(term)) return 4;
    if (record.wordStarts.includes(wordPrefix)) return 8;
    if (record.name.includes(term)) return 12;
    if (term.length >= 2 && record.acronym === term) return 13;
    if (term.length >= 3 && (record.mask & mask) === mask) {
        let index = -1;
        for (let i = 0; i < characters.length; i++) {
            index = record.name.indexOf(characters[i], index + 1);
            if (index < 0) break;
        }
        if (index >= 0) return 16 + Math.min(index + 1 - term.length, 15);
    }
    if (term.length >= 4 && record.words.some(word => oneEditAway(word, term))) return 32;
    return record.metadata.includes(term) ? 40 : Infinity;
}

function recordScorer(query) {
    const normalized = normalize(query);
    const terms = normalized.split(" ").map(term => ({
        term, characters: Array.from(term), mask: textMask(term), wordPrefix: "\n" + term
    }));
    return record => {
        if (record.name === normalized) return 0;
        if (record.name.startsWith(normalized)) return 1;
        let rank = 0;
        for (const term of terms) {
            rank += matchTerm(record, term);
            if (!Number.isFinite(rank)) break;
        }
        return rank;
    };
}

function textScorer(query) {
    const rank = recordScorer(query);
    return (text, metadata = []) => rank(textRecord(text, metadata));
}

function searchRankedApps(records, query, favorites = [], recents = [], frequency = {}) {
    const rankRecord = recordScorer(query);
    const matches = [];
    for (const record of records) {
        const rank = rankRecord(record);
        if (!Number.isFinite(rank)) continue;
        const id = record.id;
        const recent = recents.indexOf(id);
        const boost = (favorites.includes(id) ? 0.4 : 0)
            + Math.min(Number.isInteger(frequency[id]) ? frequency[id] : 0, 10) * 0.03
            + (recent >= 0 ? 0.2 / (1 + recent) : 0);
        matches.push({ record, score: rank - boost });
    }
    matches.sort((a, b) => a.score - b.score || a.record.order - b.record.order);
    return matches.slice(0, 40).map(match => ({item: match.record.app, score: match.score}));
}
