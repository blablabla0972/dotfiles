function parseTime(text) {
    const match = /^([01]\d|2[0-3]):([0-5]\d)$/.exec(text);
    return match ? Number(match[1]) * 60 + Number(match[2]) : -1;
}

function formatTime(minutes) {
    return String(Math.floor(minutes / 60)).padStart(2, "0") + ":" + String(minutes % 60).padStart(2, "0");
}

function scheduled(now, start, end) {
    const minute = now.getHours() * 60 + now.getMinutes();
    return start < end ? minute >= start && minute < end
        : start > end && (minute >= start || minute < end);
}

function nextBoundary(now, start, end) {
    // Walk elapsed minutes so a skipped or repeated civil hour agrees with scheduled().
    const state = scheduled(now, start, end);
    const minuteMs = 60000;
    const first = Math.floor(now.getTime() / minuteMs) * minuteMs + minuteMs;
    for (let candidate = first; candidate < first + 2880 * minuteMs; candidate += minuteMs) {
        if (scheduled(new Date(candidate), start, end) !== state) return candidate;
    }
    return 0;
}

function awakeDeadline(now, minutes) {
    if (!Number.isFinite(now) || now < 0 || ![0, 15, 30, 60].includes(minutes)) return -1;
    return minutes === 0 ? 0 : now + minutes * 60000;
}

function restoreAwakeDeadline(boot, savedBoot, deadline, now) {
    if (!boot || boot !== savedBoot || !Number.isFinite(now) || now < 0) return -1;
    return deadline === 0 || (Number.isFinite(deadline) && deadline > now) ? deadline : -1;
}

function awakeRemaining(deadline, now) {
    return deadline === 0 ? -1 : Math.max(0, Math.ceil((deadline - now) / 1000));
}
