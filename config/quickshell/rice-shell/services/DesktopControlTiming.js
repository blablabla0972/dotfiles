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
    return Math.min(...[start, end].map(minutes => {
        const date = new Date(now.getTime());
        date.setHours(Math.floor(minutes / 60), minutes % 60, 0, 0);
        if (date <= now) date.setDate(date.getDate() + 1);
        return date.getTime();
    }));
}
