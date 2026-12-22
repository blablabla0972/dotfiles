"""Small MPRIS provider for the private D-Bus media queue tests."""

import sys

from gi.repository import Gio, GLib

ROOT = "org.mpris.MediaPlayer2"
PLAYER = ROOT + ".Player"
TRACK_LIST = ROOT + ".TrackList"
PROPERTIES = "org.freedesktop.DBus.Properties"
PATH = "/org/mpris/MediaPlayer2"
NO_TRACK = PATH + "/TrackList/NoTrack"
FIRST = "/fixture/one"
SECOND = "/fixture/two"

XML = f"""
<node>
  <interface name="{ROOT}">
    <property name="Identity" type="s" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
  </interface>
  <interface name="{PLAYER}">
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="Metadata" type="a{{sv}}" access="read"/>
    <property name="CanControl" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/>
    <property name="CanPause" type="b" access="read"/>
  </interface>
  <interface name="{TRACK_LIST}">
    <property name="Tracks" type="ao" access="read"/>
    <property name="CanEditTracks" type="b" access="read"/>
    <method name="GetTracksMetadata"><arg type="ao" direction="in"/><arg type="aa{{sv}}" direction="out"/></method>
    <method name="RemoveTrack"><arg type="o" direction="in"/></method>
    <method name="GoTo"><arg type="o" direction="in"/></method>
    <signal name="TrackListReplaced"><arg type="ao"/><arg type="o"/></signal>
  </interface>
  <interface name="org.rice.QueueFixture">
    <method name="Burst"/>
    <method name="Vanish"/>
    <method name="Stats"><arg type="u" direction="out"/><arg type="u" direction="out"/></method>
    <method name="HoldMetadata"><arg type="u" direction="in"/></method>
    <method name="ReleaseName"/>
  </interface>
</node>
"""


def metadata(track):
    title = {FIRST: "First song", SECOND: "Second song"}.get(track, track)
    return {"mpris:trackid": GLib.Variant("o", track),
            "xesam:title": GLib.Variant("s", title),
            "xesam:artist": GLib.Variant("as", ["Fixture artist"])}


class Provider:
    def __init__(self, bus, name, mode):
        self.bus = bus
        self.name = name
        self.mode = mode
        self.loop = GLib.MainLoop()
        self.tracks = [FIRST, SECOND]
        if mode == "large":
            self.tracks += [f"/fixture/extra{i}" for i in range(205)]
        self.current = FIRST
        self.reads = 0
        self.actions = 0
        self.hold_ms = 0
        self.released = False

    def property(self, _bus, _sender, _path, interface, name):
        values = {
            ROOT: {"Identity": ("s", self.name.rsplit(".", 1)[-1]),
                   "HasTrackList": ("b", self.mode not in ("unsupported", "unadvertised"))},
            PLAYER: {"PlaybackStatus": ("s", "Playing"),
                     "Metadata": ("a{sv}", metadata(self.current)),
                     "CanControl": ("b", True), "CanPlay": ("b", True), "CanPause": ("b", True)},
            TRACK_LIST: {"Tracks": ("ao", self.tracks), "CanEditTracks": ("b", self.mode != "read-only")},
        }
        return GLib.Variant(*values[interface][name])

    def replace_signal(self):
        self.bus.emit_signal(None, PATH, TRACK_LIST, "TrackListReplaced",
                             GLib.Variant("(aoo)", (self.tracks, self.current)))

    def method(self, _bus, _sender, _path, _interface, method, params, invocation):
        values = params.unpack()
        if method == "GetTracksMetadata":
            self.reads += 1
            result = GLib.Variant("(aa{sv})", ([metadata(track) for track in values[0]],))
            if self.hold_ms:
                GLib.timeout_add(self.hold_ms, lambda: invocation.return_value(result) or False)
                return
            invocation.return_value(result)
            return
        if method == "Stats":
            invocation.return_value(GLib.Variant("(uu)", (self.reads, self.actions)))
            return
        if method == "HoldMetadata":
            self.hold_ms = values[0]
        elif method == "ReleaseName":
            self.released = True
            self.bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus",
                               "org.freedesktop.DBus", "ReleaseName",
                               GLib.Variant("(s)", (self.name,)), None, Gio.DBusCallFlags.NONE, 1000, None)
        elif method == "Burst":
            for _ in range(20):
                self.replace_signal()
                self.bus.emit_signal(None, PATH, PROPERTIES, "PropertiesChanged",
                                     GLib.Variant("(sa{sv}as)", (TRACK_LIST, {}, ["Tracks"])))
        elif method == "Vanish":
            self.tracks.remove(SECOND)
        elif method in ("RemoveTrack", "GoTo"):
            self.actions += 1
            track = values[0]
            if method == "RemoveTrack":
                self.tracks.remove(track)
                self.replace_signal()
            else:
                self.current = track
                self.bus.emit_signal(None, PATH, PROPERTIES, "PropertiesChanged",
                                     GLib.Variant("(sa{sv}as)", (PLAYER, {"Metadata": GLib.Variant("a{sv}", metadata(track))}, [])))
        invocation.return_value(None)

    def run(self):
        node = Gio.DBusNodeInfo.new_for_xml(XML)
        for interface in node.interfaces:
            if interface.name == TRACK_LIST and self.mode == "unsupported":
                continue
            self.bus.register_object(PATH, interface, self.method, self.property)
        Gio.bus_own_name_on_connection(self.bus, self.name, Gio.BusNameOwnerFlags.DO_NOT_QUEUE,
                                       lambda *_: print(self.bus.get_unique_name(), flush=True),
                                       lambda *_: None if self.released else self.loop.quit())
        self.loop.run()


if __name__ == "__main__":
    Provider(Gio.bus_get_sync(Gio.BusType.SESSION, None), *sys.argv[1:]).run()
