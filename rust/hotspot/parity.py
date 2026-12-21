"""Compare both processes on a private Unix D-Bus. Never contact the host NetworkManager."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import threading
import time

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "config/quickshell/rice-shell/services"))
import hotspot_backend as ref

NM = ref.NM_SERVICE
BASE = ref.NM_PATH
WIFI = "802-11-wireless"
SEC = WIFI + "-security"
PROFILE = BASE + "/Settings/42"
CLIENT = BASE + "/ActiveConnection/4"
UPLINK = BASE + "/ActiveConnection/5"
HOT = BASE + "/ActiveConnection/8"
DEV = BASE + "/Devices/7"
LOST = BASE + "/ActiveConnection/9"
OTHER = BASE + "/Devices/6"
DBP = ref.DBUS_PROPERTIES_IFACE
SSID = 'Mạng,;:"\\'
PASSWORD = "tést-pass;word\\"
CONFIG = dict(op="configure", ssid=SSID, password=PASSWORD)
U = dbus.UInt32
O = dbus.ObjectPath
B = dbus.Boolean
method = dbus.service.method


def paths(values):
    return dbus.Array([O(v) for v in values], signature="o")


def error(name):
    raise dbus.DBusException("untrusted payload containing a private secret", name=name)


def settings():
    data = ref.build_profile_settings(SSID, PASSWORD, "wlan0")
    for section in data.values():
        for k, v in section.items():
            if isinstance(v, bytes):
                section[k] = dbus.ByteArray(v)
            elif isinstance(v, list):
                section[k] = dbus.Array(v, signature="s")
            elif type(v) is int:
                section[k] = U(v)
    return data


class Network(dbus.service.FallbackObject):
    def reset(self, flags):
        self.flags = set(flags.split())
        self.calls = []
        self.radio = "off" not in self.flags
        self.profile = None if "new" in self.flags else settings()
        self.hot = "active" in self.flags
        self.client = "client" in self.flags
        self.generation = 0
        self.replaced = False
        if "invalid" in self.flags:
            self.profile[SEC]["proto"].append("wpa")
        if "normalized" in self.flags:
            del self.profile[WIFI]["security"], self.profile[SEC]["psk-flags"]
        if "hidden" in self.flags:
            self.profile[WIFI]["hidden"] = True
        if "missing" in self.flags:
            self.profile["connection"]["interface-name"] = "wlan8"

    @method(DBP, in_signature="s", out_signature="a{sv}", path_keyword="path")
    def GetAll(self, iface, path):
        f = self.flags
        if path == BASE:
            self.generation += 1
            active = []
            if "noroute" not in f:
                active.append(UPLINK)
            if self.client:
                active.append(CLIENT)
            if self.hot:
                active.append(HOT)
            if "gone" in f or "read-error" in f:
                active.append(LOST)
            data = {"NetworkingEnabled": B("disabled" not in f),
                    "WirelessHardwareEnabled": B("blocked" not in f),
                    "WirelessEnabled": B(self.radio),
                    "ActiveConnections": paths(active),
                    "Devices": paths([DEV, OTHER] if "dual" in f else [DEV])}
            if "unknown" in f:
                del data["WirelessEnabled"]
            return data
        if path == ref.NM_SETTINGS_PATH:
            return {"CanModify": B("readonly" not in f)}
        if path in (DEV, OTHER):
            first = path == DEV
            ap = first and self.hot and "pending" not in f
            if iface == ref.NM_WIFI_IFACE:
                return {"Mode": U(3 if ap or "foreign" in f else 2),
                        "WirelessCapabilities": U(0x28 if "weak" in f else 0x368 if "bg" in f else 0x68)}
            data = {"DeviceType": U(2), "Interface": ("wlan0" if not self.replaced else "wlan9") if first else "wlan1",
                    "Managed": B("unmanaged" not in f),
                    "State": U(100 if first and (self.client or self.hot) else 20 if not self.radio or "waiting" in f else 30),
                    "ActiveConnection": O(HOT if first and self.hot else CLIENT if first and self.client else "/")}
            if "incomplete" in f:
                del data["ActiveConnection"]
            return data
        if path == LOST:
            error("org.freedesktop.DBus.Error." + ("UnknownObject" if "gone" in f else "AccessDenied"))
        if path == UPLINK:
            return {"Uuid": "ethernet", "Type": "802-3-ethernet", "State": U(2), "Default": B("ipv6" not in f),
                    "Default6": B(True), "Devices": paths([BASE + "/Devices/3"])}
        if path in (CLIENT, HOT):
            hot = path == HOT
            return {"Uuid": ref.OWNED_UUID if hot else "station", "Type": WIFI, "State": U(1 if hot and "starting" in f else 3 if hot and "stopping" in f else 2),
                    "Default": B(not hot), "Devices": paths([DEV]), "Connection": O(PROFILE if hot else BASE + "/Settings/4")}
        error("org.freedesktop.DBus.Error.UnknownObject")

    @method(NM, in_signature="", out_signature="a{ss}")
    def GetPermissions(self):
        return {NM + "." + key: "no" if key in self.flags else "auth" if "auth" in self.flags else "yes"
                for key in ("network-control", "settings.modify.system", "wifi.share.protected", "enable-disable-wifi")}

    @method(ref.NM_SETTINGS_IFACE, in_signature="s", out_signature="o")
    def GetConnectionByUuid(self, uuid):
        assert uuid == ref.OWNED_UUID
        if self.profile is None:
            error(NM + ".Settings.InvalidConnection")
        if "denied" in self.flags:
            error("org.freedesktop.DBus.Error.AccessDenied")
        return O(PROFILE)

    @method(ref.NM_PROFILE_IFACE, in_signature="", out_signature="a{sa{sv}}", path_keyword="path")
    def GetSettings(self, path):
        assert path == PROFILE
        return self.profile

    @method(ref.NM_PROFILE_IFACE, in_signature="s", out_signature="a{sa{sv}}", path_keyword="path")
    def GetSecrets(self, section, path):
        assert path == PROFILE and section == SEC
        self.calls.append("secret")
        if "no-secret" in self.flags:
            error("org.freedesktop.DBus.Error.AccessDenied")
        if "replace-secret" in self.flags:
            self.replaced = True
        return {SEC: {"psk": self.profile[SEC]["psk"]}}

    def save(self, op, data, flags, extra):
        assert flags == 1 and not extra
        assert data["connection"]["uuid"] == ref.OWNED_UUID
        assert data[SEC]["proto"] == ["rsn"] and data[SEC]["pairwise"] == ["ccmp"]
        assert data["ipv4"]["method"] == "shared" and not data["connection"]["autoconnect"]
        assert isinstance(data[WIFI]["ssid"], dbus.Array) and data[WIFI]["ssid"].signature == "y"
        assert data[SEC]["psk"] == PASSWORD
        self.calls.append(op)
        if "save-error" in self.flags:
            error(NM + ".PermissionDenied")
        self.profile = data
        if "corrupt" in self.flags:
            self.profile["ipv4"]["method"] = "auto"

    @method(ref.NM_SETTINGS_IFACE, in_signature="a{sa{sv}}ua{sv}", out_signature="oa{sv}")
    def AddConnection2(self, data, flags, extra):
        self.save("add", data, flags, extra)
        return O(PROFILE), {}

    @method(ref.NM_PROFILE_IFACE, in_signature="a{sa{sv}}ua{sv}", out_signature="a{sv}", path_keyword="path")
    def Update2(self, data, flags, extra, path):
        assert path == PROFILE
        self.save("update", data, flags, extra)
        return {}

    @method(DBP, in_signature="ssv", out_signature="")
    def Set(self, iface, key, value):
        assert iface == NM and key == "WirelessEnabled" and isinstance(value, dbus.Boolean)
        self.calls.append("on" if value else "off")
        if "enable-error" in self.flags:
            error(NM + ".PermissionDenied")
        self.radio = bool(value)
        if "swap" in self.flags:
            self.replaced = True
        if "interference" in self.flags:
            self.PropertiesChanged(NM, {"Devices": paths([DEV])}, [])
        if "owner-loss" in self.flags:
            self.bus.release_name(NM)

    @method(NM, in_signature="ooo", out_signature="o")
    def ActivateConnection(self, profile, device, specific):
        assert device == DEV and specific == "/"
        if profile != PROFILE:
            assert profile == BASE + "/Settings/4"
            self.calls.append("client")
            self.client = True
            return O(CLIENT)
        self.calls.append("activate")
        if "fail" in self.flags:
            error(NM + ".ActivationFailed")
        if "uncertain" in self.flags:
            error("org.freedesktop.DBus.Error.NoReply")
        self.client = False
        self.hot = True
        return O(LOST if "race" in self.flags else HOT)

    @method(NM, in_signature="o", out_signature="")
    def DeactivateConnection(self, active):
        assert active == HOT
        self.calls.append("deactivate")
        self.hot = False

    @dbus.service.signal(DBP, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    @dbus.service.signal(NM, signature="")
    def CheckPermissions(self):
        pass


def line(proc, timeout=15):
    assert select.select([proc.stdout], [], [], timeout)[0], "missing backend output"
    data = proc.stdout.readline()
    assert data and b"private secret" not in data, "missing response or unredacted D-Bus error"
    return data


def run(net, address, switch, flags, requests):
    net.reset(flags)
    env = dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=address, RICE_RUST_BACKENDS=str(switch),
               RICE_DOTFILES_ROOT=str(ROOT), PYTHONDONTWRITEBYTECODE="1")
    proc = subprocess.Popen([ROOT / "rust/bin/rice-hotspot"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, bufsize=0, env=env)
    try:
        rows = [line(proc)]
        for index, request in enumerate(requests, 1):
            if request == "confirm":
                request = dict(op="start", confirmationToken=json.loads(rows[-1])["confirmationToken"], restoreWifiOnFailure=True)
            if isinstance(request, dict):
                request = json.dumps({"requestId": index, **request}).encode()
            proc.stdin.write(request + b"\n")
            rows.append(line(proc))
        if "signals" in flags:
            net.PropertiesChanged(NM, {"Connectivity": U(1)}, [])
            assert not select.select([proc.stdout], [], [], 0.25)[0]
            start = time.monotonic()
            net.CheckPermissions()
            for _ in range(3):
                net.PropertiesChanged(NM, {"WirelessEnabled": B(True)}, [])
            rows.append(line(proc, 1))
            assert 0.12 <= time.monotonic() - start < 0.9
            assert not select.select([proc.stdout], [], [], 0.24)[0]
            net.bus.release_name(NM)
            assert not json.loads(line(proc, 2))["ok"]
            net.bus.request_name(NM)
            rows.append(line(proc, 2))
        proc.stdin.close()
        assert proc.wait(timeout=3) == 0 and not proc.stderr.read(), "backend failed"
        return rows, net.calls
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        if "owner-loss" in flags:
            net.bus.request_name(NM)


def check(net, address):
    start = dict(op="start")
    stop = dict(op="stop")
    read = dict(op="read-password")
    qr = dict(op="share-qr", ssid=SSID)
    change = dict(op="configure", ssid="Mạng mới", password="", keepPassword=True)
    inspect = dict(op="status", inspect=True)
    cases = [
        ("new", [start, read, CONFIG, read, start, qr, stop, stop], ["add", "secret", "activate", "secret", "deactivate"]),
        ("", [inspect, change, {**change, "keepPassword": False}, {**CONFIG, "ssid": "Mạng mới", "password": ""}], ["secret", "update"]),
        ("new", [dict(op="configure", password=PASSWORD), {**CONFIG,"ssid":"đ"*17}, {**CONFIG,"password":"\0bad"}, {**CONFIG,"channel":True}, {**CONFIG,"channel":-1}, {**CONFIG,"deviceName":"unknown"}, {**CONFIG,"band":"a","channel":1}], []),
        ("client noroute", [start,"confirm",stop], ["activate","deactivate"]),
        ("client dual", [start, {**start, "confirmationToken":"stale"}, "confirm"], ["activate"]),
        ("off", [start,"confirm",stop], ["on","activate","deactivate"]),
        ("off fail", [start,"confirm"], ["on","activate","off"]),
        ("off fail auth", [start,"confirm"], ["on","activate"]),
        ("off fail interference", [start,"confirm"], ["on","activate"]),
        ("off enable-error", [start,"confirm"], ["on"]),
        ("off uncertain", [start,"confirm"], ["on","activate"]),
        ("off swap", [start,"confirm"], ["on"]),
        ("off fail owner-loss", [start,"confirm"], ["on","activate"]),
        ("off waiting", [start,"confirm"], ["on","off"]),
        ("race", [start], ["activate"]),
        ("active hidden", [inspect, CONFIG, {**qr,"ssid":"changed"}, qr, stop], ["secret","deactivate"]),
        ("active no-secret", [read,qr], ["secret","secret"]),
        ("replace-secret", [change], ["secret"]),
        ("new save-error", [CONFIG], ["add"]),
        ("corrupt", [CONFIG], ["update"]),
        ("gone", [start,stop], ["activate","deactivate"]),
        ("signals", [], []),
        ("", [b"", b"[]", b"\xff", b"{", b"null", b" " * 8193, {"op": None}, {"op": "read-password", "requestId": False}, {"op":"missing","requestId":None}], []),
    ]
    for flags in ("invalid", "normalized", "missing", "new dual client", "blocked", "disabled", "foreign", "weak", "readonly", "unmanaged", "ipv6", "bg", "network-control", "wifi.share.protected", "off enable-disable-wifi", "unknown", "denied", "read-error", "incomplete", "active starting", "active stopping", "active pending"):
        cases.append((flags, [inspect], []))
    cases.append(("client pending", [start, "confirm"], ["activate","deactivate","client"]))
    for flags, requests, expected in cases:
        reference, actions = run(net, address, 0, flags, requests)
        assert actions == expected, (flags, "reference", actions, expected)
        native, actions = run(net, address, 1, flags, requests)
        assert actions == expected, (flags, "native", actions, expected)
        for index, (a,b) in enumerate(zip(reference, native, strict=True)):
            if a != b:
                left, right = json.loads(a), json.loads(b)
                keys = [k for k in left.keys() | right.keys() if left.get(k) != right.get(k)]
                a, b = left.get("snapshot", {}), right.get("snapshot", {})
                fields = [k for k in a.keys() | b.keys() if a.get(k) != b.get(k)]
                raise AssertionError((flags, index, keys, fields, left.get("error"),right.get("error")))
    print(f"private NetworkManager parity: {len(cases)} scenarios")


if __name__ == "__main__":
    with subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address=1"], stdout=subprocess.PIPE) as bus:
        try:
            address = bus.stdout.readline().decode().strip()
            assert address.startswith("unix:")
            DBusGMainLoop(set_as_default=True)
            conn = dbus.bus.BusConnection(address)
            conn.request_name(NM)
            net = Network(conn, BASE)
            net.bus = conn
            loop = GLib.MainLoop()
            worker = threading.Thread(target=loop.run, daemon=True)
            worker.start()
            try:
                check(net, address)
            finally:
                loop.quit()
                worker.join(2)
                conn.close()
        finally:
            bus.terminate()
