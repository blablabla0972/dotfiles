.pragma library

// Only admission uses civil time. All durations, including replay protection,
// use elapsed boot time. Remember exact generations across civil clock jumps.
const startWindow = 60000;
const terminalHold = 4000;
const maxLifetime = 7200000;
const kinds = ["task", "build", "download", "upload", "transfer"];
const terminal = ["completed", "failed", "cancelled", "expired"];
const live = ["running", "paused"];
const priorities = { recording: 0, privacy: 1, focus: 2, stopwatch: 3, device: 4 };

function registry() {
    return { bootClock: true, rows: [], closed: Object.create(null), recent: [], now: 0, second: -1, writes: 0 };
}

function identity(row) {
    return row ? row.kind + ":" + row.id + ":" + row.generation : "";
}

function owner(name, outputs, focused) {
    if (outputs.includes(name)) return name;
    if (!name && outputs.includes(focused)) return focused;
    return outputs.slice().sort()[0] || "";
}

function rehome(rows, outputs, focused) {
    return rows.map(row => {
        const monitor = owner(row.monitor, outputs, focused);
        return monitor === row.monitor || !monitor ? row : Object.assign({}, row, { monitor });
    });
}

function forOutput(rows, monitor) {
    if (!monitor) return [];
    return rows.filter(row => row.monitor === monitor).sort((a, b) => {
        return (priorities[a.kind] ?? 5) - (priorities[b.kind] ?? 5)
            || a.createdAt - b.createdAt || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
    });
}

function civilRow(row, offset) {
    return Object.assign({}, row, { createdAt: row.createdAt + offset,
        updatedAt: row.updatedAt + offset, expiresAt: row.expiresAt + offset });
}

function restoreExternal(json, clock, wall) {
    let saved;
    try { saved = JSON.parse(json); } catch (_) { return registry(); }
    if (!Array.isArray(saved?.rows) || !saved.closed || clock < 0) return registry();
    if (saved.bootClock) return saved.now > clock ? registry() : sweep(saved, clock);
    // A hot reload can still carry the former wall-clock representation.
    const migrated = registry();
    migrated.rows = saved.rows.map(row => civilRow(row, clock - wall));
    for (const id of Object.keys(saved.closed))
        migrated.closed[id + ":" + saved.closed[id]] = clock + startWindow + 5000;
    return sweep(migrated, clock);
}

function sweep(state, clock) {
    const now = Math.max(clock, state.now);
    const closed = Object.assign(Object.create(null), state.closed);
    const rows = [];
    for (const row of state.rows) {
        if (terminal.includes(row.status) && row.expiresAt <= now) continue;
        if (live.includes(row.status) && row.expiresAt <= now) {
            closed[row.id + ":" + row.generation] = now + startWindow + 5000;
            if (row.expiresAt + terminalHold > now)
                rows.push(Object.assign({}, row, { status: "expired", expiresAt: row.expiresAt + terminalHold }));
        } else {
            rows.push(row);
        }
    }
    // A clock correction can make a previously valid generation current again.
    // Keep the last 256 retired identities without reserving live capacity.
    const expired = Object.keys(closed).filter(id => closed[id] <= now);
    for (const id of expired) delete closed[id];
    const recent = expired.length ? (state.recent ?? []).concat(expired).slice(-256) : state.recent;
    const unchanged = rows.length === state.rows.length && rows.every((row, index) => row === state.rows[index]);
    return Object.assign({}, state, { rows: unchanged ? state.rows : rows, closed, recent, now });
}

function validString(value, limit, required = false) {
    return typeof value === "string" && value.length <= limit
        && (!required || value.trim().length > 0) && !/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/.test(value);
}

function request(registry, action, payload, clock, outputs, focused, wall = clock) {
    let state = registry;
    const error = code => ({ registry: state, response: { ok: false, error: code } });
    if (clock < 0) return error("clock-unavailable");
    if (typeof payload !== "string" || payload.length < 1 || payload.length > 4096) return error("invalid-size");
    let data;
    try { data = JSON.parse(payload); } catch (_) { return error("invalid-json"); }
    if (!data || typeof data !== "object" || Array.isArray(data)) return error("invalid-object");
    const starting = action === "start";
    const ending = action === "end";
    const allowed = starting ? ["id", "generation", "kind", "source", "title", "subtitle", "progress", "ttlMs", "monitor"]
        : ending ? ["id", "generation", "revision", "status", "subtitle"]
        : ["id", "generation", "revision", "title", "subtitle", "progress", "ttlMs", "status"];
    if (Object.keys(data).some(key => !allowed.includes(key))) return error("unknown-field");
    if (typeof data.id !== "string" || !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(data.id))
        return error("invalid-id");
    if (!Number.isSafeInteger(data.generation) || data.generation <= 0) return error("invalid-generation");
    if (!starting && (!Number.isSafeInteger(data.revision) || data.revision <= 0)) return error("invalid-revision");
    if (("title" in data || starting) && !validString(data.title, 120, true)) return error("invalid-title");
    if ("subtitle" in data && !validString(data.subtitle, 240)) return error("invalid-subtitle");
    if ("progress" in data && data.progress !== null
        && (!Number.isFinite(data.progress) || data.progress < 0 || data.progress > 1)) return error("invalid-progress");
    if ("ttlMs" in data && (!Number.isInteger(data.ttlMs) || data.ttlMs < 5000 || data.ttlMs > 300000))
        return error("invalid-ttl");
    if (ending ? !terminal.slice(0, 3).includes(data.status) : ("status" in data && !live.includes(data.status)))
        return error("invalid-status");

    const now = Math.max(clock, state.now);
    const second = Math.floor(now / 1000);
    if (state.second === second && state.writes >= 256) return error("rate-limit");
    state = sweep(state, now);
    state.second = second;
    state.writes = (registry.second === second ? registry.writes : 0) + 1;
    const key = data.id + ":" + data.generation;
    const retired = state.closed[key] !== undefined || state.recent?.includes(key);
    const index = state.rows.findIndex(row => row.id === data.id);
    const old = state.rows[index];
    let row;
    if (starting) {
        if (!kinds.includes(data.kind)) return error("invalid-kind");
        if (["recording", "focus", "stopwatch", "media"].includes(data.id.toLowerCase())) return error("reserved-id");
        if ("source" in data && !validString(data.source, 48, true)) return error("invalid-source");
        if ("monitor" in data && (!validString(data.monitor, 64, true) || !outputs.includes(data.monitor)))
            return error("invalid-monitor");
        if (data.generation < wall - startWindow || data.generation > wall + 5000 || retired) return error("stale-generation");
        if (old) return error("duplicate");
        if (state.rows.length >= 16 || Object.keys(state.closed).length + state.rows.length >= 256)
            return error("capacity");
        row = {
            id: data.id, generation: data.generation, revision: 0, kind: data.kind,
            source: data.source ?? "External", title: data.title, subtitle: data.subtitle ?? "",
            progress: data.progress ?? null, status: "running", createdAt: now, updatedAt: now,
            expiresAt: now + (data.ttlMs ?? 60000), ttlMs: data.ttlMs ?? 60000,
            monitor: owner(data.monitor ?? "", outputs, focused), capabilities: []
        };
        state.rows = state.rows.concat(row);
    } else {
        if (!old) return error(retired ? "terminal" : "not-found");
        if (old.generation !== data.generation) return error("stale-generation");
        if (terminal.includes(old.status)) return error("terminal");
        if (data.revision <= old.revision) return error("stale-revision");
        const ttlMs = data.ttlMs ?? old.ttlMs;
        row = Object.assign({}, old, {
            title: data.title ?? old.title, subtitle: data.subtitle ?? old.subtitle,
            progress: "progress" in data ? data.progress : old.progress,
            revision: data.revision, status: data.status ?? old.status, ttlMs, updatedAt: now,
            expiresAt: ending ? now + terminalHold : Math.min(old.createdAt + maxLifetime, now + ttlMs)
        });
        state.rows = state.rows.slice();
        state.rows[index] = row;
        if (ending) state.closed[row.id + ":" + row.generation] = now + startWindow + 5000;
    }
    return { registry: state, response: { ok: true, id: row.id, generation: row.generation,
        revision: row.revision, status: row.status, expiresAt: row.expiresAt + wall - now } };
}

function bootTime(text) {
    const matched = /^(\d{1,10}(?:\.\d{1,3})?)\s/.exec(text);
    return matched ? Math.round(Number(matched[1]) * 1000) : -1;
}

function focusDuration(minutes) {
    return Number.isInteger(minutes) && minutes >= 1 && minutes <= 180;
}

function focusStart(minutes, now, monitor, phase = "work") {
    if (!focusDuration(minutes) || !Number.isSafeInteger(now) || now < 0 || !["work", "break"].includes(phase)) return null;
    const duration = minutes * 60000;
    return { id: "focus", kind: "focus", source: "Rice Shell", generation: now + 1, revision: 0,
        status: "running", createdAt: now, updatedAt: now, deadline: now + duration,
        duration, remaining: duration, expiresAt: now + duration, monitor, phase };
}

function focusRemaining(row, now) {
    return row.status === "paused" ? row.remaining : row.status === "running"
        ? Math.min(row.duration, Math.max(0, row.deadline - now))
        : row.status === "cancelled" || row.status === "expired" ? row.remaining : 0;
}

function focusCommand(row, action, now) {
    if (!row || terminal.includes(row.status) || now < row.updatedAt) return row;
    const next = Object.assign({}, row, { revision: row.revision + 1, updatedAt: now });
    const left = focusRemaining(row, now);
    if (row.status === "running" && left === 0)
        return Object.assign(next, { status: "completed", expiresAt: now + terminalHold });
    if (row.status === "paused" && now >= row.expiresAt)
        return Object.assign(next, { status: "expired", expiresAt: now + terminalHold });
    if (action === "end")
        return Object.assign(next, { status: "cancelled", remaining: left, expiresAt: now + terminalHold });
    if (action === "pause" && row.status === "running")
        return Object.assign(next, { status: "paused", remaining: left, expiresAt: now + 86400000 });
    if (action === "resume" && row.status === "paused" && now < row.expiresAt)
        return Object.assign(next, { status: "running", deadline: now + left, expiresAt: now + left });
    return row;
}

function restoreFocus(json, now) {
    if (typeof json !== "string" || json.length > 1024) return null;
    let row;
    try { row = JSON.parse(json); } catch (_) { return null; }
    if (!row || row.kind !== "focus" || row.id !== "focus" || row.source !== "Rice Shell"
        || !validString(row.monitor, 64) || !live.concat(terminal).includes(row.status)
        || (row.phase !== undefined && !["work", "break"].includes(row.phase))
        || !focusDuration(row.duration / 60000)
        || ![row.createdAt, row.updatedAt, row.deadline, row.remaining, row.expiresAt, row.revision].every(
            value => Number.isSafeInteger(value) && value >= 0)
        || row.createdAt > row.updatedAt || row.updatedAt > now || row.generation !== row.createdAt + 1
        || row.remaining > row.duration || row.deadline < row.createdAt
        || row.deadline > row.updatedAt + row.duration || row.expiresAt > row.updatedAt + 86400000
        || (row.status === "running" && row.expiresAt !== row.deadline)
        || (row.status === "paused" && (row.remaining === 0 || row.expiresAt - row.updatedAt !== 86400000))
        || (terminal.includes(row.status) && (row.expiresAt <= now || row.expiresAt - row.updatedAt !== terminalHold)))
        return null;
    return focusCommand(row, "tick", now);
}

function stopwatchStart(now, monitor, previousGeneration = 0) {
    if (!Number.isSafeInteger(now) || now < 0 || !validString(monitor, 64)) return null;
    // Two starts can share the same /proc/uptime sample. Never reuse a control key.
    const generation = Math.max(now, previousGeneration) + 1;
    if (!Number.isSafeInteger(generation)) return null;
    return { id: "stopwatch", kind: "stopwatch", source: "Rice Shell", generation, revision: 0,
        status: "running", createdAt: now, updatedAt: now, elapsed: 0, monitor };
}

function stopwatchElapsed(row, now) {
    return row.elapsed + (row.status === "running" ? Math.max(0, now - row.updatedAt) : 0);
}

function stopwatchCommand(row, action, now) {
    if (!row || !live.includes(row.status)) return row;
    if (action === "end") return null;
    if (!Number.isSafeInteger(now) || now < row.updatedAt) return row;
    const running = row.status === "running";
    if (action !== (running ? "pause" : "resume")) return row;
    return Object.assign({}, row, { status: running ? "paused" : "running",
        elapsed: stopwatchElapsed(row, now), updatedAt: now, revision: row.revision + 1 });
}

function markSplit(row, now, label) {
    const splits = row?.splits ?? [];
    if (!row || row.status !== "running" || !Number.isSafeInteger(now) || now < row.updatedAt
            || !validString(label, 48, true) || splits.length >= 32) return row;
    const total = stopwatchElapsed(row, now);
    const interval = total - (splits[splits.length - 1]?.total ?? 0);
    if (interval <= 0) return row;
    return Object.assign({}, row, { splits: splits.concat({ label, interval, total }) });
}

function restoreStopwatch(json, now) {
    if (typeof json !== "string" || json.length > 8192 || !Number.isSafeInteger(now) || now < 0) return null;
    let row;
    try { row = JSON.parse(json); } catch (_) { return null; }
    if (!row || row.kind !== "stopwatch" || row.id !== "stopwatch" || row.source !== "Rice Shell"
        || Object.keys(row).length !== ("splits" in row ? 11 : 10) || !validString(row.monitor, 64)
        || ![row.createdAt, row.updatedAt, row.elapsed, row.generation, row.revision].every(
            value => Number.isSafeInteger(value) && value >= 0 && value < Number.MAX_SAFE_INTEGER)
        || row.generation <= row.createdAt || row.createdAt > row.updatedAt || row.updatedAt > now
        || row.elapsed > row.updatedAt - row.createdAt
        || (row.revision === 0 && row.updatedAt !== row.createdAt)
        || row.status !== (row.revision % 2 ? "paused" : "running")) return null;
    if ("splits" in row) {
        if (!Array.isArray(row.splits) || row.splits.length > 32) return null;
        let total = 0;
        for (const split of row.splits) {
            if (!validString(split?.label, 48, true) || !Number.isSafeInteger(split.interval)
                    || split.interval <= 0 || split.total !== total + split.interval
                    || split.total > stopwatchElapsed(row, now)) return null;
            total = split.total;
        }
    }
    return row;
}

function formatDuration(ms, hours) {
    const seconds = Math.max(0, Math.ceil(ms / 1000));
    const pad = number => String(number).padStart(2, "0");
    return (hours ? pad(Math.floor(seconds / 3600)) + ":" : "")
        + pad(Math.floor(seconds / 60) % (hours ? 60 : 1000)) + ":" + pad(seconds % 60);
}

function recorderStatus(text) {
    const values = Object.create(null);
    for (const line of text.split("\n")) {
        const separator = line.indexOf("=");
        if (separator > 0) values[line.slice(0, separator)] = line.slice(separator + 1).trim();
    }
    const known = ["active", "activating", "deactivating", "failed", "inactive"].includes(values.ActiveState);
    const started = /^@(\d{1,12})(?:\.(\d{1,6}))?$/.exec(values.ExecMainStartTimestamp || "");
    return {
        state: known ? values.ActiveState : "",
        pid: /^\d{1,10}$/.test(values.MainPID || "") ? Number(values.MainPID) : 0,
        invocation: /^[a-f0-9]{32}$/.test(values.InvocationID || "") ? values.InvocationID : "",
        startedAt: started ? Math.floor(Number(started[0].slice(1)) * 1000) : 0,
        result: values.Result || ""
    };
}

function recorderArguments(text) {
    if (text.length > 8192) return null;
    const args = text.split("\0");
    if (args[0].split("/").pop() !== "wf-recorder") return null;
    const outputIndex = args.indexOf("-o");
    const fileIndex = args.indexOf("-f");
    const output = args[outputIndex + 1];
    const file = args[fileIndex + 1];
    return outputIndex > 0 && fileIndex > 0 && validString(output, 64, true)
        && validString(file, 4096, true) && file.startsWith("/")
        ? { output, file } : null;
}

function processStartedBoot(text, ticksPerSecond, pid) {
    if (!(ticksPerSecond > 0) || !text.startsWith(String(pid) + " (")) return -1;
    // Field 22 follows the parenthesized comm field, which can contain spaces or ')'.
    const closing = text.lastIndexOf(")");
    if (closing < 0) return -1;
    const ticks = Number(text.slice(closing + 1).trim().split(/\s+/)[19]);
    return Number.isSafeInteger(ticks) && ticks > 0 ? Math.floor(ticks * 1000 / ticksPerSecond) : -1;
}
