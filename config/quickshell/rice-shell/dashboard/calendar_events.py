#!/usr/bin/env python3
"""Read upcoming events from a local iCalendar file."""
import json
import os
import stat
from bisect import bisect_right
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path


MAX_CALENDAR_BYTES = 16 * 1024 * 1024
MAX_OCCURRENCES = 10000
MAX_SHIFT_SECONDS = 30 * 86400


def read_events(now):
    path = Path(os.environ.get("RICE_CALENDAR_ICS") or (
        Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
        / "rice-shell" / "calendar.ics"
    )).expanduser()
    try:
        if not stat.S_ISREG(path.stat().st_mode):
            return {"status": "error"}
        with path.open("rb") as stream:
            data = stream.read(MAX_CALENDAR_BYTES + 1)
        if len(data) > MAX_CALENDAR_BYTES:
            return {"status": "error"}
        source = data.decode("utf-8-sig")
    except FileNotFoundError:
        return {"status": "missing"}
    except (OSError, UnicodeError):
        return {"status": "error"}

    try:
        import gi
        gi.require_version("ICalGLib", "4.0")
        from gi.repository import ICalGLib as ical
    except (ImportError, ValueError):
        return {"status": "unavailable"}

    try:
        calendar = ical.Component.new_from_string(source)
    except TypeError:
        return {"status": "error"}
    if not calendar or calendar.isa() != ical.ComponentKind.VCALENDAR_COMPONENT:
        return {"status": "error"}

    events = []
    local_today = now.astimezone().date()
    end = now + timedelta(days=30)
    utc = ical.Timezone.get_utc_timezone()
    masters = []
    overrides = {}
    event = calendar.get_first_component(ical.ComponentKind.VEVENT_COMPONENT)
    while event:
        recurrence_id = event.get_recurrenceid()
        if recurrence_id.is_null_time():
            masters.append(event)
        else:
            original_start = recurrence_id.as_timet_with_zone(recurrence_id.get_timezone() or utc)
            key = (event.get_uid(), original_start)
            previous = overrides.get(key)
            if previous is None or event.get_sequence() >= previous.get_sequence():
                overrides[key] = event
        event = calendar.get_next_component(ical.ComponentKind.VEVENT_COMPONENT)

    # Resolve sequence conflicts before distinguishing range and single edits.
    kinds = ical.PropertyKind
    cancelled = ical.PropertyStatus.CANCELLED
    singles = {}
    ranges = {}
    for key, event in overrides.items():
        prop = event.get_first_property(kinds.RECURRENCEID_PROPERTY)
        param = prop.get_first_parameter(ical.ParameterKind.RANGE_PARAMETER)
        if param is None:
            singles[key] = event
            continue
        uid, original = key
        if (not uid or param.get_range() != ical.ParameterRange.THISANDFUTURE
                or any(event.get_first_property(kind) for kind in (
                    kinds.RRULE_PROPERTY, kinds.RDATE_PROPERTY, kinds.EXRULE_PROPERTY, kinds.EXDATE_PROPERTY))):
            return {"status": "unsupported"}
        ranges.setdefault(uid, []).append((original, event))

    if ranges:
        counts = Counter(event.get_uid() for event in masters)
        if any(counts[uid] != 1 for uid in ranges):
            return {"status": "unsupported"}

    def bound(timestamp):
        return ical.Time.new_from_timet_with_zone(int(timestamp), False, utc)

    def collect(event, timestamp, title):
        start = datetime.fromtimestamp(timestamp, timezone.utc)
        event_start = event.get_dtstart()
        all_day = event_start.is_date()
        if all_day:
            if start.date() < local_today:
                return
            date = start.date().isoformat()
            sort_time = datetime.combine(start.date(), datetime.min.time()).astimezone()
            if sort_time >= end:
                return
        else:
            if event_start.get_timezone() is None:
                start = start.replace(tzinfo=None).astimezone(timezone.utc)
            if not now <= start < end:
                return
            date = start.isoformat().replace("+00:00", "Z")
            sort_time = start
        events.append((sort_time, {
            "date": date, "allDay": all_day, "title": title or ""
        }))
        # Only the first three are displayed; keep memory bounded regardless of recurrence count.
        events.sort(key=lambda item: item[0])
        del events[3:]

    remaining = MAX_OCCURRENCES
    for event in [*masters, *singles.values()]:
        if event.get_status() == cancelled or event.get_dtstart().is_null_time():
            continue
        uid = event.get_uid()
        master = event.get_recurrenceid().is_null_time()
        base = event.get_dtstart()
        zone = base.get_timezone() or utc
        anchors = []
        changes = []
        padding = 0
        for original, edit in sorted(ranges.pop(uid, []) if master else []):
            # A non-occurring RECURRENCE-ID must not retime unrelated instances.
            remaining -= 1
            if remaining < 0:
                return {"status": "error"}
            unmatched = {original}
            event.foreach_recurrence(bound(original - 1), bound(original + 1),
                                     lambda _, span, *_args: unmatched.discard(span.get_start()))
            if unmatched:
                return {"status": "unsupported"}
            rid = edit.get_recurrenceid()
            moved = edit.get_dtstart()
            deleted = edit.get_status() == cancelled
            if rid.is_date() != base.is_date() or bool(rid.get_timezone()) != bool(base.get_timezone()):
                return {"status": "unsupported"}
            shift = 0
            if not deleted:
                if (moved.is_null_time() or moved.is_date() != base.is_date()
                        or bool(moved.get_timezone()) != bool(base.get_timezone())):
                    return {"status": "unsupported"}
                # Compute the change in the series' wall clock, including across DST.
                shift = moved.convert_to_zone(zone).as_timet() - rid.convert_to_zone(zone).as_timet()
                if abs(shift) > MAX_SHIFT_SECONDS:
                    return {"status": "unsupported"}
                padding = max(padding, abs(shift))
            anchors.append(original)
            changes.append((deleted, shift, edit.get_summary()))

        def occurrence(_, span, *_args):
            nonlocal remaining
            remaining -= 1
            if remaining < 0:
                return
            timestamp = span.get_start()
            if master and (uid, timestamp) in singles:
                return
            title = event.get_summary()
            index = bisect_right(anchors, timestamp) - 1
            if index >= 0:
                deleted, shift, summary = changes[index]
                if deleted:
                    return
                if shift:
                    local = ical.Time.new_from_timet_with_zone(timestamp, False, zone)
                    local.adjust(0, 0, 0, shift)
                    timestamp = local.as_timet_with_zone(zone)
                if summary is not None:
                    title = summary
            collect(event, timestamp, title)

        # Include originals moved across either edge and allow for local offsets.
        margin = timedelta(days=1, seconds=padding)
        event.foreach_recurrence(bound((now - margin).timestamp()), bound((end + margin).timestamp()), occurrence)
        if remaining < 0:
            return {"status": "error"}
    if ranges:  # A detached range cannot be expanded without its series.
        return {"status": "unsupported"}
    return {"status": "ok", "events": [item[1] for item in events]}


if __name__ == "__main__":
    print(json.dumps(read_events(datetime.now(timezone.utc))))
