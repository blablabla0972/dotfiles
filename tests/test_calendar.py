"""Calendar recurrence and failure regression tests."""
import os
import shutil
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
    def test_orphan_range_overrides_are_reported_as_unsupported(self):
        now = datetime(2026, 12, 6, tzinfo=timezone.utc)
        with TemporaryDirectory() as directory:
            calendar = Path(directory) / "calendar.ics"
            with patch.dict(os.environ, {"RICE_CALENDAR_ICS": str(calendar)}):
                for line in ("RECURRENCE-ID;RANGE=THISANDFUTURE:20261207T090000Z",
                             "recurrence-id;tzid=UTC;range=thisandfuture:20261207T090000Z",
                             "RECURRENCE-ID;RANGE=THISAND\r\n FUTURE:20261207T090000Z"):
                    calendar.write_text("BEGIN:VCALENDAR\nBEGIN:VEVENT\n" + line + "\nEND:VEVENT\nEND:VCALENDAR\n")
                    actual = read_events(now)
                    if actual["status"] == "unavailable":
                        self.skipTest("ICalGLib unavailable")
                    self.assertEqual(actual, {"status": "unsupported"})

    def test_timezone_recurrence_crosses_daylight_saving_and_range(self):
        self.addCleanup(time.tzset)
        series = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:dst-series
DTSTART;TZID=America/New_York:20260307T090000
RRULE:FREQ=DAILY;COUNT=3
SUMMARY:Recurring
END:VEVENT
{override}END:VCALENDAR
"""
        override = """BEGIN:VEVENT
UID:dst-series
RECURRENCE-ID;TZID=America/New_York;RANGE=THISANDFUTURE:20260308T090000
{change}
END:VEVENT
"""
        with TemporaryDirectory() as directory:
            calendar = Path(directory) / "synthetic.ics"
            with patch.dict(os.environ, {"RICE_CALENDAR_ICS": str(calendar), "TZ": "UTC"}):
                time.tzset()
                now = datetime(2026, 3, 7, 0, tzinfo=timezone.utc)
                calendar.write_text(series.format(override=""))
                actual = read_events(now)
                if actual["status"] == "unavailable":
                    self.skipTest("ICalGLib unavailable")
                self.assertEqual(actual["status"], "ok")
                self.assertEqual([event["date"] for event in actual["events"]],
                                 ["2026-03-07T14:00:00Z", "2026-03-08T13:00:00Z", "2026-03-09T13:00:00Z"])
                for change, expected in (
                    ("DTSTART;TZID=America/New_York:20260308T110000",
                     ["2026-03-07T14:00:00Z", "2026-03-08T15:00:00Z", "2026-03-09T15:00:00Z"]),
                    ("STATUS:CANCELLED", ["2026-03-07T14:00:00Z"]),
                ):
                    calendar.write_text(series.format(override=override.format(change=change)))
                    self.assertEqual([e["date"] for e in read_events(now)["events"]], expected)

    def test_range_edits_use_original_dates_and_respect_detached_instances(self):
        master = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:example
DTSTART;VALUE=DATE:20261201
RRULE:FREQ=DAILY;COUNT=8
SUMMARY:Original
END:VEVENT
"""
        def edit(day, change, params=";RANGE=THISAND\r\n FUTURE"):
            return (f"BEGIN:VEVENT\nUID:example\nRECURRENCE-ID;VALUE=DATE{params}:2026120{day}\n"
                    f"{change}\nEND:VEVENT\n")

        with TemporaryDirectory() as directory:
            calendar = Path(directory) / "synthetic.ics"
            with patch.dict(os.environ, {"RICE_CALENDAR_ICS": str(calendar), "TZ": "UTC"}):
                self.addCleanup(time.tzset)
                time.tzset()
                now = datetime(2026, 12, 5, tzinfo=timezone.utc)
                def read(changes):
                    calendar.write_text(master + changes + "END:VCALENDAR\n")
                    result = read_events(now)
                    if result["status"] == "unavailable":
                        self.skipTest("ICalGLib unavailable")
                    return result

                moved = edit(2, "DTSTART;VALUE=DATE:20261205\nSUMMARY:Moved\nSEQUENCE:2")
                changes = (edit(5, "STATUS:CANCELLED") + moved + edit(2, "STATUS:CANCELLED\nSEQUENCE:1")
                           + edit(3, "STATUS:CANCELLED", "")
                           + edit(6, "DTSTART;VALUE=DATE:20261206\nSUMMARY:Once", ""))
                self.assertEqual(read(changes), {"status": "ok", "events": [
                    {"date": "2026-12-05", "title": "Moved", "allDay": True},
                    {"date": "2026-12-06", "title": "Once", "allDay": True},
                    {"date": "2026-12-07", "title": "Moved", "allDay": True},
                ]})
                resumed = edit(6, "DTSTART;VALUE=DATE:20261207") + edit(2, "STATUS:CANCELLED")
                self.assertEqual([e["date"] for e in read(resumed)["events"]],
                                 ["2026-12-07", "2026-12-08", "2026-12-09"])
                self.assertEqual(read(edit(2, "DTSTART;VALUE=DATE:20261205\nRRULE:FREQ=WEEKLY")),
                                 {"status": "unsupported"})
                self.assertEqual(read(edit(2, "DTSTART;VALUE=DATE:20270205")), {"status": "unsupported"})
                self.assertEqual(read(edit(9, "STATUS:CANCELLED")), {"status": "unsupported"})
                now = datetime(2026, 11, 3, tzinfo=timezone.utc)
                self.assertEqual(read(edit(5, "DTSTART;VALUE=DATE:20261129")), {"status": "ok", "events": [
                    {"date": "2026-11-29", "title": "Original", "allDay": True},
                    {"date": "2026-11-30", "title": "Original", "allDay": True},
                    {"date": "2026-12-01", "title": "Original", "allDay": True},
                ]})
                now = datetime(2026, 12, 5, tzinfo=timezone.utc)
                with patch("calendar_events.MAX_OCCURRENCES", 2):
                    self.assertEqual(read(""), {"status": "error"})

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_reader_timeout_marks_stale_and_next_refresh_recovers(self):
        import subprocess
        from qml_fixture import copy_component, isolated_qs_env, offline_material
        with TemporaryDirectory(prefix="rice-calendar-timeout-") as directory:
            base = Path(directory)
            offline_material(base)
            copy_component(base, "dashboard/CalendarCard.qml")
            card = base / "dashboard/CalendarCard.qml"
            content = card.read_text().replace('"5s", "python3"', '"0.15s", "python3"')
            content = content.replace('interval: 60000', 'interval: 250')
            card.write_text(content)
            (base / "dashboard/calendar_events.py").write_text("""import json, pathlib, time
path = pathlib.Path(__file__).parent / 'attempts'
n = int(path.read_text()) if path.exists() else 0
path.write_text(str(n + 1))
if n == 1: time.sleep(2)
print(json.dumps({'status': 'ok', 'events': [{'date': '2026-12-15', 'allDay': True, 'title': 'Fixture'}]}))
""")
            (base / "shell.qml").write_text("""import QtQuick
import Quickshell
import "dashboard"
ShellRoot {
 FloatingWindow { visible: true; width: 400; height: 500; CalendarCard { id: card } }
 property bool staleSeen: false
 Timer { interval: 30; repeat: true; running: true; onTriggered: {
   if (card.agendaStale && card.agendaStatus === 'timeout' && card.agendaEvents.length === 1) staleSeen = true;
   if (staleSeen && !card.agendaStale && card.agendaStatus === 'ok') Qt.quit();
 } }
 Timer { interval: 1800; running: true; onTriggered: Qt.exit(31) }
}
""")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=4)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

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
