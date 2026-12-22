#!/usr/bin/env python3
"""Narrow NetworkManager D-Bus owner for the Rice Shell hotspot profile."""

import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import time


OWNED_UUID = "b9beef9b-89c9-4118-92e4-f18f07c8ef72"
PROFILE_ID = "Rice Shell Hotspot"
NM_SERVICE = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
NM_SETTINGS_PATH = "/org/freedesktop/NetworkManager/Settings"
NM_IFACE = "org.freedesktop.NetworkManager"
NM_DEVICE_IFACE = "org.freedesktop.NetworkManager.Device"
NM_WIFI_IFACE = "org.freedesktop.NetworkManager.Device.Wireless"
NM_ACTIVE_IFACE = "org.freedesktop.NetworkManager.Connection.Active"
NM_SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings"
NM_PROFILE_IFACE = "org.freedesktop.NetworkManager.Settings.Connection"
DBUS_PROPERTIES_IFACE = "org.freedesktop.DBus.Properties"
WIFI_DEVICE_TYPE = 2
WIFI_CAP_CCMP = 0x08
WIFI_CAP_RSN = 0x20
WIFI_CAP_AP = 0x40
WIFI_CAP_FREQ_VALID = 0x100
WIFI_BANDS = {"bg": 0x200, "a": 0x400}
QRENCODE = "/usr/bin/qrencode"
DEVICE_STATE_UNAVAILABLE = 20
DEVICE_STATE_DISCONNECTED = 30
ACTIVE_STATE_ACTIVATED = 2
WIFI_MODE_AP = 3


class HotspotError(Exception):
    """A safe, user-facing error that contains no profile secret."""


def _run_info(*args):
    """Optional, read-only radio probes. Never pass credentials to these tools."""
    try:
        return subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, check=True, timeout=1,
                              encoding="utf-8", errors="replace", env={"LC_ALL": "C", "PATH": os.defpath}).stdout
    except (OSError, subprocess.SubprocessError):
        return None


def _ap_channels(interface):
    # A band supported in station mode may still forbid starting an AP (no IR).
    try:
        phy = os.path.basename(os.readlink(f"/sys/class/net/{interface}/phy80211"))
    except OSError:
        return None
    if not re.fullmatch(r"phy\d+", phy):
        return None
    info = _run_info("iw", "phy", phy, "info")
    if not info:
        return None
    channels = {"bg": [], "a": []}
    found = False
    for frequency, channel, flags in re.findall(
            r"\*\s+(\d+)(?:\.0+)? MHz \[(\d+)\]([^\n]*)", info):
        frequency, channel = int(frequency), int(channel)
        if not (2412 <= frequency <= 2484 or 5180 <= frequency <= 5885):
            continue
        found = True
        if re.search(r"disabled|no IR|passive scan|radar detection|no 20\s?MHz", flags, re.I):
            continue
        if frequency == 2407 + channel * 5 and 1 <= channel <= 13:
            channels["bg"].append(channel)
        elif frequency == 5000 + channel * 5 and 36 <= channel <= 177:
            channels["a"].append(channel)
    return channels if found else None


def _check_radio(adapter, band, channel):
    if band not in ("", "bg", "a") or type(channel) is not int or channel < 0 or (channel and not band):
        raise HotspotError("Select a valid hotspot band and channel.")
    if not band:
        return
    channels = _ap_channels(adapter["name"])
    if band not in adapter["bands"] or (channels is not None and not channels[band]):
        raise HotspotError("This band has no available hotspot channel. Try Auto or 2.4 GHz.")
    if channel and (channels is None or channel not in channels[band]):
        raise HotspotError("This channel is unavailable for hotspot use. Select Auto or another channel.")


def _station_details(interface):
    info = _run_info("iw", "dev", interface, "info") or ""
    if not re.search(r"^\s*type AP\s*$", info, re.M):
        return {}
    channel = re.search(r"^\s*channel (\d+) \((\d+)(?:\.0+)? MHz\)", info, re.M)
    details = {"channel": int(channel[1]), "frequency": int(channel[2])} if channel else {}
    stations = _run_info("iw", "dev", interface, "station", "dump")
    if stations is None:
        return details
    clients = []
    for station in re.split(r"^Station ", stations, flags=re.M)[1:]:
        mac = re.match(r"([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})\s", station)
        if not mac or re.search(r"^\s*(?:authorized|associated):\s*no\b", station, re.M):
            continue
        signal = re.search(r"^\s*signal:\s*(-?\d+)", station, re.M)
        clients.append({"mac": mac[1].lower(), "signal": int(signal[1]) if signal else None})
    if clients:
        # Neighbour entries can outlive clients. Only enrich associated stations.
        try:
            neighbors = json.loads(_run_info("ip", "-j", "-4", "neigh", "show", "dev", interface) or "[]")
            addresses = {item["lladdr"].lower(): item["dst"] for item in neighbors
                         if "lladdr" in item and not {"FAILED", "INCOMPLETE"}.intersection(item.get("state", []))}
            for client in clients:
                client["ip"] = addresses.get(client["mac"], "")
        except (ValueError, KeyError, TypeError, AttributeError):
            pass
    details["clients"] = clients
    return details


def _wifi_qr(ssid, password, hidden):
    def escape(value):
        return re.sub(r'([\\;,:"])', r'\\\1', value)

    fields = f"WIFI:T:WPA;S:{escape(ssid)};P:{escape(password)};"
    payload = fields + ("H:true;;" if hidden else ";")
    try:
        image = subprocess.run([QRENCODE, "-t", "PNG", "-s", "6", "-o", "-"],
                               input=payload.encode("utf-8"), stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, check=True, timeout=2).stdout
    except (OSError, subprocess.SubprocessError):
        raise HotspotError("Could not generate a Wi-Fi QR code. Check that qrencode is installed.") from None
    return "data:image/png;base64," + base64.b64encode(image).decode("ascii")


def validate_configuration(ssid, password):
    if not isinstance(ssid, str) or not isinstance(password, str):
        raise HotspotError("Enter a network name and password.")
    try:
        ssid_bytes = ssid.encode("utf-8")
        password_bytes = password.encode("utf-8")
    except UnicodeEncodeError as error:
        raise HotspotError("The network name or password contains invalid text.") from error
    if b"\0" in ssid_bytes or b"\0" in password_bytes:
        raise HotspotError("The network name or password contains invalid text.")
    if not 1 <= len(ssid_bytes) <= 32:
        raise HotspotError("The network name must use 1 to 32 UTF-8 bytes.")
    if not 8 <= len(password_bytes) <= 63:
        raise HotspotError("The WPA2 password must use 8 to 63 UTF-8 bytes.")
    return ssid_bytes


def build_profile_settings(ssid, password, interface_name, band="", channel=0):
    ssid_bytes = validate_configuration(ssid, password)
    if not isinstance(interface_name, str) or not interface_name:
        raise HotspotError("No suitable Wi-Fi adapter is available.")
    return {
        "connection": {
            "id": PROFILE_ID,
            "uuid": OWNED_UUID,
            "type": "802-11-wireless",
            "interface-name": interface_name,
            "autoconnect": False,
        },
        "802-11-wireless": {
            "mode": "ap",
            "ssid": ssid_bytes,
            **({"band": band} if band else {}),
            **({"channel": channel} if channel else {}),
            "security": "802-11-wireless-security",
            "hidden": False,
        },
        "802-11-wireless-security": {
            "key-mgmt": "wpa-psk",
            "auth-alg": "open",
            "proto": ["rsn"],
            "pairwise": ["ccmp"],
            "group": ["ccmp"],
            "psk": password,
            "psk-flags": 0,
        },
        "ipv4": {"method": "shared"},
        "ipv6": {"method": "ignore"},
    }


def _setting(settings, name):
    return settings.get(name, {}) if isinstance(settings, dict) else {}


def _ssid_is_valid(value):
    try:
        raw = bytes(value)
        return 1 <= len(raw) <= 32 and bool(raw.decode("utf-8"))
    except (TypeError, ValueError, UnicodeDecodeError):
        return False


def _profile_is_valid(settings):
    connection = _setting(settings, "connection")
    wireless = _setting(settings, "802-11-wireless")
    security = _setting(settings, "802-11-wireless-security")
    ipv4 = _setting(settings, "ipv4")
    wireless_sec = wireless.get("security")
    return (
        connection.get("uuid") == OWNED_UUID
        and connection.get("type") == "802-11-wireless"
        and connection.get("autoconnect") is False
        and bool(connection.get("interface-name"))
        and wireless.get("mode") == "ap"
        and _ssid_is_valid(wireless.get("ssid"))
        and (wireless_sec is None or wireless_sec == "802-11-wireless-security")
        and security.get("key-mgmt") == "wpa-psk"
        and security.get("proto") == ["rsn"]
        and security.get("pairwise") == ["ccmp"]
        and security.get("group") == ["ccmp"]
        and security.get("psk-flags", 0) == 0
        and ipv4.get("method") == "shared"
    )


def _decode_ssid(value):
    if isinstance(value, (bytes, bytearray, list, tuple)):
        try:
            return bytes(value).decode("utf-8")
        except (UnicodeDecodeError, ValueError):
            return ""
    return ""


def _permission(permissions, name):
    full_name = "org.freedesktop.NetworkManager." + name
    return permissions.get(full_name, permissions.get(name, "no")) in ("yes", "auth")


def _owned_profile(state):
    matches = []
    for profile in state.get("profiles", []):
        settings = profile.get("settings", {})
        if _setting(settings, "connection").get("uuid") == OWNED_UUID:
            matches.append(profile)
    if len(matches) > 1:
        raise HotspotError("Multiple profiles use the Rice Shell UUID; no profile was changed.")
    return matches[0] if matches else None


def _owned_active(state):
    return next(
        (active for active in state.get("active_connections", [])
         if active.get("uuid") == OWNED_UUID),
        None,
    )


def _device_is_idle(state, device):
    return (device.get("managed") and device.get("state") == DEVICE_STATE_DISCONNECTED
            and device.get("mode") != WIFI_MODE_AP and device.get("active_connection") == "/"
            and not any(device["path"] in item.get("devices", [])
                        for item in state.get("active_connections", [])))


def _idle_adapters(state):
    """Identify all free radios, including adapters still waiting for firmware."""
    wifi = [d for d in state.get("devices", []) if d.get("device_type") == WIFI_DEVICE_TYPE]
    if (not wifi or not state.get("wireless_hardware_enabled") or not state.get("networking_enabled")
            or any(not d.get("managed") or not d.get("interface") or not d.get("path")
                   or d.get("active_connection") != "/" or d.get("mode") == WIFI_MODE_AP
                   or d.get("state") not in (DEVICE_STATE_UNAVAILABLE, DEVICE_STATE_DISCONNECTED)
                   for d in wifi)):
        return None
    paths = {d["path"] for d in wifi}
    if any(c.get("type") == "802-11-wireless" or paths.intersection(c.get("devices", []))
           for c in state.get("active_connections", [])):
        return None
    return sorted((d["path"], d["interface"]) for d in wifi)


class HotspotManager:
    """Implements the profile lifecycle against a small NetworkManager adapter."""

    def __init__(self, network_manager):
        self.nm = network_manager

    def handle(self, request):
        request_id = request.get("requestId")
        self.radio_enabled_for_request = False
        self.restore_adapters = None
        try:
            operation = request.get("op", "status")
            if operation == "status":
                status = self.snapshot()
                if request.get("inspect") is True:
                    if status["verifiedActive"]:
                        status["stationDetails"] = _station_details(status["deviceName"])
                    elif not status["active"]:
                        status["channels"] = {item["name"]: _ap_channels(item["name"])
                                              for item in status["adapters"]}
                result = {"ok": True, "snapshot": status}
            elif operation == "configure":
                result = self._configure(request)
            elif operation == "read-password" and type(request_id) is int and request_id > 0:
                result = {"ok": True, "password": self._read_password()}
            elif operation == "share-qr" and type(request_id) is int and request_id > 0:
                state = self.nm.snapshot()
                status = self.snapshot(state)
                if not status["verifiedActive"] or status["ssid"] != request.get("ssid"):
                    raise HotspotError("The active hotspot changed. Check its name before sharing.")
                profile = _owned_profile(state)
                wireless = profile["settings"]["802-11-wireless"]
                password = self._read_password(profile)
                result = {"ok": True, "qr": _wifi_qr(status["ssid"], password, wireless.get("hidden", False))}
            elif operation == "start":
                result = self._start(request)
            elif operation == "stop":
                result = self._stop()
            else:
                raise HotspotError("Unsupported hotspot request.")
        except HotspotError as error:
            result = {"ok": False, "error": str(error)}
            try:
                result["snapshot"] = self.snapshot()
            except Exception:
                result["snapshot"] = self._unavailable_snapshot()
        except Exception:
            # D-Bus errors may contain a serialized method payload. Never forward them.
            result = {
                "ok": False,
                "error": "NetworkManager could not complete the hotspot request.",
                "snapshot": self._unavailable_snapshot(),
            }
        if self.radio_enabled_for_request and not result.get("ok"):
            if self.restore_adapters and not result.get("confirmationRequired"):
                self._restore_radio(result)
            if not result.get("wifiRestored") and result.get("snapshot", {}).get("wifiEnabled") is not False:
                result["wifiEnabledByAttempt"] = True
                if not result.get("confirmationRequired"):
                    result["error"] += " Wi-Fi may remain enabled; turn it off manually if desired."
        if request_id is not None:
            result["requestId"] = request_id
        return result

    def snapshot(self, state=None):
        if state is None:
            state = self.nm.snapshot()
        if type(state.get("wireless_enabled")) is not bool:
            raise HotspotError("NetworkManager did not report the Wi-Fi radio state.")
        profile = _owned_profile(state)
        profile_settings = profile.get("settings", {}) if profile else {}
        profile_valid = bool(profile and _profile_is_valid(profile_settings))
        owned_active = _owned_active(state)
        active = bool(owned_active and owned_active.get("state", ACTIVE_STATE_ACTIVATED)
                      in (1, ACTIVE_STATE_ACTIVATED, 3))

        active_device_paths = set(owned_active.get("devices", [])) if owned_active else set()
        devices = [
            device for device in state.get("devices", [])
            if device.get("device_type") == WIFI_DEVICE_TYPE and device.get("managed", True)
            and device.get("path") and device.get("interface")
            and (device.get("capabilities", 0) & (WIFI_CAP_AP | WIFI_CAP_RSN | WIFI_CAP_CCMP))
            == (WIFI_CAP_AP | WIFI_CAP_RSN | WIFI_CAP_CCMP)
            and (device.get("mode") != WIFI_MODE_AP or device.get("path") in active_device_paths)
        ]
        clients = {
            path: item for item in state.get("active_connections", [])
            if item.get("type") == "802-11-wireless" and item.get("uuid") != OWNED_UUID
            and item.get("state", ACTIVE_STATE_ACTIVATED) in (1, ACTIVE_STATE_ACTIVATED)
            for path in item.get("devices", [])
        }
        devices.sort(key=lambda item: (item["path"] in clients, item["interface"].casefold()))
        adapters = [{
            "name": item["interface"],
            "client": item["path"] in clients,
            "bands": [band for band, bit in WIFI_BANDS.items()
                      if not item["capabilities"] & WIFI_CAP_FREQ_VALID or item["capabilities"] & bit],
        } for item in devices]
        bound_interface = _setting(profile_settings, "connection").get("interface-name")
        device = next((item for item in devices if item["path"] in active_device_paths), None)
        if device is None and bound_interface:
            device = next((item for item in devices
                           if item.get("interface") == bound_interface), None)
        if device is None and devices:
            device = devices[0]
        active_client = clients.get(device["path"]) if device else None

        verified_active = bool(
            active and owned_active
            and owned_active.get("state") == ACTIVE_STATE_ACTIVATED
            and profile_valid and device
            and device.get("path") in active_device_paths
            and device["interface"] == bound_interface
            and device.get("active_connection") in (None, owned_active.get("path"))
            and device.get("mode") == WIFI_MODE_AP
        )

        routes = [item for item in state.get("active_connections", [])
                  if item.get("uuid") != OWNED_UUID
                  and item.get("state", ACTIVE_STATE_ACTIVATED) == ACTIVE_STATE_ACTIVATED
                  and item.get("default")]
        independent_upstream = next((route for route in routes
                                     if not device or device["path"] not in route.get("devices", [])), None)

        permissions = state.get("permissions", {})
        modify_allowed = state.get("can_modify", True) and _permission(
            permissions, "settings.modify.system"
        )
        network_allowed = _permission(permissions, "network-control")
        wifi_share_allowed = _permission(permissions, "wifi.share.protected")
        wifi_allowed = state.get("wireless_enabled") or _permission(
            permissions, "enable-disable-wifi"
        )
        configured = bool(profile_valid)
        profile_device_matches = bool(
            configured and device and bound_interface == device.get("interface")
        )
        can_configure = bool(device and modify_allowed and (not profile or profile_valid))
        can_start = bool(
            device and state.get("networking_enabled") and state.get("wireless_hardware_enabled")
            and wifi_allowed and network_allowed and wifi_share_allowed and configured
            and profile_device_matches and (independent_upstream or (active_client and active_client.get("default"))) and not active
        )

        if active and verified_active:
            tile_status, lifecycle_state = "On", "active"
        elif active and owned_active.get("state") == 1:
            tile_status, lifecycle_state = "Starting…", "starting"
        elif active and owned_active.get("state") == 3:
            tile_status, lifecycle_state = "Stopping…", "stopping"
        elif active:
            tile_status, lifecycle_state = "Active profile needs review", "error"
        elif not state.get("networking_enabled", False):
            tile_status, lifecycle_state = "Unavailable", "unavailable"
        elif not state.get("wireless_hardware_enabled", False):
            tile_status, lifecycle_state = "Hardware blocked", "unavailable"
        elif not devices:
            tile_status, lifecycle_state = "Secure AP unavailable", "unavailable"
        elif (not configured and not modify_allowed) or not (wifi_allowed and network_allowed and wifi_share_allowed):
            tile_status, lifecycle_state = "Permission required", "unavailable"
        elif profile and not profile_valid:
            tile_status, lifecycle_state = "Profile needs repair", "error"
        elif configured and not profile_device_matches:
            tile_status, lifecycle_state = "Saved adapter unavailable", "error"
        elif not configured:
            tile_status, lifecycle_state = "Set up hotspot", "off"
        elif not routes:
            tile_status, lifecycle_state = "No upstream", "off"
        elif not independent_upstream:
            tile_status, lifecycle_state = "Local AP only", "off"
        else:
            tile_status, lifecycle_state = "Ready", "off"

        upstream_type = ""
        if independent_upstream:
            upstream_type = {
                "802-3-ethernet": "Ethernet",
                "802-11-wireless": "Wi-Fi",
                "vpn": "VPN",
            }.get(independent_upstream.get("type"), "Other network")

        upstream_available = False
        if active and verified_active:
            if independent_upstream:
                upstream_status = upstream_type + " route available. Internet access not tested."
                upstream_available = True
            else:
                upstream_status = "No active upstream route; internet sharing is unavailable."
        elif active:
            upstream_status = "NetworkManager status is unverified; internet sharing is unavailable."
        elif independent_upstream:
            upstream_status = upstream_type + " route available."
            upstream_available = True
        elif active_client and active_client.get("default"):
            upstream_status = f"Wi-Fi on {device['interface']} will disconnect. Devices can connect locally without Internet."
        else:
            upstream_status = "Connect an upstream network before starting."

        free = bool(state.get("wireless_enabled") and device and _idle_adapters(state))
        wifi_idle = free and all(d["state"] == DEVICE_STATE_DISCONNECTED
                                 for d in state["devices"] if d.get("device_type") == WIFI_DEVICE_TYPE)
        wireless = _setting(profile_settings, "802-11-wireless")
        profile_ssid = _decode_ssid(wireless.get("ssid"))
        interface_name = device.get("interface", "") if device else ""
        return {
            "available": bool(devices),
            "state": lifecycle_state,
            "active": active,
            "verifiedActive": verified_active,
            "canStart": can_start,
            "canConfigure": can_configure,
            "busy": False,
            "tileStatus": tile_status,
            "adapters": adapters,
            "profileAdapter": bound_interface if profile_valid else "",
            "band": wireless.get("band", ""),
            "channel": wireless.get("channel", 0),
            "qrAvailable": verified_active and os.access(QRENCODE, os.X_OK),
            "deviceName": interface_name,
            # WifiDrawer.qml matches this string to NetworkDevice.name/address.
            "devicePath": interface_name,
            "ssid": profile_ssid,
            "profileConfigured": configured,
            "security": "WPA2-Personal (RSN)" if configured and verified_active
            else ("Unverified active profile" if active else "WPA2-Personal (RSN) required"),
            "upstreamAvailable": upstream_available,
            "upstreamStatus": upstream_status,
            "clientConflict": bool(active_client),
            "wifiEnabled": bool(state.get("wireless_enabled")),
            "wifiIdle": wifi_idle,
            "wifiWaiting": free and not wifi_idle,
            "error": "The owned profile settings do not match the secure hotspot configuration."
            if profile and not profile_valid else (
                "NetworkManager has not verified the owned adapter in AP mode."
                if active and not verified_active else ""
            ),
        }

    @staticmethod
    def _unavailable_snapshot():
        return {
            "available": False,
            "state": "unavailable",
            "active": False,
            "verifiedActive": False,
            "canStart": False,
            "canConfigure": False,
            "busy": False,
            "tileStatus": "NetworkManager unavailable",
            "deviceName": "",
            "devicePath": "",
            "ssid": "",
            "profileConfigured": False,
            "security": "",
            "upstreamAvailable": False,
            "upstreamStatus": "NetworkManager status is unavailable.",
            "clientConflict": False,
            "error": "NetworkManager is unavailable.",
        }

    def _read_password(self, profile=None):
        if profile is None:
            profile = _owned_profile(self.nm.snapshot())
        if not profile or not _profile_is_valid(profile.get("settings", {})):
            raise HotspotError("No saved Rice Shell hotspot password is available.")
        try:
            password = self.nm.read_password(profile["path"])
        except Exception:
            raise HotspotError("NetworkManager did not allow reading the saved hotspot password.") from None
        if not isinstance(password, str) or not password:
            raise HotspotError("NetworkManager did not return a saved hotspot password.")
        return password

    def _configure(self, request):
        ssid = request.get("ssid")
        password = request.get("password", "")
        state = self.nm.snapshot()
        status = self.snapshot(state)
        if status["active"]:
            raise HotspotError("Stop the hotspot before changing its profile.")
        profile = _owned_profile(state)
        if profile and not _profile_is_valid(profile.get("settings", {})):
            raise HotspotError("The exact Rice Shell profile has unexpected settings; it was left unchanged.")
        if not status["canConfigure"]:
            raise HotspotError("A permitted, secure-capable Wi-Fi adapter is unavailable.")
        name = request.get("deviceName", status["deviceName"])
        adapter = next((item for item in status["adapters"] if item["name"] == name), None)
        if not adapter:
            raise HotspotError("The selected Wi-Fi adapter is unavailable. Select another adapter.")
        band = request.get("band", status["band"])
        channel = request.get("channel", status["channel"] if band == status["band"] else 0)
        _check_radio(adapter, band, channel)
        if profile and password == "":
            bound = profile["settings"]["connection"]["interface-name"]
            if (ssid, name, band, channel) == (status["ssid"], bound, status["band"], status["channel"]):
                return {"ok": True, "snapshot": status}
            if request.get("keepPassword") is not True:
                raise HotspotError("Enter the saved password or choose to keep it.")
            password = self._read_password(profile)
        if not password:
            raise HotspotError("Enter a WPA2 password to save this hotspot.")
        profile_settings = build_profile_settings(ssid, password, name, band, channel)
        # Channel inspection and GetSecrets can take time or require authentication.
        # Recheck the profile and adapter before overwriting NetworkManager settings.
        if band or request.get("keepPassword") is True:
            fresh = self.nm.snapshot()
            selected = next(item for item in state["devices"] if item.get("interface") == name)
            refreshed = self.snapshot(fresh)
            if (_owned_profile(fresh) != profile or _owned_active(fresh)
                    or not refreshed["canConfigure"] or adapter not in refreshed["adapters"]
                    or not any(item.get("path") == selected["path"] and item.get("interface") == name
                               for item in fresh["devices"])):
                raise HotspotError("Hotspot settings or the adapter changed. Review before saving.")
        if profile:
            self.nm.update_profile(profile["path"], profile_settings)
        else:
            self.nm.add_profile(profile_settings)
        fresh_state = self.nm.snapshot()
        fresh_profile = _owned_profile(fresh_state)
        fresh_status = self.snapshot(fresh_state)
        if (not fresh_profile or not _profile_is_valid(fresh_profile.get("settings", {}))
                or fresh_profile["settings"]["connection"]["interface-name"] != name
                or (fresh_status["ssid"], fresh_status["band"], fresh_status["channel"]) != (ssid, band, channel)):
            raise HotspotError("NetworkManager did not accept the profile settings.")
        return {"ok": True, "snapshot": fresh_status}

    def _confirmation_token(self, device, client, status):
        identity = "\0".join((
            OWNED_UUID, getattr(self.nm, "owner", NM_SERVICE),
            status["ssid"], status["band"], str(status["channel"]), str(status["upstreamAvailable"]),
            device.get("path", "") if device else "",
            client.get("path", "") if client else "",
            client.get("uuid", "") if client else "",
        ))
        return hashlib.sha256(identity.encode("utf-8")).hexdigest()[:32]

    def _restore_radio(self, result):
        # The checkbox authorizes this attempt only. Never retry a global write
        # after a timeout, a change of owner, or an uncertain snapshot.
        try:
            state = self.nm.snapshot()
            permissions = state.get("permissions", {})
            key = "enable-disable-wifi"
            if (not state.get("wireless_enabled") or _idle_adapters(state) != self.restore_adapters
                    or permissions.get("org.freedesktop.NetworkManager." + key, permissions.get(key)) != "yes"
                    or time.monotonic() >= self.restore_until):
                return
            sent = self.nm.disable_wifi()
            result["snapshot"] = self.snapshot()
            if sent is True and result["snapshot"]["available"] and result["snapshot"]["wifiEnabled"] is False:
                result["wifiRestored"] = True
                result["error"] += " Wi-Fi was turned back off."
        except Exception:
            # No evidence of restoration. Keep the start error without D-Bus details.
            result["snapshot"] = self._unavailable_snapshot()

    def _start(self, request):
        state = self.nm.snapshot()
        status = self.snapshot(state)
        if status["active"]:
            return {"ok": True, "snapshot": status}
        profile = _owned_profile(state)
        if profile and not _profile_is_valid(profile.get("settings", {})):
            raise HotspotError("The exact Rice Shell profile has unexpected settings; it was left unchanged.")
        if not profile:
            raise HotspotError("Set up and save the protected hotspot first.")
        if not status["canStart"]:
            raise HotspotError(status["tileStatus"] + ". Hotspot was not started.")
        if not state.get("wireless_enabled"):
            adapter = next(item for item in state["devices"]
                           if item.get("interface") == status["deviceName"]
                           and item.get("device_type") == WIFI_DEVICE_TYPE)
            token = self._confirmation_token(adapter, None, status) + "-radio"
            if request.get("confirmationToken") != token:
                return {"ok": False, "confirmationRequired": True, "confirmationToken": token,
                        "confirmationReason": "enable-radio", "snapshot": status}
            started = time.monotonic()
            try:
                self.nm.enable_wifi()
            except HotspotError:
                raise
            except Exception:
                raise HotspotError("NetworkManager did not confirm the change. Wi-Fi may remain enabled.") from None
            self.radio_enabled_for_request = True
            if request.get("restoreWifiOnFailure") is True:
                self.restore_adapters = _idle_adapters(state)
                self.restore_until = started + 20.0
            deadline = started + 4.0
            while True:
                state = self.nm.snapshot()
                current = next((d for d in state["devices"] if d.get("path") == adapter["path"]
                                and d.get("interface") == adapter["interface"]
                                and d.get("device_type") == WIFI_DEVICE_TYPE), None)
                if not current:
                    self.restore_adapters = None
                    raise HotspotError("The selected Wi-Fi adapter changed. Try again.")
                if not state.get("wireless_enabled") or _idle_adapters(state) != self.restore_adapters:
                    self.restore_adapters = None
                if state.get("wireless_enabled") and current.get("state", 0) >= DEVICE_STATE_DISCONNECTED:
                    break
                if time.monotonic() >= deadline:
                    raise HotspotError("The Wi-Fi adapter did not become ready.")
                time.sleep(0.2)
            status = self.snapshot(state)
            if _owned_active(state):
                self.restore_adapters = None
                raise HotspotError("Another hotspot activation appeared while enabling Wi-Fi.")
            if not status["canStart"]:
                raise HotspotError(status["tileStatus"] + ". Hotspot was not started.")
            if status["deviceName"] != adapter["interface"] or _owned_profile(state) != profile:
                raise HotspotError("The saved hotspot or its adapter changed. Try again.")

        device = next(
            (item for item in state.get("devices", [])
             if item.get("interface") == status["deviceName"]
             and item.get("device_type") == WIFI_DEVICE_TYPE),
            None,
        )
        if not device:
            raise HotspotError("The Wi-Fi adapter was removed before the hotspot could start.")
        if status["band"] or status["channel"]:
            adapter = next(item for item in status["adapters"] if item["name"] == status["deviceName"])
            _check_radio(adapter, status["band"], status["channel"])
            state = self.nm.snapshot()
            status = self.snapshot(state)
            if (not status["canStart"] or not state["wireless_enabled"] or _owned_profile(state) != profile
                    or device not in state["devices"]):
                raise HotspotError("The hotspot or Wi-Fi adapter changed. Review before starting.")
        conflict = next(
            (item for item in state.get("active_connections", [])
             if item.get("type") == "802-11-wireless"
             and item.get("uuid") != OWNED_UUID
             and device["path"] in item.get("devices", [])
             and item.get("state", ACTIVE_STATE_ACTIVATED)
             in (1, ACTIVE_STATE_ACTIVATED)),
            None,
        )
        token = self._confirmation_token(device, conflict, status) if conflict else ""
        if conflict and request.get("confirmationToken") != token:
            return {
                "ok": False,
                "confirmationRequired": True,
                "confirmationToken": token,
                "snapshot": status,
            }

        if conflict:
            if device.get("active_connection") != conflict["path"]:
                raise HotspotError("The Wi-Fi client changed. Try again.")
        elif not _device_is_idle(state, device):
            self.restore_adapters = None
            raise HotspotError("The Wi-Fi adapter is busy. Try again.")
        previous_profile_path = conflict.get("connection", "") if conflict else ""
        activation = None
        try:
            activation = self.nm.activate(profile["path"], device["path"])
            deadline = time.monotonic() + 10.0
            while time.monotonic() < deadline:
                fresh_state = self.nm.snapshot()
                current = _owned_active(fresh_state)
                if current and (current["path"] != activation or device["path"] not in current["devices"]):
                    self.restore_adapters = None
                    raise HotspotError("Another hotspot activation replaced this request.")
                verified = self.snapshot(fresh_state)
                if verified.get("verifiedActive"):
                    return {"ok": True, "snapshot": verified}
                time.sleep(0.2)
            raise HotspotError("NetworkManager did not confirm the hotspot became active. Try Auto or 2.4 GHz.")
        except Exception as error:
            self._rollback_partial_start(device["path"], previous_profile_path, activation)
            if isinstance(error, HotspotError):
                raise
            raise HotspotError("Hotspot activation failed. Check the selected adapter, band and channel.")

    def _rollback_partial_start(self, device_path, previous_profile_path, activation):
        try:
            state = self.nm.snapshot()
            for active in state.get("active_connections", []):
                if (activation and active.get("path") == activation and active.get("uuid") == OWNED_UUID
                        and device_path in active.get("devices", [])):
                    self.nm.deactivate(activation)
            if not activation or not previous_profile_path or previous_profile_path == "/":
                return
            state = self.nm.snapshot()
            device = next((item for item in state.get("devices", [])
                           if item.get("path") == device_path), None)
            if not device or not state.get("wireless_enabled") or not state.get("wireless_hardware_enabled"):
                return
            if not _device_is_idle(state, device):
                return
            self.nm.activate(previous_profile_path, device_path)
        except Exception:
            # Leave the actual state for the next status update; never broaden rollback.
            return

    def _stop(self):
        state = self.nm.snapshot()
        active = _owned_active(state)
        if active and active.get("state", ACTIVE_STATE_ACTIVATED) in (1, ACTIVE_STATE_ACTIVATED):
            self.nm.deactivate(active["path"])
        if active and active.get("state", ACTIVE_STATE_ACTIVATED) in (1, ACTIVE_STATE_ACTIVATED, 3):
            deadline = time.monotonic() + 8.0
            while time.monotonic() < deadline:
                fresh_state = self.nm.snapshot()
                status = self.snapshot(fresh_state)
                if not status["active"]:
                    return {"ok": True, "snapshot": status}
                time.sleep(0.2)
            raise HotspotError("NetworkManager did not confirm the hotspot stopped.")
        return {"ok": True, "snapshot": self.snapshot(state)}


class GioNetworkManager:
    """GetSecrets is reserved for explicit reveal, QR sharing or password reuse."""

    def __init__(self, connection, gio, glib):
        self.connection = connection
        self.gio = gio
        self.glib = glib
        self.owner = NM_SERVICE

    @classmethod
    def connect(cls):
        import gi

        gi.require_version("Gio", "2.0")
        from gi.repository import Gio, GLib

        connection = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
        return cls(connection, Gio, GLib)

    def start_request(self, request):
        # Pin object paths to one daemon. A new owner can reuse them.
        self.owner = self.connection.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetNameOwner", self.glib.Variant("(s)", (NM_SERVICE,)), None,
            self.gio.DBusCallFlags.NONE, 3000, None).unpack()[0]
        manager = HotspotManager(self)
        if request.get("restoreWifiOnFailure") is not True:
            return manager.handle(request)

        # Calls are synchronous. Queue only radio-change signals on a private
        # context so draining them cannot re-enter the stdin request handler.
        self.radio_changes = self.glib.MainContext.new()
        self.radio_changed = False
        watches = []
        try:
            self.radio_changes.push_thread_default()
            try:
                for match in (
                    (self.owner, DBUS_PROPERTIES_IFACE, "PropertiesChanged", NM_PATH, NM_IFACE),
                    ("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                     "/org/freedesktop/DBus", NM_SERVICE),
                ):
                    watches.append(self.connection.signal_subscribe(
                        *match, self.gio.DBusSignalFlags.NONE, self._radio_change, None))
            finally:
                self.radio_changes.pop_thread_default()
            return manager.handle(request)
        finally:
            for watch in watches:
                self.connection.signal_unsubscribe(watch)

    def _radio_change(self, _conn, _sender, _path, _iface, name, parameters, _data):
        if name == "NameOwnerChanged":
            self.radio_changed = True
            return
        _, changes, invalidated = parameters.unpack()
        relevant = {"WirelessEnabled", "WirelessHardwareEnabled", "NetworkingEnabled",
                    "ActiveConnections", "Devices"}
        if (relevant.intersection(invalidated) or changes.get("WirelessEnabled", True) is not True
                or (relevant - {"WirelessEnabled"}).intersection(changes)):
            self.radio_changed = True

    def _call(self, path, interface, method, signature="", values=()):
        parameters = self.glib.Variant("(" + signature + ")", tuple(values))
        result = self.connection.call_sync(
            self.owner,
            path,
            interface,
            method,
            parameters,
            None,
            self.gio.DBusCallFlags.NONE,
            8000,
            None,
        )
        return result.unpack()

    def _properties(self, path, interface):
        return self._call(
            path, DBUS_PROPERTIES_IFACE, "GetAll", "s", (interface,)
        )[0]

    def snapshot(self):
        manager = self._properties(NM_PATH, NM_IFACE)
        settings = self._properties(NM_SETTINGS_PATH, NM_SETTINGS_IFACE)
        permissions = self._call(NM_PATH, NM_IFACE, "GetPermissions")[0]
        devices = []
        for path in manager.get("Devices", []):
            props = self._properties(path, NM_DEVICE_IFACE)
            if props.get("DeviceType") != WIFI_DEVICE_TYPE:
                continue
            wireless = self._properties(path, NM_WIFI_IFACE)
            devices.append({
                "path": path,
                "interface": props.get("Interface", ""),
                "device_type": props.get("DeviceType", 0),
                "managed": props.get("Managed", False),
                "state": props.get("State", 0),
                "mode": wireless.get("Mode", 0),
                "capabilities": wireless.get("WirelessCapabilities", 0),
                "active_connection": props.get("ActiveConnection"),
            })

        active_connections = []
        for path in manager.get("ActiveConnections", []):
            try:
                props = self._properties(path, NM_ACTIVE_IFACE)
            except self.glib.Error as error:
                # A replaced Wi-Fi client may disappear after the list was read.
                if self.gio.DBusError.get_remote_error(error) in (
                    "org.freedesktop.DBus.Error.UnknownObject",
                    "org.freedesktop.DBus.Error.UnknownMethod",
                ):
                    continue
                raise
            active_connections.append({
                "path": path,
                "connection": props.get("Connection", "/"),
                "uuid": props.get("Uuid", ""),
                "type": props.get("Type", ""),
                "devices": props.get("Devices", []),
                "state": props.get("State", 0),
                "default": props.get("Default", False),
                "default6": props.get("Default6", False),
            })

        profiles = []
        try:
            owned_path = self._call(
                NM_SETTINGS_PATH, NM_SETTINGS_IFACE, "GetConnectionByUuid", "s", (OWNED_UUID,)
            )[0]
            if owned_path:
                profile_settings = self._call(
                    owned_path, NM_PROFILE_IFACE, "GetSettings"
                )[0]
                profiles.append({"path": owned_path, "settings": profile_settings})
        except Exception as error:
            err_msg = str(error).lower()
            if "no connection with the uuid" in err_msg or "invalidconnection" in err_msg or "not found" in err_msg:
                profiles = []
            else:
                raise

        return {
            "networking_enabled": manager.get("NetworkingEnabled", False),
            "wireless_enabled": manager.get("WirelessEnabled"),
            "wireless_hardware_enabled": manager.get("WirelessHardwareEnabled", False),
            "can_modify": settings.get("CanModify", False),
            "permissions": permissions,
            "devices": devices,
            "active_connections": active_connections,
            "profiles": profiles,
        }

    @staticmethod
    def _variant(value, glib):
        if isinstance(value, bool):
            return glib.Variant("b", value)
        if isinstance(value, int):
            return glib.Variant("u", value)
        if isinstance(value, str):
            return glib.Variant("s", value)
        if isinstance(value, bytes):
            return glib.Variant("ay", list(value))
        if isinstance(value, (list, tuple)):
            if all(isinstance(item, str) for item in value):
                return glib.Variant("as", list(value))
            if all(isinstance(item, int) for item in value):
                return glib.Variant("au", list(value))
        raise HotspotError("Unsupported NetworkManager profile setting.")

    @classmethod
    def _profile_data(cls, settings, glib):
        return {
            name: {
                key: cls._variant(value, glib) for key, value in values.items()
            }
            for name, values in settings.items()
        }

    def add_profile(self, settings):
        profile_data = self._profile_data(settings, self.glib)
        result = self._call(
            NM_SETTINGS_PATH, NM_SETTINGS_IFACE, "AddConnection2",
            "a{sa{sv}}ua{sv}", (profile_data, 1, {})
        )
        return result[0]

    def update_profile(self, path, settings):
        profile_data = self._profile_data(settings, self.glib)
        self._call(path, NM_PROFILE_IFACE, "Update2", "a{sa{sv}}ua{sv}", (profile_data, 1, {}))

    def read_password(self, path):
        section = "802-11-wireless-security"
        secrets = self._call(path, NM_PROFILE_IFACE, "GetSecrets", "s", (section,))[0]
        return _setting(secrets, section).get("psk")

    def enable_wifi(self):
        # The original snapshot may have taken several synchronous calls.
        if self._properties(NM_PATH, NM_IFACE).get("WirelessEnabled") is not False:
            raise HotspotError("The Wi-Fi radio state changed. Try again.")
        self._set_wifi(True)

    def disable_wifi(self):
        # A connection may have appeared and disappeared between snapshots.
        # A busy signal queue is also a reason to leave the radio alone.
        for _ in range(64):
            if self.radio_changed:
                return False
            if not self.radio_changes.iteration(False):
                self._set_wifi(False)
                return True
        return False

    def _set_wifi(self, enabled):
        self._call(
            NM_PATH, DBUS_PROPERTIES_IFACE, "Set", "ssv",
            (NM_IFACE, "WirelessEnabled", self.glib.Variant("b", enabled)),
        )

    def activate(self, profile_path, device_path):
        try:
            return self._call(NM_PATH, NM_IFACE, "ActivateConnection", "ooo",
                              (profile_path, device_path, "/"))[0]
        except self.glib.Error as error:
            # A lost reply does not mean the daemon rejected the activation.
            remote = self.gio.DBusError.get_remote_error(error)
            if not remote or not remote.startswith(NM_SERVICE + "."):
                self.radio_changed = True
                raise HotspotError("Hotspot activation could not be confirmed.") from None
            raise

    def deactivate(self, active_path):
        self._call(NM_PATH, NM_IFACE, "DeactivateConnection", "o", (active_path,))


def _emit(result):
    sys.stdout.write(json.dumps(result, ensure_ascii=True, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def _main():
    try:
        import gi
        gi.require_version("Gio", "2.0")
        from gi.repository import Gio, GLib
        nm = GioNetworkManager.connect()
    except Exception:
        _emit({
            "ok": False,
            "error": "GIO D-Bus support or the NetworkManager system bus is unavailable.",
            "snapshot": HotspotManager._unavailable_snapshot(),
        })
        return 1

    manager = HotspotManager(nm)
    main_loop = GLib.MainLoop()
    input_buffer = bytearray()
    pending_refresh = [False]

    def emit_snapshot():
        pending_refresh[0] = False
        _emit(manager.handle({"op": "status"}))
        return GLib.SOURCE_REMOVE

    def on_nm_signal(_connection, _sender, object_path, signal_interface,
                     signal_name, parameters, _user_data):
        if signal_interface == DBUS_PROPERTIES_IFACE and signal_name == "PropertiesChanged":
            try:
                changed_interface, changed_properties, _invalidated = parameters.unpack()
            except Exception:
                return
            changed = set(changed_properties)
            if object_path == NM_PATH and changed_interface == NM_IFACE:
                relevant = {
                    "NetworkingEnabled", "WirelessEnabled", "WirelessHardwareEnabled",
                    "ActiveConnections", "Devices",
                }
            elif object_path == NM_SETTINGS_PATH and changed_interface == NM_SETTINGS_IFACE:
                relevant = {"CanModify", "Connections"}
            elif object_path.startswith(NM_PATH + "/Devices/") \
                    and changed_interface == NM_DEVICE_IFACE:
                relevant = {"State", "ActiveConnection", "Managed", "DeviceType"}
            elif object_path.startswith(NM_PATH + "/Devices/") \
                    and changed_interface == NM_WIFI_IFACE:
                relevant = {"Mode", "WirelessCapabilities"}
            elif object_path.startswith(NM_PATH + "/ActiveConnection/") \
                    and changed_interface == NM_ACTIVE_IFACE:
                relevant = {"State", "Default", "Default6", "Devices", "Uuid", "Type"}
            else:
                return
            if not changed.intersection(relevant):
                return
        if not pending_refresh[0]:
            pending_refresh[0] = True
            GLib.timeout_add(150, emit_snapshot)

    def on_input(_fd, condition):
        try:
            chunk = os.read(sys.stdin.fileno(), 4096)
        except BlockingIOError:
            return GLib.SOURCE_CONTINUE
        if not chunk:
            main_loop.quit()
            return GLib.SOURCE_REMOVE
        input_buffer.extend(chunk)
        if len(input_buffer) > 8192 and b"\n" not in input_buffer:
            input_buffer.clear()
            _emit({"ok": False, "error": "Hotspot request is too large."})
            return GLib.SOURCE_CONTINUE
        while b"\n" in input_buffer:
            line, _, remainder = input_buffer.partition(b"\n")
            input_buffer[:] = remainder
            if len(line) > 8192:
                _emit({"ok": False, "error": "Hotspot request is too large."})
                continue
            try:
                request = json.loads(line.decode("utf-8"))
                if not isinstance(request, dict):
                    raise ValueError
                if request.get("op") == "start":
                    try:
                        _emit(GioNetworkManager(nm.connection, Gio, GLib).start_request(request))
                    except GLib.Error:
                        _emit({"requestId": request.get("requestId"), "ok": False,
                               "error": "NetworkManager is unavailable.",
                               "snapshot": HotspotManager._unavailable_snapshot()})
                else:
                    _emit(manager.handle(request))
            except Exception:
                _emit({"ok": False, "error": "Invalid hotspot request."})
        return GLib.SOURCE_CONTINUE

    try:
        nm.connection.signal_subscribe(
            NM_SERVICE,
            DBUS_PROPERTIES_IFACE,
            "PropertiesChanged",
            None,
            None,
            Gio.DBusSignalFlags.NONE,
            on_nm_signal,
            None,
        )
        for interface, member, path in (
            (NM_PROFILE_IFACE, "Updated", None),
            (NM_PROFILE_IFACE, "Removed", None),
            (NM_SETTINGS_IFACE, "NewConnection", NM_SETTINGS_PATH),
            (NM_SETTINGS_IFACE, "ConnectionRemoved", NM_SETTINGS_PATH),
            (NM_IFACE, "CheckPermissions", NM_PATH),
            (NM_IFACE, "StateChanged", NM_PATH),
            (NM_IFACE, "DeviceAdded", NM_PATH),
            (NM_IFACE, "DeviceRemoved", NM_PATH),
            (NM_DEVICE_IFACE, "StateChanged", None),
            (NM_ACTIVE_IFACE, "StateChanged", None),
        ):
            nm.connection.signal_subscribe(
                NM_SERVICE,
                interface,
                member,
                path,
                None,
                Gio.DBusSignalFlags.NONE,
                on_nm_signal,
                None,
            )
        nm.connection.signal_subscribe(
            "org.freedesktop.DBus",
            "org.freedesktop.DBus",
            "NameOwnerChanged",
            "/org/freedesktop/DBus",
            NM_SERVICE,
            Gio.DBusSignalFlags.NONE,
            on_nm_signal,
            None,
        )
        os.set_blocking(sys.stdin.fileno(), False)
        GLib.io_add_watch(
            sys.stdin.fileno(), GLib.IO_IN | GLib.IO_HUP, on_input
        )
        emit_snapshot()
        main_loop.run()
    except Exception:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(_main())
