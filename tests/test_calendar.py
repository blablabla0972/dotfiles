"""Calendar recurrence and failure regression tests."""
import os
from datetime import datetime, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
import sys
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dashboard"))
from calendar_events import read_events

fixture = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:timed
DTSTART;TZID=America/New_York:20261206T090000
RRULE:FREQ=DAILY;COUNT=4
SUMMARY:Timed
END:VEVENT
BEGIN:VEVENT
UID:timed
RECURRENCE-ID;TZID=America/New_York:20261207T090000
DTSTART;TZID=America/New_York:20261207T150000
SUMMARY:Moved
END:VEVENT
BEGIN:VEVENT
UID:timed
RECURRENCE-ID:20261208T140000Z
STATUS:CANCELLED
END:VEVENT
BEGIN:VEVENT
UID:day
DTSTART;VALUE=DATE:20261207
SUMMARY:All day
END:VEVENT
BEGIN:VEVENT
UID:cancelled
DTSTART:20261206T110000Z
STATUS:CANCELLED
SUMMARY:Cancelled
END:VEVENT
END:VCALENDAR
"""
class CalendarTest(unittest.TestCase):
    def test_calendar_regression(self):
        try:
            import gi
            gi.require_version("ICalGLib", "4.0")
            from gi.repository import ICalGLib
        except (ImportError, ValueError) as error:
            self.skipTest(f"ICalGLib unavailable: {error}")
        try:
            with patch.dict(os.environ, {"TZ": "UTC"}):
                time.tzset()
                now = datetime(2026, 12, 6, 10, tzinfo=timezone.utc)
                with TemporaryDirectory() as directory:
                    calendar = Path(directory) / "calendar.ics"
                    os.environ["RICE_CALENDAR_ICS"] = str(calendar)
                    assert read_events(now)["status"] == "missing"
                    calendar.write_text("invalid", encoding="utf-8")
                    assert read_events(now)["status"] == "error"
                    calendar.write_text(fixture, encoding="utf-8")
                    assert read_events(now) == {
                        "status": "ok",
                        "events": [
                            {"date": "2026-12-06T14:00:00Z", "allDay": False, "title": "Timed"},
                            {"date": "2026-12-07", "allDay": True, "title": "All day"},
                            {"date": "2026-12-07T20:00:00Z", "allDay": False, "title": "Moved"},
                        ],
                    }
                    later = datetime(2026, 12, 8, 10, tzinfo=timezone.utc)
                    assert read_events(later)["events"] == [
                        {"date": "2026-12-09T14:00:00Z", "allDay": False, "title": "Timed"},
                    ]
                    with calendar.open("r+b") as oversized:
                        oversized.truncate(16 * 1024 * 1024 + 1)
                    assert read_events(now)["status"] == "error"
        finally:
            time.tzset()


if __name__ == "__main__":
    unittest.main()
