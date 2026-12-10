#!/usr/bin/env python3
"""Read upcoming events from a local iCalendar file."""
import json
import os
import stat
from datetime import datetime, timedelta, timezone
from pathlib import Path


MAX_CALENDAR_BYTES = 16 * 1024 * 1024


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
    start_bound = ical.Time.new_from_timet_with_zone(
        int((now - timedelta(days=1)).timestamp()), False, utc
    )
    end_bound = ical.Time.new_from_timet_with_zone(int(end.timestamp()), False, utc)

    masters = []
    overrides = {}
    event = calendar.get_first_component(ical.ComponentKind.VEVENT_COMPONENT)
    while event:
        recurrence_id = event.get_recurrenceid()
        if recurrence_id.is_null_time():
            masters.append(event)
        else:
            # shortcut: apply overrides to one occurrence. Expand RANGE=THISANDFUTURE when a source needs it.
            original_start = recurrence_id.as_timet_with_zone(recurrence_id.get_timezone() or utc)
            key = (event.get_uid(), original_start)
            previous = overrides.get(key)
            if previous is None or event.get_sequence() >= previous.get_sequence():
                overrides[key] = event
        event = calendar.get_next_component(ical.ComponentKind.VEVENT_COMPONENT)

    def collect(event, span, *_):
        if (event.get_uid(), span.get_start()) in overrides and event.get_recurrenceid().is_null_time():
            return
        start = datetime.fromtimestamp(span.get_start(), timezone.utc)
        event_start = event.get_dtstart()
        all_day = event_start.is_date()
        if all_day:
            if start.date() < local_today:
                return
            date = start.date().isoformat()
            sort_time = datetime.combine(start.date(), datetime.min.time()).astimezone()
        else:
            if event_start.get_timezone() is None:
                start = start.replace(tzinfo=None).astimezone(timezone.utc)
            if not now <= start < end:
                return
            date = start.isoformat().replace("+00:00", "Z")
            sort_time = start
        events.append((sort_time, {
            "date": date, "allDay": all_day, "title": event.get_summary() or ""
        }))

    for event in [*masters, *overrides.values()]:
        if event.get_status() != ical.PropertyStatus.CANCELLED and not event.get_dtstart().is_null_time():
            event.foreach_recurrence(start_bound, end_bound, collect)
    events.sort(key=lambda item: item[0])
    return {"status": "ok", "events": [item[1] for item in events[:3]]}


if __name__ == "__main__":
    print(json.dumps(read_events(datetime.now(timezone.utc))))
