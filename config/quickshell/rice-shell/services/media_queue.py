#!/usr/bin/env python3
"""Read and control the selected player's native MPRIS TrackList."""

import json
import os
import sys

try:
    import gi

    gi.require_version("Gio", "2.0")
    gi.require_version("GLib", "2.0")
    from gi.repository import Gio, GLib
except (ImportError, ValueError):
    Gio = GLib = None

ROOT = "org.mpris.MediaPlayer2"
TRACK_LIST = ROOT + ".TrackList"
PATH = "/org/mpris/MediaPlayer2"
NO_TRACK = PATH + "/TrackList/NoTrack"
DBUS = "org.freedesktop.DBus"
DBUS_PATH = "/org/freedesktop/DBus"
PROPERTIES = DBUS + ".Properties"
MAX_TRACKS = 200
TIMEOUT_MS = 1000
REFRESH_MS = 80


class QueueError(Exception):
    pass


def emit(bus_name, owner="", supported=False, editable=False, tracks=(), error="", request_id=None):
    response = {"busName": bus_name, "playerOwner": owner, "supported": supported,
                "editable": editable, "tracks": tracks, "error": error}
    if type(request_id) is int:
        response["requestId"] = request_id
    print(json.dumps(response), flush=True)


def track_rows(ids, metadata):
    visible = set(ids)
    rows = {}
    for item in metadata[:MAX_TRACKS]:
        track = item.get("mpris:trackid")
        if not isinstance(track, str) or track not in visible:
            continue
        title = item.get("xesam:title")
        artist = item.get("xesam:artist")
        rows[track] = {
            "trackId": track,
            "title": title[:320] if isinstance(title, str) else "",
            "artist": ", ".join(name[:160] for name in artist[:8] if isinstance(name, str))
            if isinstance(artist, list) else "",
        }
    return [rows.get(track, {"trackId": track, "title": "", "artist": ""}) for track in ids]


class MediaQueue:
    def __init__(self, bus, name):
        self.bus = bus
        self.name = name
        self.owner = self.resolve_owner()
        if not self.owner:
            raise QueueError("unavailable")
        self.loop = GLib.MainLoop()
        self.refresh_source = 0
        self.input_source = 0
        self.input_buffer = b""
        self.shown_ids = []

    def call(self, destination, path, interface, method, signature, args, response):
        return self.bus.call_sync(destination, path, interface, method, GLib.Variant(signature, args),
                                  GLib.VariantType.new(response), Gio.DBusCallFlags.NO_AUTO_START,
                                  TIMEOUT_MS, None).unpack()

    def resolve_owner(self):
        try:
            return self.call(DBUS, DBUS_PATH, DBUS, "GetNameOwner", "(s)", (self.name,), "(s)")[0]
        except GLib.Error:
            return ""

    def check_owner(self):
        if self.resolve_owner() != self.owner:
            raise QueueError("owner-changed")

    def properties(self, interface):
        return self.call(self.owner, PATH, PROPERTIES, "GetAll", "(s)", (interface,), "(a{sv})")[0]

    def metadata(self, ids):
        return self.call(self.owner, PATH, TRACK_LIST, "GetTracksMetadata",
                         "(ao)", (ids,), "(aa{sv})")[0]

    def track_list(self, probe=False):
        self.check_owner()
        advertised = self.properties(ROOT).get("HasTrackList") is True
        try:
            props = self.properties(TRACK_LIST)
        except GLib.Error:
            if advertised:
                raise
            raise QueueError("unsupported") from None
        tracks = props.get("Tracks")
        if not isinstance(tracks, list):
            raise QueueError("unsupported")
        ids = [track for track in tracks[:MAX_TRACKS] if isinstance(track, str)
               and track != NO_TRACK and GLib.Variant.is_object_path(track)]
        # VLC 3 exposes a working TrackList even when it reports HasTrackList=false.
        # Verify an actual row before offering that queue. Never mutate it.
        if not advertised and probe:
            if not ids or not any(row.get("mpris:trackid") == ids[0] for row in self.metadata(ids[:1])):
                raise QueueError("unsupported")
        return list(dict.fromkeys(ids)), advertised and props.get("CanEditTracks") is True

    def reply(self, probe=False, action_error="", request_id=None):
        try:
            ids, editable = self.track_list(probe)
            rows = track_rows(ids, self.metadata(ids)) if ids and not probe else []
            self.check_owner()
        except (GLib.Error, QueueError) as error:
            code = str(error) if isinstance(error, QueueError) else "request-failed"
            if code != "owner-changed" and self.resolve_owner() != self.owner:
                code = "owner-changed"
            emit(self.name, self.owner, error=code, request_id=request_id)
            self.shown_ids = []
            if code == "owner-changed":
                self.loop.quit()
            return False

        self.shown_ids = ids
        emit(self.name, self.owner, supported=True, editable=editable, tracks=rows,
             error=action_error, request_id=request_id)
        return True

    def action(self, request):
        if not isinstance(request, dict):
            raise QueueError("invalid-request")
        if request.get("busName") != self.name or request.get("playerOwner") != self.owner:
            raise QueueError("stale-selection")
        method = {"remove": "RemoveTrack", "goto": "GoTo"}.get(str(request.get("action")))
        track = request.get("trackId")
        if not method or not isinstance(track, str) or track not in self.shown_ids:
            raise QueueError("invalid-request")
        ids, editable = self.track_list()
        if not editable:
            raise QueueError("read-only")
        if track not in ids:
            raise QueueError("track-gone")
        self.check_owner()
        # Deliver to the unique connection even if the well-known name changes after the check.
        self.call(self.owner, PATH, TRACK_LIST, method, "(o)", (track,), "()")

    def read_commands(self, fd, condition):
        if condition & (GLib.IOCondition.HUP | GLib.IOCondition.ERR):
            self.input_source = 0
            self.loop.quit()
            return GLib.SOURCE_REMOVE
        data = os.read(fd, 4096)
        if not data:
            self.input_source = 0
            self.loop.quit()
            return GLib.SOURCE_REMOVE
        lines = (self.input_buffer + data).split(b"\n")
        self.input_buffer = lines.pop()
        if len(self.input_buffer) > 4096:
            self.input_source = 0
            self.loop.quit()
            return GLib.SOURCE_REMOVE
        for line in lines:
            request = None
            try:
                request = json.loads(line)
                self.action(request)
                error = ""
            except (UnicodeError, ValueError):
                error = "invalid-request"
            except QueueError as failure:
                error = str(failure)
            except GLib.Error:
                error = "request-failed"
            request_id = request.get("requestId") if isinstance(request, dict) else None
            self.reply(action_error=error, request_id=request_id)
        return GLib.SOURCE_CONTINUE

    def refresh(self):
        self.refresh_source = 0
        self.reply()
        return GLib.SOURCE_REMOVE

    def track_changed(self, *_args):
        if not self.refresh_source:
            self.refresh_source = GLib.timeout_add(REFRESH_MS, self.refresh)

    def owner_changed(self, _bus, _sender, _path, _interface, _signal, params):
        _, old, new = params.unpack()
        if old == self.owner and new != self.owner:
            emit(self.name, self.owner, error="owner-changed")
            self.loop.quit()

    def watch(self):
        subscriptions = [
            self.bus.signal_subscribe(DBUS, DBUS, "NameOwnerChanged", DBUS_PATH, self.name,
                                      Gio.DBusSignalFlags.NONE, self.owner_changed),
            self.bus.signal_subscribe(self.owner, TRACK_LIST, None, PATH, None,
                                      Gio.DBusSignalFlags.NONE, self.track_changed),
        ]
        for interface in (ROOT, TRACK_LIST):
            subscriptions.append(self.bus.signal_subscribe(
                self.owner, PROPERTIES, "PropertiesChanged", PATH, interface,
                Gio.DBusSignalFlags.NONE, self.track_changed))
        try:
            if self.reply():
                self.input_source = GLib.unix_fd_add_full(
                    GLib.PRIORITY_DEFAULT, sys.stdin.fileno(),
                    GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR, self.read_commands)
                self.loop.run()
        finally:
            for source in (self.refresh_source, self.input_source):
                if source:
                    GLib.source_remove(source)
            for subscription in subscriptions:
                self.bus.signal_unsubscribe(subscription)


def main():
    args = sys.argv[1:]
    if not args or len(args) != {"probe": 2, "watch": 3}.get(args[0]):
        return 2
    operation, name = args[:2]
    if Gio is None:
        emit(name, error="unavailable")
        return 0
    if not name.startswith(ROOT + ".") or not Gio.dbus_is_name(name):
        emit(name, error="invalid-request")
        return 0
    try:
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        service = MediaQueue(bus, name)
    except (GLib.Error, QueueError):
        emit(name, error="unavailable")
        return 0
    if operation == "watch":
        if service.owner != args[2]:
            emit(name, args[2], error="owner-changed")
            return 0
        service.watch()
    else:
        service.reply(probe=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
