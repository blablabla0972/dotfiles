import itertools
import json
import os
from pathlib import Path
import queue
import runpy
import subprocess
import sys
import threading
import time
import unittest

try:
    import gi

    gi.require_version("Gio", "2.0")
    gi.require_version("GLib", "2.0")
    from gi.repository import Gio, GLib
except (ImportError, ValueError):
    Gio = GLib = None

if Gio is not None:
    from media_queue_provider import FIRST, PATH, SECOND

TESTS = Path(__file__).resolve().parent
HELPER = TESTS.parent / "config/quickshell/rice-shell/services/media_queue.py"
NATIVE = os.environ.get("RICE_TEST_DESKTOP_BINARY")
QUEUE = [NATIVE, "media-queue"] if NATIVE else [sys.executable, str(HELPER)]
LAB_READY = (Gio is not None and os.environ.get("RICE_PRIVATE_OUTPUT_TEST") == "1"
             and os.environ.get("RICE_TEST_QUICKSHELL"))


class Lines:
    def __init__(self, process):
        self.process = process
        self.lines = queue.Queue()

        def read():
            for line in process.stdout:
                self.lines.put(line)
            self.lines.put(None)

        threading.Thread(target=read, daemon=True).start()

    def line(self, timeout=4):
        line = self.lines.get(timeout=timeout)
        if line is None:
            raise AssertionError(f"Process exited ({self.process.wait()}): {self.process.args}")
        return line

    def reply(self, timeout=4):
        return json.loads(self.line(timeout))


class MediaQueueMetadataTest(unittest.TestCase):
    def test_metadata_is_matched_by_track_id_and_keeps_player_order(self):
        rows = runpy.run_path(str(HELPER))["track_rows"]
        self.assertEqual(rows(["/one", "/two", "/three"], [
            {"mpris:trackid": "/wrong", "xesam:title": "Unrelated"},
            {"mpris:trackid": "/three", "xesam:title": "Third", "xesam:artist": ["A", "B"]},
            {"mpris:trackid": "/one", "xesam:title": "First", "xesam:artist": 7},
        ]), [
            {"trackId": "/one", "title": "First", "artist": ""},
            {"trackId": "/two", "title": "", "artist": ""},
            {"trackId": "/three", "title": "Third", "artist": "A, B"},
        ])


@unittest.skipUnless(LAB_READY, "requires Gio and the isolated Rice lab")
class MediaQueueTest(unittest.TestCase):
    names = itertools.count()

    def setUp(self):
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

    def launch(self, args):
        process = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(self.stop, process)
        return Lines(process)

    def stop(self, process):
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=2)
        process.stdin.close()
        process.stdout.close()

    def provider(self, mode="editable", name=None):
        name = name or f"org.mpris.MediaPlayer2.RiceFixture{next(self.names)}"
        lines = self.launch([sys.executable, str(TESTS / "media_queue_provider.py"), name, mode])
        return name, lines.line().strip(), lines.process

    def fixture(self, name, method, params=None):
        return self.bus.call_sync(name, PATH, "org.rice.QueueFixture", method,
                                  params, None, Gio.DBusCallFlags.NO_AUTO_START, 1000, None).unpack()

    def run_helper(self, operation, name):
        result = subprocess.run([*QUEUE, operation, name],
                                text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def watch(self, name, owner=None):
        owner = owner or self.run_helper("probe", name)["playerOwner"]
        return self.launch([*QUEUE, "watch", name, owner])

    def action(self, watch, name, owner, track, action="remove"):
        watch.process.stdin.write(json.dumps({"action": action, "busName": name, "requestId": 41,
                                              "playerOwner": owner, "trackId": track}) + "\n")
        watch.process.stdin.flush()
        reply = watch.reply()
        self.assertEqual(reply["requestId"], 41)
        return reply

    def test_absent_and_unsupported_are_distinct_from_empty(self):
        response = self.run_helper("probe", "org.mpris.MediaPlayer2.MissingRiceFixture")
        self.assertEqual(response["error"], "unavailable")
        name, owner, _ = self.provider("unsupported")
        response = self.run_helper("probe", name)
        self.assertEqual(response, {"busName": name, "playerOwner": owner, "supported": False,
                                    "editable": False, "tracks": [], "error": "unsupported"})

    def test_verified_but_unadvertised_tracklist_is_read_only(self):
        name, owner, _ = self.provider("unadvertised")
        probe = self.run_helper("probe", name)
        self.assertTrue(probe["supported"])
        self.assertFalse(probe["editable"])
        watch = self.watch(name)
        reply = watch.reply()
        self.assertEqual([row["trackId"] for row in reply["tracks"]], [FIRST, SECOND])
        self.assertFalse(reply["editable"])
        self.assertEqual(self.action(watch, name, owner, SECOND)["error"], "read-only")
        self.assertEqual(self.fixture(name, "Stats")[1], 0)

    def test_read_only_queue_and_cap(self):
        name, owner, _ = self.provider("read-only")
        watch = self.watch(name)
        initial = watch.reply()
        self.assertTrue(initial["supported"])
        self.assertFalse(initial["editable"])
        self.assertEqual([row["trackId"] for row in initial["tracks"]], [FIRST, SECOND])
        self.assertEqual(initial["tracks"][0]["title"], "First song")
        self.assertEqual(self.action(watch, name, owner, SECOND)["error"], "read-only")
        self.assertEqual(self.fixture(name, "Stats")[1], 0)

        name, owner, _ = self.provider("large")
        watch = self.watch(name)
        response = watch.reply()
        self.assertEqual(response["playerOwner"], owner)
        self.assertEqual(len(response["tracks"]), 200)

    def test_rechecks_selection_owner_and_track_before_mutation(self):
        name, owner, _ = self.provider()
        other, other_owner, _ = self.provider()
        watch = self.watch(name)
        self.assertTrue(watch.reply()["editable"])
        self.assertEqual(self.action(watch, other, other_owner, SECOND)["error"], "stale-selection")
        self.assertEqual(self.action(watch, name, other_owner, SECOND)["error"], "stale-selection")
        self.fixture(name, "Vanish")
        self.assertEqual(self.action(watch, name, owner, SECOND)["error"], "track-gone")
        self.assertEqual(self.fixture(name, "Stats")[1], 0)
        self.assertEqual(self.fixture(other, "Stats")[1], 0)
        result = self.action(watch, name, owner, FIRST, "goto")
        self.assertEqual(result["error"], "")
        self.assertEqual(self.fixture(name, "Stats")[1], 1)
        empty = self.action(watch, name, owner, FIRST)
        self.assertTrue(empty["supported"])
        self.assertEqual(empty["tracks"], [])

    def test_owner_replacement_during_metadata_reply_invalidates_old_watch(self):
        name, owner, _ = self.provider()
        watch = self.watch(name)
        self.assertEqual(watch.reply()["playerOwner"], owner)
        self.fixture(name, "HoldMetadata", GLib.Variant("(u)", (450,)))
        self.fixture(name, "Burst")
        deadline = time.monotonic() + 2
        while self.fixture(name, "Stats")[0] < 2 and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(self.fixture(name, "Stats")[0], 2)
        self.fixture(name, "ReleaseName")
        _, new_owner, _ = self.provider(name=name)
        self.assertNotEqual(new_owner, owner)
        result = watch.reply()
        self.assertEqual(result["error"], "owner-changed")
        self.assertFalse(result["supported"])
        self.assertEqual(result["tracks"], [])
        self.assertEqual(watch.process.wait(timeout=2), 0)
        self.assertEqual(self.fixture(owner, "Stats"), (2, 0))
        self.assertEqual(self.fixture(name, "Stats")[1], 0)
        self.assertEqual(self.run_helper("probe", name)["playerOwner"], new_owner)
        restarted = self.watch(name, owner)
        self.assertEqual(restarted.reply()["error"], "owner-changed")
        self.assertEqual(restarted.process.wait(timeout=2), 0)
        self.assertEqual(self.fixture(name, "Stats"), (0, 0))

    def test_burst_coalesces_and_close_stops_queue_reads(self):
        name, _, _ = self.provider()
        watch = self.watch(name)
        watch.reply()
        self.fixture(name, "Burst")
        watch.reply()
        with self.assertRaises(queue.Empty):
            watch.reply(timeout=0.25)
        self.assertEqual(self.fixture(name, "Stats")[0], 2)
        watch.process.stdin.close()
        self.assertEqual(watch.process.wait(timeout=2), 0)
        self.fixture(name, "Burst")
        self.assertEqual(self.fixture(name, "Stats")[0], 2)
