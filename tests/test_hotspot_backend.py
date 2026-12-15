import copy
import shutil
import json
import sys
from types import SimpleNamespace
import unittest
from pathlib import Path
from unittest import mock


SERVICE_DIR = (
    Path(__file__).resolve().parents[1]
    / "config"
    / "quickshell"
    / "rice-shell"
    / "services"
)
sys.path.insert(0, str(SERVICE_DIR))

import hotspot_backend


WIFI_DEVICE = "/org/freedesktop/NetworkManager/Devices/7"
CLIENT_ACTIVE = "/org/freedesktop/NetworkManager/ActiveConnection/4"
HOTSPOT_ACTIVE = "/org/freedesktop/NetworkManager/ActiveConnection/8"


class FakeNetworkManager:
    def __init__(self):
        self.state = {
            "networking_enabled": True,
            "wireless_enabled": True,
            "wireless_hardware_enabled": True,
            "permissions": {
                "network-control": "yes",
                "settings.modify.system": "yes",
                "wifi.share.protected": "yes",
            },
            "devices": [
                {
                    "path": WIFI_DEVICE,
                    "interface": "wlan0",
                    "device_type": 2,
                    "managed": True,
                    "state": 100,
                    "mode": 2,
                    "capabilities": 0x68,
                    "active_connection": CLIENT_ACTIVE,
                }
            ],
            "active_connections": [
                {
                    "path": CLIENT_ACTIVE,
                    "uuid": "existing-client-profile",
                    "type": "802-11-wireless",
                    "devices": [WIFI_DEVICE],
                    "state": 2,
                    "default": True,
                    "default6": False,
                }
            ],
            "profiles": [
                {
                    "path": "/org/freedesktop/NetworkManager/Settings/4",
                    "settings": {
                        "connection": {
                            "uuid": "existing-client-profile",
                            "id": "Home Wi-Fi",
                            "type": "802-11-wireless",
                        }
                    },
                }
            ],
        }
        self.add_calls = []
        self.update_calls = []
        self.activate_calls = []
        self.deactivate_calls = []

    def snapshot(self):
        return copy.deepcopy(self.state)

    def add_profile(self, settings):
        self.add_calls.append(copy.deepcopy(settings))
        path = "/org/freedesktop/NetworkManager/Settings/42"
        self.state["profiles"].append({"path": path, "settings": copy.deepcopy(settings)})
        return path

    def update_profile(self, path, settings):
        self.update_calls.append((path, copy.deepcopy(settings)))
        for profile in self.state["profiles"]:
            if profile["path"] == path:
                profile["settings"] = copy.deepcopy(settings)
                return
        raise AssertionError("attempted to update an unknown profile")

    def activate(self, profile_path, device_path):
        self.activate_calls.append((profile_path, device_path))
        profile = next(p for p in self.state["profiles"] if p["path"] == profile_path)
        self.state["active_connections"] = [
            active
            for active in self.state["active_connections"]
            if device_path not in active["devices"]
        ]
        self.state["active_connections"].append(
            {
                "path": HOTSPOT_ACTIVE,
                "uuid": profile["settings"]["connection"]["uuid"],
                "type": "802-11-wireless",
                "devices": [device_path],
                "state": 2,
                "default": False,
                "default6": False,
            }
        )
        device = next(d for d in self.state["devices"] if d["path"] == device_path)
        device["active_connection"] = HOTSPOT_ACTIVE
        device["mode"] = hotspot_backend.WIFI_MODE_AP
        return HOTSPOT_ACTIVE

    def deactivate(self, active_path):
        self.deactivate_calls.append(active_path)
        self.state["active_connections"] = [
            active for active in self.state["active_connections"]
            if active["path"] != active_path
        ]


class HotspotBackendTests(unittest.TestCase):
    def setUp(self):
        self.nm = FakeNetworkManager()
        self.manager = hotspot_backend.HotspotManager(self.nm)

    def configure(self, ssid="Rice Test", password="safe-test-passphrase"):
        return self.manager.handle(
            {"op": "configure", "ssid": ssid, "password": password}
        )

    def test_ssid_limit_uses_encoded_byte_length(self):
        valid = "é" * 16
        too_long = "é" * 17
        hotspot_backend.validate_configuration(valid, "12345678")
        with self.assertRaises(hotspot_backend.HotspotError):
            hotspot_backend.validate_configuration(too_long, "12345678")

    def test_profile_uses_exact_uuid_wpa2_rsn_shared_ipv4_and_no_autoconnect(self):
        response = self.configure()
        self.assertTrue(response["ok"])
        profile = self.nm.add_calls[0]
        security = profile["802-11-wireless-security"]
        self.assertEqual(profile["connection"]["uuid"], hotspot_backend.OWNED_UUID)
        self.assertFalse(profile["connection"]["autoconnect"])
        self.assertEqual(profile["802-11-wireless"]["mode"], "ap")
        self.assertEqual(security["key-mgmt"], "wpa-psk")
        self.assertEqual(security["proto"], ["rsn"])
        self.assertEqual(profile["ipv4"]["method"], "shared")

    def test_start_waits_for_confirmation_before_displacing_wifi_client(self):
        self.configure()
        first = self.manager.handle({"op": "start"})
        self.assertTrue(first["confirmationRequired"])
        self.assertEqual(self.nm.activate_calls, [])

        started = self.manager.handle(
            {"op": "start", "confirmationToken": first["confirmationToken"]}
        )
        self.assertTrue(started["ok"])
        self.assertTrue(started["snapshot"]["active"])
        self.assertEqual(len(self.nm.activate_calls), 1)

    def test_changed_wifi_client_requires_a_new_confirmation(self):
        self.configure()
        first = self.manager.handle({"op": "start"})
        client = self.nm.state["active_connections"][0]
        client["path"] = "/org/freedesktop/NetworkManager/ActiveConnection/replaced"
        client["uuid"] = "a-different-client-profile"

        second = self.manager.handle(
            {"op": "start", "confirmationToken": first["confirmationToken"]}
        )
        self.assertTrue(second["confirmationRequired"])
        self.assertNotEqual(first["confirmationToken"], second["confirmationToken"])
        self.assertEqual(self.nm.activate_calls, [])

    def test_foreign_ap_mode_adapter_is_not_selected(self):
        self.configure()
        self.nm.state["devices"][0]["mode"] = hotspot_backend.WIFI_MODE_AP
        self.nm.state["active_connections"][0]["uuid"] = "foreign-hotspot-profile"
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertFalse(status["available"])
        self.assertFalse(status["canStart"])

    def test_profile_valid_when_networkmanager_omits_default_psk_flags(self):
        self.configure()
        owned_profile = next(
            p for p in self.nm.state["profiles"]
            if p["settings"]["connection"]["uuid"] == hotspot_backend.OWNED_UUID
        )
        # NetworkManager GetSettings often omits psk-flags when default 0
        del owned_profile["settings"]["802-11-wireless-security"]["psk-flags"]
        self.assertTrue(hotspot_backend._profile_is_valid(owned_profile["settings"]))
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["profileConfigured"])

    def test_stop_deactivates_only_owned_active_connection_and_keeps_profiles(self):
        self.configure()
        owned_profile_path = next(
            profile["path"] for profile in self.nm.state["profiles"]
            if profile["settings"]["connection"]["uuid"] == hotspot_backend.OWNED_UUID
        )
        self.nm.state["active_connections"].append(
            {
                "path": HOTSPOT_ACTIVE,
                "uuid": hotspot_backend.OWNED_UUID,
                "type": "802-11-wireless",
                "devices": [WIFI_DEVICE],
                "state": 2,
                "default": False,
                "default6": False,
            }
        )
        self.nm.state["active_connections"].append(
            {
                "path": "/org/freedesktop/NetworkManager/ActiveConnection/foreign",
                "uuid": "foreign-profile",
                "type": "802-11-wireless",
                "devices": ["/org/freedesktop/NetworkManager/Devices/9"],
                "state": 2,
                "default": False,
                "default6": False,
            }
        )

        stopped = self.manager.handle({"op": "stop"})
        self.assertTrue(stopped["ok"])
        self.assertEqual(self.nm.deactivate_calls, [HOTSPOT_ACTIVE])
        self.assertEqual(len(self.nm.state["profiles"]), 2)
        self.assertIn(owned_profile_path, [p["path"] for p in self.nm.state["profiles"]])

    def test_owned_connection_is_not_reported_verified_until_device_is_in_ap_mode(self):
        self.configure()
        self.nm.state["active_connections"].append(
            {
                "path": HOTSPOT_ACTIVE,
                "uuid": hotspot_backend.OWNED_UUID,
                "type": "802-11-wireless",
                "devices": [WIFI_DEVICE],
                "state": 2,
                "default": False,
                "default6": False,
            }
        )
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["active"])
        self.assertFalse(status["verifiedActive"])
        self.assertEqual(status["tileStatus"], "Active profile needs review")

    def test_wrong_profile_attributes_at_owned_uuid_are_not_rewritten(self):
        self.nm.state["profiles"].append(
            {
                "path": "/org/freedesktop/NetworkManager/Settings/foreign",
                "settings": {
                    "connection": {
                        "uuid": hotspot_backend.OWNED_UUID,
                        "id": "User profile",
                        "type": "802-11-wireless",
                    },
                    "802-11-wireless": {"mode": "infrastructure"},
                    "ipv4": {"method": "auto"},
                },
            }
        )
        response = self.configure()
        self.assertFalse(response["ok"])
        self.assertEqual(self.nm.update_calls, [])
        self.assertEqual(self.nm.add_calls, [])

    def test_duplicate_owned_uuid_profiles_fail_closed(self):
        self.configure()
        owned = next(
            profile for profile in self.nm.state["profiles"]
            if profile["settings"]["connection"]["uuid"] == hotspot_backend.OWNED_UUID
        )
        duplicate = copy.deepcopy(owned)
        duplicate["path"] = "/org/freedesktop/NetworkManager/Settings/duplicate"
        self.nm.state["profiles"].append(duplicate)
        add_count = len(self.nm.add_calls)

        result = self.configure(ssid="Changed name", password="another-safe-pass")
        self.assertFalse(result["ok"])
        self.assertEqual(len(self.nm.add_calls), add_count)
        self.assertEqual(self.nm.update_calls, [])

    def test_foreign_profile_name_does_not_establish_ownership(self):
        foreign = {
            "path": "/org/freedesktop/NetworkManager/Settings/foreign-hotspot",
            "settings": {
                "connection": {
                    "uuid": "foreign-hotspot-uuid",
                    "id": "Rice Shell Hotspot",
                    "type": "802-11-wireless",
                }
            },
        }
        self.nm.state["profiles"].append(copy.deepcopy(foreign))
        response = self.configure()
        self.assertTrue(response["ok"])
        self.assertEqual(self.nm.update_calls, [])
        preserved = next(
            profile for profile in self.nm.state["profiles"]
            if profile["path"] == foreign["path"]
        )
        self.assertEqual(preserved, foreign)

    def test_missing_bound_adapter_does_not_activate_on_another_adapter(self):
        self.configure()
        self.nm.state["devices"][0]["managed"] = False
        self.nm.state["devices"].append(
            {
                "path": "/org/freedesktop/NetworkManager/Devices/8",
                "interface": "wlan1",
                "device_type": 2,
                "managed": True,
                "state": 30,
                "mode": 1,
                "capabilities": 0x68,
                "active_connection": "/",
            }
        )

        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertEqual(status["deviceName"], "wlan1")
        self.assertFalse(status["canStart"])
        self.manager.handle({"op": "start"})
        self.assertEqual(self.nm.activate_calls, [])

    def test_start_is_unavailable_without_default_upstream(self):
        self.configure()
        self.nm.state["active_connections"] = []
        status = self.manager.handle({"op": "status"})
        self.assertFalse(status["snapshot"]["canStart"])
        result = self.manager.handle({"op": "start"})
        self.assertFalse(result["ok"])
        self.assertEqual(self.nm.activate_calls, [])

    def test_wifi_radio_off_is_never_enabled_by_hotspot_start(self):
        self.configure()
        self.nm.state["wireless_enabled"] = False
        result = self.manager.handle({"op": "start"})
        self.assertFalse(result["ok"])
        self.assertFalse(result["snapshot"]["canStart"])
        self.assertFalse(self.nm.state["wireless_enabled"])
        self.assertEqual(self.nm.activate_calls, [])

    def prepare_disabled_radio(self):
        self.configure()
        self.nm.state["wireless_enabled"] = False
        self.nm.state["permissions"]["enable-disable-wifi"] = "yes"
        self.nm.state["active_connections"].append({"path": "/ethernet", "uuid": "wired", "type": "802-3-ethernet", "devices": ["/eth"], "state": 2, "default": True})
        self.nm.state["active_connections"] = [item for item in self.nm.state["active_connections"] if item["path"] != CLIENT_ACTIVE]
        self.nm.state["devices"][0].update(state=30, active_connection="/")
        def disable_wifi():
            self.nm.state["wireless_enabled"] = False
            return True
        self.nm.disable_wifi = mock.Mock(side_effect=disable_wifi)
        self.nm.enable_wifi = mock.Mock(side_effect=lambda: self.nm.state.update(wireless_enabled=True))
        first = self.manager.handle({"op": "start"})
        self.assertTrue(first["confirmationRequired"])
        self.assertEqual(first["confirmationReason"], "enable-radio")
        self.nm.enable_wifi.assert_not_called()
        return first["confirmationToken"]

    def test_radio_enable_requires_confirmation_and_failed_start_reports_wifi(self):
        token = self.prepare_disabled_radio()
        self.nm.activate = mock.Mock(side_effect=RuntimeError("failed"))
        second = self.manager.handle({"op": "start", "confirmationToken": token})
        self.assertFalse(second["ok"])
        self.assertTrue(second["wifiEnabledByAttempt"])
        self.assertTrue(second["snapshot"]["wifiIdle"])
        self.assertIn("Wi-Fi may remain enabled", second["error"])
        self.nm.enable_wifi.assert_called_once()
        self.assertTrue(self.nm.state["wireless_enabled"])

    def test_radio_consent_does_not_follow_replaced_adapter(self):
        token = self.prepare_disabled_radio()
        self.nm.state["devices"][0]["path"] = "/replacement"
        result = self.manager.handle({"op": "start", "confirmationToken": token})
        self.assertEqual(result["confirmationReason"], "enable-radio")
        self.assertNotEqual(result["confirmationToken"], token)
        self.nm.enable_wifi.assert_not_called()

    def test_radio_readiness_timeout_preserves_user_choice(self):
        token = self.prepare_disabled_radio()
        self.nm.state["devices"][0]["state"] = 20
        self.nm.disable_wifi = mock.Mock()
        with mock.patch("time.monotonic", side_effect=[0, 5]):
            result = self.manager.handle({"op": "start", "confirmationToken": token})
        self.assertIn("did not become ready", result["error"])
        self.assertTrue(result["wifiEnabledByAttempt"])
        self.assertFalse(result["snapshot"]["wifiIdle"])
        self.nm.disable_wifi.assert_not_called()
        self.assertEqual(self.nm.activate_calls, [])

    def test_activation_failure_preserves_connecting_client_on_another_adapter(self):
        token = self.prepare_disabled_radio()
        self.nm.disable_wifi = mock.Mock()

        def other_client(*_):
            self.nm.state["active_connections"].append({
                "path": "/client", "uuid": "foreign", "type": "802-11-wireless",
                "devices": ["/other"], "state": 1,
            })
            raise RuntimeError("activation failed")

        self.nm.activate = other_client
        result = self.manager.handle({"op": "start", "confirmationToken": token})
        self.assertFalse(result["ok"])
        self.assertFalse(result["snapshot"]["wifiIdle"])
        self.nm.disable_wifi.assert_not_called()
        self.assertEqual(self.nm.deactivate_calls, [])

    def start_with_recovery(self, token):
        return self.manager.handle({"op": "start", "confirmationToken": token,
                                    "restoreWifiOnFailure": True})

    def test_confirmed_wifi_rollback_after_activation_failure(self):
        token = self.prepare_disabled_radio()
        self.nm.activate = mock.Mock(side_effect=RuntimeError("activation rejected"))
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertIn("activation failed", result["error"])
        self.assertTrue(result["wifiRestored"])
        self.assertFalse(result["snapshot"]["wifiEnabled"])
        self.assertFalse(result.get("wifiEnabledByAttempt"))
        self.assertNotIn("may remain enabled", result["error"])
        self.nm.disable_wifi.assert_called_once_with()

    def test_confirmed_wifi_rollback_after_readiness_timeout(self):
        token = self.prepare_disabled_radio()
        self.nm.state["devices"][0]["state"] = 20
        with mock.patch("time.monotonic", side_effect=[0, 5, 5]):
            result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertIn("did not become ready", result["error"])
        self.assertTrue(result["wifiRestored"])
        self.assertFalse(self.nm.state["wireless_enabled"])
        self.nm.disable_wifi.assert_called_once_with()
        self.assertEqual(self.nm.activate_calls, [])

    def test_ambiguous_enable_failure_does_not_claim_or_disable_radio(self):
        token = self.prepare_disabled_radio()
        def failed():
            self.nm.state.update(wireless_enabled=True)
            raise RuntimeError("no receipt")
        self.nm.enable_wifi.side_effect = failed
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertIn("Wi-Fi may remain enabled", result["error"])
        self.assertNotIn("no receipt", result["error"])
        self.assertTrue(result["snapshot"]["wifiEnabled"])
        self.assertFalse(result.get("wifiEnabledByAttempt"))
        self.assertTrue(self.nm.state["wireless_enabled"])
        self.nm.disable_wifi.assert_not_called()

    def test_radio_write_requires_explicit_off_before_enable(self):
        adapter = hotspot_backend.GioNetworkManager(None, None, None)
        adapter._set_wifi = mock.Mock()
        for props in ({}, {"WirelessEnabled": True}, {"WirelessEnabled": 0}):
            adapter._properties = mock.Mock(return_value=props)
            with self.assertRaises(hotspot_backend.HotspotError):
                adapter.enable_wifi()
        adapter._set_wifi.assert_not_called()

    def test_unknown_radio_state_prevents_start(self):
        token = self.prepare_disabled_radio()
        del self.nm.state["wireless_enabled"]
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertNotIn("wifiEnabled", result["snapshot"])
        self.nm.enable_wifi.assert_not_called()

    def test_restore_requires_both_write_and_explicit_readback(self):
        for sent in (True, False):
            with self.subTest(sent=sent):
                self.setUp()
                token = self.prepare_disabled_radio()
                self.nm.activate = mock.Mock(side_effect=RuntimeError())
                def disable():
                    if sent:
                        del self.nm.state["wireless_enabled"]
                    else:
                        self.nm.state["wireless_enabled"] = False
                    return sent
                self.nm.disable_wifi.side_effect = disable
                result = self.start_with_recovery(token)
                self.nm.disable_wifi.assert_called_once_with()
                self.assertFalse(result.get("wifiRestored"))

    def test_another_hotspot_after_enable_is_not_ours(self):
        token = self.prepare_disabled_radio()
        def enable():
            self.nm.state["wireless_enabled"] = True
            self.nm.state["active_connections"].append({
                "uuid": hotspot_backend.OWNED_UUID, "path": "/other",
                "devices": [WIFI_DEVICE], "state": 1, "type": "802-11-wireless",
            })
        self.nm.enable_wifi.side_effect = enable
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertTrue(result["snapshot"]["active"])
        self.assertEqual(self.nm.activate_calls + self.nm.deactivate_calls, [])
        self.nm.disable_wifi.assert_not_called()

    def test_incomplete_connection_snapshot_blocks_start_and_client_restore(self):
        self.prepare_disabled_radio()
        self.nm.state["wireless_enabled"] = True
        for state, active in ((40, "/"), (30, "/new")):
            self.nm.state["devices"][0].update(state=state, active_connection=active)
            result = self.manager.handle({"op": "start"})
            self.assertFalse(result["ok"])
            self.manager._rollback_partial_start(WIFI_DEVICE, "/old", HOTSPOT_ACTIVE)
            self.assertEqual(self.nm.activate_calls, [])

    def test_confirmed_wifi_rollback_does_not_follow_replaced_device(self):
        token = self.prepare_disabled_radio()
        def replace():
            self.nm.state.update(wireless_enabled=True)
            self.nm.state["devices"][0]["path"] = "/replacement"
        self.nm.enable_wifi.side_effect = replace
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertEqual(self.nm.activate_calls, [])
        self.nm.disable_wifi.assert_not_called()

    def test_concurrent_activation_with_same_uuid_is_not_ours(self):
        token = self.prepare_disabled_radio()
        activate = self.nm.activate
        def concurrent(*args):
            activate(*args)
            raise RuntimeError("connection already active")
        self.nm.activate = concurrent
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertTrue(result["snapshot"]["verifiedActive"])
        self.assertEqual(self.nm.deactivate_calls, [])
        self.nm.disable_wifi.assert_not_called()

    def test_active_path_replaced_during_verification_is_never_deactivated(self):
        token = self.prepare_disabled_radio()
        activate = self.nm.activate
        def replacement(*args):
            activate(*args)
            return "/previous"
        self.nm.activate = replacement
        result = self.start_with_recovery(token)
        self.assertFalse(result["ok"])
        self.assertEqual(self.nm.deactivate_calls, [])
        self.nm.disable_wifi.assert_not_called()

    def test_radio_rollback_requires_fresh_unchanged_idle_inventory(self):
        def changed(kind):
            state = self.nm.state
            device = state["devices"][0]
            if kind == "joining":
                state["active_connections"].append({"type": "802-11-wireless", "devices": ["/other"], "state": 1})
            elif kind == "lost-permission":
                state["permissions"]["enable-disable-wifi"] = "no"
            elif kind == "hotplug":
                state["devices"].append(dict(device, path="/other", interface="wlan1"))
            elif kind == "user-disabled":
                state["wireless_enabled"] = False
            elif kind == "foreign":
                device.update(active_connection="/other")
            elif kind == "unmanaged":
                device.update(managed=False)
            else:
                device.update(state=kind)
            raise RuntimeError("rejected")

        for kind in ("joining", "lost-permission", "hotplug", "user-disabled", "foreign", "unmanaged", 0, 40, 100, 110):
            with self.subTest(kind=kind):
                self.setUp()
                token = self.prepare_disabled_radio()
                self.nm.activate = lambda *_: changed(kind)
                self.assertFalse(self.start_with_recovery(token)["ok"])
                self.nm.disable_wifi.assert_not_called()

    def test_recovery_requires_true_and_off_readback(self):
        for choice in (True, "true", 1, False, None):
            with self.subTest(choice=choice):
                self.setUp()
                token = self.prepare_disabled_radio()
                self.nm.activate = mock.Mock(side_effect=RuntimeError("failure"))
                self.nm.disable_wifi = mock.Mock()
                result = self.manager.handle({"op": "start", "confirmationToken": token,
                                              "restoreWifiOnFailure": choice})
                self.assertEqual(self.nm.disable_wifi.call_count, int(choice is True))
                self.assertFalse(result.get("wifiRestored"))
                self.assertTrue(result["wifiEnabledByAttempt"])
                self.assertTrue(result["snapshot"]["wifiEnabled"])
                self.assertIn("may remain enabled", result["error"])

    def test_successful_start_never_reverts_wifi(self):
        token = self.prepare_disabled_radio()
        self.assertTrue(self.start_with_recovery(token)["ok"])
        self.assertTrue(self.nm.state["wireless_enabled"])
        self.nm.disable_wifi.assert_not_called()

    def test_network_control_permission_is_required_to_start(self):
        self.configure()
        self.nm.state["permissions"]["network-control"] = "no"
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertFalse(status["canStart"])
        self.manager.handle({"op": "start"})
        self.assertEqual(self.nm.activate_calls, [])

    def test_missing_secure_ap_capability_prevents_profile_creation(self):
        self.nm.state["devices"][0]["capabilities"] = 0x48
        status = self.manager.handle({"op": "status"})["snapshot"]
        result = self.configure()
        self.assertFalse(status["available"])
        self.assertFalse(result["ok"])
        self.assertEqual(self.nm.add_calls, [])

    def test_ipv6_only_default_does_not_satisfy_shared_ipv4_upstream(self):
        self.configure()
        self.nm.state["active_connections"][0]["default"] = False
        self.nm.state["active_connections"][0]["default6"] = True
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertFalse(status["canStart"])

    def test_existing_profile_can_start_without_profile_edit_permission(self):
        self.configure()
        self.nm.state["permissions"]["settings.modify.system"] = "no"
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertFalse(status["canConfigure"])
        self.assertTrue(status["canStart"])

    def test_password_is_not_returned_in_backend_response(self):
        password = "sensitive-local-only"
        response = self.manager.handle(
            {"op": "configure", "ssid": "Rice Test", "password": password}
        )
        self.assertNotIn(password, json.dumps(response))

    def test_profile_is_marshaled_as_networkmanager_dbus_settings_without_bus_access(self):
        try:
            import gi
            gi.require_version("GLib", "2.0")
            from gi.repository import GLib
        except Exception:
            self.skipTest("PyGObject is unavailable")

        password = "variant-test-pass"
        settings = hotspot_backend.build_profile_settings("Rice Test", password, "wlan0")
        profile_data = hotspot_backend.GioNetworkManager._profile_data(settings, GLib)
        variant = GLib.Variant("a{sa{sv}}", profile_data)
        unpacked = variant.unpack()
        call_args = GLib.Variant(
            "(a{sa{sv}}ua{sv})",
            (profile_data, 1, {}),
        )
        self.assertEqual(variant.get_type_string(), "a{sa{sv}}")
        self.assertEqual(call_args.get_type_string(), "(a{sa{sv}}ua{sv})")
        self.assertEqual(bytes(unpacked["802-11-wireless"]["ssid"]), b"Rice Test")
        self.assertEqual(unpacked["802-11-wireless-security"]["psk"], password)
        wrapped = GLib.Variant("(a{sv})", ({"bytes": GLib.Variant("ay", [1, 2]), "flag": GLib.Variant("b", True)},))
        self.assertEqual(wrapped.unpack(), ({"bytes": [1, 2], "flag": True},))
        signal = GLib.Variant("(sa{sv}as)", ("org.example.Interface", {"Enabled": GLib.Variant("b", True)}, ["Old"]))
        self.assertEqual(signal.unpack(), ("org.example.Interface", {"Enabled": True}, ["Old"]))

    def test_profile_valid_without_deprecated_wireless_security_property(self):
        settings = hotspot_backend.build_profile_settings("Rice Test", "safe-test-pass", "wlan0")
        del settings["802-11-wireless"]["security"]
        self.assertTrue(hotspot_backend._profile_is_valid(settings))
        settings["802-11-wireless"]["security"] = "802-11-wireless-security"
        self.assertTrue(hotspot_backend._profile_is_valid(settings))
        settings["802-11-wireless"]["security"] = "wep"
        self.assertFalse(hotspot_backend._profile_is_valid(settings))

    def test_configure_rejects_invalid_normalized_profile(self):
        def corrupted_add_profile(settings):
            corrupted = copy.deepcopy(settings)
            corrupted["ipv4"]["method"] = "auto"
            path = "/org/freedesktop/NetworkManager/Settings/42"
            self.nm.state["profiles"].append({"path": path, "settings": corrupted})
            return path
        self.nm.add_profile = corrupted_add_profile
        response = self.configure()
        self.assertFalse(response["ok"])
        self.assertIn("NetworkManager did not accept the profile settings", response["error"])

    def test_start_with_ethernet_upstream(self):
        self.configure()
        eth_device = "/org/freedesktop/NetworkManager/Devices/1"
        eth_active = "/org/freedesktop/NetworkManager/ActiveConnection/1"
        self.nm.state["devices"].append({
            "path": eth_device,
            "interface": "eno1",
            "device_type": 1,
            "managed": True,
            "state": 100,
            "mode": 0,
            "capabilities": 0,
            "active_connection": eth_active,
        })
        self.nm.state["active_connections"].append({
            "path": eth_active,
            "uuid": "ethernet-uuid",
            "type": "802-3-ethernet",
            "devices": [eth_device],
            "state": 2,
            "default": True,
            "default6": False,
        })
        self.nm.state["devices"][0].update(state=30, active_connection="/")
        self.nm.state["active_connections"] = [
            conn for conn in self.nm.state["active_connections"]
            if conn["path"] == eth_active
        ]
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["canStart"])
        self.assertTrue(status["upstreamAvailable"])
        self.assertEqual(status["tileStatus"], "Ready")
        self.assertFalse(status["clientConflict"])

        started = self.manager.handle({"op": "start"})
        self.assertTrue(started["ok"])
        self.assertTrue(started["snapshot"]["active"])
        self.assertTrue(started["snapshot"]["upstreamAvailable"])

    def test_start_with_independent_wifi_upstream(self):
        self.configure()
        wlan1_device = "/org/freedesktop/NetworkManager/Devices/9"
        wlan1_active = "/org/freedesktop/NetworkManager/ActiveConnection/9"
        self.nm.state["devices"].append({
            "path": wlan1_device,
            "interface": "wlan1",
            "device_type": 2,
            "managed": True,
            "state": 100,
            "mode": 2,
            "capabilities": 0x68,
            "active_connection": wlan1_active,
        })
        self.nm.state["active_connections"].append({
            "path": wlan1_active,
            "uuid": "wlan1-client-uuid",
            "type": "802-11-wireless",
            "devices": [wlan1_device],
            "state": 2,
            "default": True,
            "default6": False,
        })
        self.nm.state["devices"][0].update(state=30, active_connection="/")
        self.nm.state["active_connections"] = [
            conn for conn in self.nm.state["active_connections"]
            if conn["path"] == wlan1_active
        ]
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["canStart"])
        self.assertTrue(status["upstreamAvailable"])
        self.assertEqual(status["tileStatus"], "Ready")

        started = self.manager.handle({"op": "start"})
        self.assertTrue(started["ok"])
        self.assertTrue(started["snapshot"]["active"])
        self.assertTrue(started["snapshot"]["upstreamAvailable"])

    def test_single_adapter_upstream_conflict(self):
        self.configure()
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["canStart"])
        self.assertFalse(status["upstreamAvailable"])
        self.assertEqual(status["tileStatus"], "Local AP only")
        self.assertTrue(status["clientConflict"])
        self.assertIn("will disconnect", status["upstreamStatus"])

        first = self.manager.handle({"op": "start"})
        self.assertTrue(first["confirmationRequired"])
        self.assertIn("confirmationToken", first)

    def test_upstream_removed_after_activation(self):
        self.test_start_with_ethernet_upstream()
        self.nm.state["active_connections"] = [
            conn for conn in self.nm.state["active_connections"]
            if conn["type"] != "802-3-ethernet"
        ]
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertTrue(status["active"])
        self.assertTrue(status["verifiedActive"])
        self.assertFalse(status["upstreamAvailable"])
        self.assertIn("No active upstream route", status["upstreamStatus"])

    def test_start_uses_consistent_snapshot(self):
        self.configure()
        state = self.nm.snapshot()
        status = self.manager.snapshot(state)
        self.assertIsNotNone(status)
        self.assertEqual(status["state"], "off")

    def test_adapter_removed_during_start(self):
        self.configure()
        first = self.manager.handle({"op": "start"})
        token = first["confirmationToken"]
        self.nm.state["devices"] = []
        result = self.manager.handle({"op": "start", "confirmationToken": token})
        self.assertFalse(result["ok"])
        self.assertIn("Hotspot was not started", result["error"])

    def test_protected_sharing_permission_denied(self):
        self.configure()
        self.nm.state["permissions"]["wifi.share.protected"] = "no"
        status = self.manager.handle({"op": "status"})["snapshot"]
        self.assertFalse(status["canStart"])
        self.assertEqual(status["tileStatus"], "Permission required")
        result = self.manager.handle({"op": "start"})
        self.assertFalse(result["ok"])
        self.assertIn("Permission required", result["error"])

    def test_activation_timeout_rolls_back_only_owned_connection(self):
        self.configure()
        first = self.manager.handle({"op": "start"})
        token = first["confirmationToken"]

        def slow_activate(profile_path, device_path):
            self.nm.activate_calls.append((profile_path, device_path))
            self.nm.state["active_connections"].append({
                "path": HOTSPOT_ACTIVE,
                "uuid": hotspot_backend.OWNED_UUID,
                "type": "802-11-wireless",
                "devices": [device_path],
                "state": 1,
                "default": False,
                "default6": False,
            })
            return HOTSPOT_ACTIVE

        self.nm.activate = slow_activate
        current_time = [0.0]
        def mock_monotonic():
            t = current_time[0]
            current_time[0] += 6.0
            return t

        with mock.patch("time.monotonic", side_effect=mock_monotonic), mock.patch("time.sleep"):
            result = self.manager.handle({"op": "start", "confirmationToken": token})

        self.assertFalse(result["ok"])
        self.assertIn("did not confirm the hotspot became active", result["error"])
        self.assertIn(HOTSPOT_ACTIVE, self.nm.deactivate_calls)

    def test_rollback_does_not_replace_new_client_connection(self):
        self.configure()
        client_connection_path = "/org/freedesktop/NetworkManager/Settings/4"
        self.nm.state["active_connections"] = [
            {
                "path": "/org/freedesktop/NetworkManager/ActiveConnection/new-client",
                "uuid": "new-client-uuid",
                "type": "802-11-wireless",
                "devices": [WIFI_DEVICE],
                "state": 2,
                "default": True,
                "default6": False,
            }
        ]
        self.manager._rollback_partial_start(WIFI_DEVICE, client_connection_path, HOTSPOT_ACTIVE)
        self.assertEqual(self.nm.activate_calls, [])

    def test_stop_is_idempotent(self):
        self.configure()
        result = self.manager.handle({"op": "stop"})
        self.assertTrue(result["ok"])
        self.assertFalse(result["snapshot"]["active"])
        self.assertEqual(self.nm.deactivate_calls, [])

        self.test_start_with_ethernet_upstream()
        result2 = self.manager.handle({"op": "stop"})
        self.assertTrue(result2["ok"])
        self.assertFalse(result2["snapshot"]["active"])
        self.assertIn(HOTSPOT_ACTIVE, self.nm.deactivate_calls)

        result3 = self.manager.handle({"op": "stop"})
        self.assertTrue(result3["ok"])

    def test_owned_profile_lookup_does_not_read_unrelated_profiles(self):
        calls = []
        class MockGioManager:
            def _call(self, path, iface, method, sig=None, args=None):
                calls.append((path, iface, method, args))
                if method == "GetConnectionByUuid":
                    return ("/org/freedesktop/NetworkManager/Settings/42",)
                if method == "GetSettings":
                    return ({
                        "connection": {"uuid": hotspot_backend.OWNED_UUID, "id": "Rice Shell Hotspot", "type": "802-11-wireless", "interface-name": "wlan0"},
                        "802-11-wireless": {"mode": "ap", "ssid": [82, 105, 99, 101]},
                        "802-11-wireless-security": {"key-mgmt": "wpa-psk", "proto": ["rsn"], "pairwise": ["ccmp"], "group": ["ccmp"]},
                        "ipv4": {"method": "shared"},
                    },)
                return ({},)
            def _properties(self, path, iface):
                return {}

        gio_nm = hotspot_backend.GioNetworkManager.__new__(hotspot_backend.GioNetworkManager)
        gio_nm._call = MockGioManager()._call
        gio_nm._properties = MockGioManager()._properties
        res = gio_nm.snapshot()
        self.assertEqual(len(res["profiles"]), 1)
        self.assertEqual(res["profiles"][0]["path"], "/org/freedesktop/NetworkManager/Settings/42")
        uuid_calls = [c for c in calls if c[2] == "GetConnectionByUuid"]
        self.assertEqual(len(uuid_calls), 1)
        self.assertEqual(uuid_calls[0][3], (hotspot_backend.OWNED_UUID,))

    def test_uncertain_activation_and_owner_loss_veto_radio_rollback(self):
        class BusError(Exception):
            pass

        for remote in (None, "org.freedesktop.DBus.Error.NoReply"):
            with self.subTest(remote=remote):
                gio = SimpleNamespace(DBusError=SimpleNamespace(get_remote_error=lambda _: remote))
                nm = hotspot_backend.GioNetworkManager(None, gio, SimpleNamespace(Error=BusError))
                nm._call = mock.Mock(side_effect=BusError("private payload"))
                nm.radio_changed = False
                with self.assertRaisesRegex(hotspot_backend.HotspotError, "could not be confirmed"):
                    nm.activate("/profile", WIFI_DEVICE)
                self.assertFalse(nm.disable_wifi())
                nm._call.assert_called_once()
        nm.radio_changed = False
        nm._radio_change(None, None, None, None, "NameOwnerChanged", None, None)
        self.assertFalse(nm.disable_wifi())
        nm._call.assert_called_once()

    def test_dbus_lookup_error_is_not_treated_as_missing_profile(self):
        class MockFailingGioManager:
            def _call(self, path, iface, method, sig=None, args=None):
                if method == "GetConnectionByUuid":
                    raise Exception("GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: Permission denied")
                return ({},)
            def _properties(self, path, iface):
                return {}

        gio_nm = hotspot_backend.GioNetworkManager.__new__(hotspot_backend.GioNetworkManager)
        gio_nm._call = MockFailingGioManager()._call
        gio_nm._properties = MockFailingGioManager()._properties
        with self.assertRaises(Exception) as ctx:
            gio_nm.snapshot()
        self.assertIn("AccessDenied", str(ctx.exception))

    def test_disappearing_connection_does_not_abort_hotspot_verification(self):
        class BusError(Exception):
            pass

        stale_path = "/org/freedesktop/NetworkManager/ActiveConnection/old"
        ethernet_path = "/org/freedesktop/NetworkManager/ActiveConnection/ethernet"
        profile_path = "/org/freedesktop/NetworkManager/Settings/42"
        properties = {
            hotspot_backend.NM_PATH: {
                "NetworkingEnabled": True, "WirelessEnabled": True,
                "WirelessHardwareEnabled": True, "Devices": [WIFI_DEVICE],
                "ActiveConnections": [stale_path, ethernet_path, HOTSPOT_ACTIVE],
            },
            hotspot_backend.NM_SETTINGS_PATH: {"CanModify": True},
            ethernet_path: {
                "Uuid": "ethernet", "Type": "802-3-ethernet", "State": 2,
                "Default": True, "Devices": ["/ethernet"],
            },
            HOTSPOT_ACTIVE: {
                "Uuid": hotspot_backend.OWNED_UUID, "Type": "802-11-wireless",
                "State": 2, "Devices": [WIFI_DEVICE], "Connection": profile_path,
            },
        }
        adapter = hotspot_backend.GioNetworkManager(
            None,
            SimpleNamespace(DBusError=SimpleNamespace(get_remote_error=str)),
            SimpleNamespace(Error=BusError),
        )
        profile = hotspot_backend.build_profile_settings("Rice Test", "password123", "wlan0")

        def read_properties(path, interface):
            if path == stale_path:
                raise BusError(remote_error)
            if path == WIFI_DEVICE:
                if interface == hotspot_backend.NM_WIFI_IFACE:
                    return {"Mode": 3, "WirelessCapabilities": 0x68}
                return {"DeviceType": 2, "Interface": "wlan0", "Managed": True}
            return properties[path]

        def call(path, interface, method, *args):
            return {
                "GetPermissions": (self.nm.state["permissions"],),
                "GetConnectionByUuid": (profile_path,),
                "GetSettings": (profile,),
            }[method]

        adapter._properties = read_properties
        adapter._call = call
        for name in ("UnknownMethod", "UnknownObject", "AccessDenied"):
            remote_error = "org.freedesktop.DBus.Error." + name
            with self.subTest(error=name):
                if name == "AccessDenied":
                    with self.assertRaises(BusError):
                        adapter.snapshot()
                    continue
                status = hotspot_backend.HotspotManager(adapter).snapshot()
                self.assertTrue(status["verifiedActive"])
                self.assertTrue(status["upstreamAvailable"])
                self.assertEqual(status["state"], "active")

    def test_backend_errors_never_expose_password(self):
        secret_pass = "super-secret-passphrase-never-leak"
        def failing_add(settings):
            raise Exception("DBus secret fail: " + secret_pass)
        self.nm.add_profile = failing_add
        response = self.configure(ssid="Rice Test", password=secret_pass)
        self.assertFalse(response["ok"])
        response_str = json.dumps(response)
        self.assertNotIn(secret_pass, response_str)

    def test_foreign_ap_remains_untouched(self):
        self.configure()
        foreign_active = "/org/freedesktop/NetworkManager/ActiveConnection/99"
        self.nm.state["active_connections"].append({
            "path": foreign_active,
            "uuid": "foreign-ap-uuid",
            "type": "802-11-wireless",
            "devices": ["/org/freedesktop/NetworkManager/Devices/99"],
            "state": 2,
            "default": False,
            "default6": False,
        })
        self.manager.handle({"op": "stop"})
        self.assertNotIn(foreign_active, self.nm.deactivate_calls)


    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_qml_slow_worker_remains_owned_until_correlated_reply(self):
        import os
        import subprocess
        from tempfile import TemporaryDirectory
        from qml_fixture import copy_component, isolated_qs_env

        with TemporaryDirectory(prefix="rice-hotspot-slow-") as directory:
            base = Path(directory)
            copy_component(base, "services/Hotspot.qml")
            source = base / "services/Hotspot.qml"
            source.write_text(source.read_text().replace("interval: 20000", "interval: 50"))
            (base / "services/qmldir").write_text("singleton Hotspot 1.0 Hotspot.qml\n")
            (base / "services/hotspot_backend.py").write_text("""import json, sys, time
print(json.dumps({'snapshot': {'available': True, 'canStart': True}}), flush=True)
for line in sys.stdin:
    request = json.loads(line)
    time.sleep(.25)
    print(json.dumps({'requestId': request['requestId'], 'ok': True,
                      'snapshot': {'available': True, 'canStart': True, 'active': True}}), flush=True)
""")
            (base / "shell.qml").write_text("""import QtQuick
import Quickshell
import "services"
ShellRoot {
 property int completions: 0
 Connections { target: Hotspot; function onOperationFinished(op, ok, message) { completions++; } }
 Timer { interval: 120; running: true; onTriggered: Hotspot.toggle() }
 Timer { interval: 230; running: true; onTriggered: {
   if (!Hotspot.busy || Hotspot.pendingOperation !== 'start' || Hotspot._pendingRequest < 0) Qt.exit(31);
   if (Hotspot.saveConfiguration('x', 'password')) Qt.exit(32);
   if (completions !== 0) Qt.exit(33);
 } }
 Timer { interval: 550; running: true; onTriggered: {
   if (Hotspot.busy || !Hotspot.active || completions !== 1) Qt.exit(34);
   Qt.quit();
 } }
}
""")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_hung_worker_requires_correlated_recovery_before_new_mutation(self):
        import subprocess
        from tempfile import TemporaryDirectory
        from qml_fixture import copy_component, isolated_qs_env

        with TemporaryDirectory(prefix="rice-hotspot-hung-") as directory:
            base = Path(directory)
            copy_component(base, "services/Hotspot.qml")
            source = base / "services/Hotspot.qml"
            source.write_text(source.read_text().replace("interval: 20000", "interval: 80")
                              .replace("interval: 40000", "interval: 180")
                              .replace("interval: 1200", "interval: 60"))
            (base / "services/qmldir").write_text("singleton Hotspot 1.0 Hotspot.qml\n")
            (base / "services/hotspot_backend.py").write_text("""import json, pathlib, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
trace = pathlib.Path(__file__).parent / "trace"
def log(text):
    with trace.open("a") as f:
        print(text, file=f)
log("worker")
print(json.dumps({"ok": True, "snapshot": {"available": True, "canStart": True}}), flush=True)
for line in sys.stdin:
    req = json.loads(line)
    log(req["op"])
    if req["op"] == "start":
        time.sleep(6)
    if req["op"] == "status":
        print(json.dumps({"requestId": 1, "ok": True, "snapshot": {"available": True}}), flush=True)
        time.sleep(.16)
    print(json.dumps({"requestId": req["requestId"], "ok": True,
                      "snapshot": {"available": True, "active": req["op"] == "status"}}), flush=True)
""")
            (base / "shell.qml").write_text("""import QtQuick
import Quickshell
import "services"
ShellRoot {
    property int failures: 0
    property bool checkedGuard: false
    Connections {
        target: Hotspot
        function onOperationFinished(op, ok, message) {
            if (op === "status") return Qt.exit(43);
            if (op === "start" && !ok) failures++;
            if (op === "stop" && ok && failures === 1 && checkedGuard) Qt.quit();
        }
    }
    Timer { interval: 150; running: true; onTriggered: Hotspot.toggle() }
    Timer { interval: 15; running: true; repeat: true; onTriggered: {
        if (Hotspot.pendingOperation === "status") {
            if (!Hotspot.busy || Hotspot.available || Hotspot.saveConfiguration("x", "password"))
                return Qt.exit(41);
            checkedGuard = true;
        }
        if (!Hotspot.busy && Hotspot.active) Hotspot.toggle();
    } }
    Timer { interval: 2000; running: true; onTriggered: Qt.exit(42) }
}
""")
            environment = isolated_qs_env(base)
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=environment, capture_output=True, text=True, timeout=5)
            trace = (base / "services/trace").read_text().splitlines()
            self.assertEqual(result.returncode, 0, str(trace) + result.stdout + result.stderr)
            self.assertEqual(trace, ["worker", "start", "worker", "status", "stop"])

            # Two failed replacement checks must leave mutations unavailable.
            worker = base / "services/hotspot_backend.py"
            worker.write_text(worker.read_text().replace("time.sleep(.16)", "time.sleep(6)"))
            (base / "services/trace").unlink()
            shell = base / "shell.qml"
            shell.write_text(shell.read_text().replace("Qt.exit(42)", """
            {
                if (Hotspot.backendProcess.running || Hotspot.available || Hotspot.busy
                        || Hotspot.saveConfiguration('x', 'password') || failures !== 1) return Qt.exit(44);
                Qt.quit();
            }"""))
            result = subprocess.run(["quickshell", "-p", str(shell), "--no-color"],
                                    env=environment, capture_output=True, text=True, timeout=5)
            trace = (base / "services/trace").read_text().splitlines()
            self.assertEqual(result.returncode, 0, str(trace) + result.stdout + result.stderr)
            self.assertEqual(trace, ["worker", "start", "worker", "status", "worker", "status"])

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_radio_restore_consent_and_waiting_state(self):
        import subprocess
        from tempfile import TemporaryDirectory
        from qml_fixture import copy_component, isolated_qs_env, offline_material

        with TemporaryDirectory(prefix="rice-hotspot-consent-") as directory:
            base = Path(directory)
            offline_material(base)
            copy_component(base, "services/Hotspot.qml")
            copy_component(base, "dashboard/HotspotDrawer.qml")
            drawer = base / "dashboard/HotspotDrawer.qml"
            drawer.write_text(drawer.read_text().replace("import Quickshell.Networking", 'import "../theme"')
                              .replace("Hotspot.refresh();", "")
                              .replace("id: root", "id: root; property alias dialog: conflictDialog; property alias choice: restoreWifi"))
            (base / "dashboard/material/qmldir").write_text("RoundedButton 1.0 RoundedButton.qml\n")
            (base / "dashboard/material/RoundedButton.qml").write_text("import QtQuick.Controls\nButton {}")
            (base / "services/qmldir").write_text("singleton Hotspot 1.0 Hotspot.qml\nsingleton Networking 1.0 Networking.qml\n")
            (base / "services/Networking.qml").write_text("pragma Singleton\nimport QtQuick\nQtObject { property bool wifiEnabled: true }")
            (base / "services/hotspot_backend.py").write_text("""import json, sys
from pathlib import Path
print(json.dumps({"snapshot": {"available": True}}), flush=True)
for line in sys.stdin:
    req = json.loads(line)
    if req["op"] == "status":
        print(json.dumps({"requestId": req["requestId"], "ok": True,
                          "snapshot": {"available": True, "wifiWaiting": True}}), flush=True)
        continue
    with Path(__file__).with_name("requests").open("a") as log:
        log.write(line)
    print(json.dumps({"requestId": req["requestId"], "ok": False, "error": "Start failed.", "wifiEnabledByAttempt": True,
                      "snapshot": {"available": True, "wifiWaiting": True}}), flush=True)
""")
            (base / "shell.qml").write_text("""import QtQuick
import Quickshell
import "services"
import "dashboard"
ShellRoot {
    Window {
        id: win
        width: 360; height: 500; visible: true
        HotspotDrawer { id: drawer }
        function prompt(reason) {
            Hotspot.confirmationReason = reason;
            Hotspot._confirmationToken = reason;
            Hotspot.confirmationRequired = true;
        }
        Timer {
            running: true; repeat: true; interval: 100
            property int step: 0
            onTriggered: {
                if (!Hotspot.available || Hotspot.busy) return;
                switch (step++) {
                case 0:
                    win.prompt("enable-radio");
                    break;
                case 1:
                    if (!drawer.choice.visible || drawer.choice.checked) return Qt.exit(61);
                    drawer.choice.checked = true;
                    Hotspot.applySnapshot({available: true, wifiEnabled: true});
                    break;
                case 2:
                    if (drawer.dialog.visible || Hotspot.confirmationRequired) return Qt.exit(62);
                    win.prompt("enable-radio");
                    break;
                case 3:
                    if (!drawer.choice.visible || drawer.choice.checked) return Qt.exit(63);
                    drawer.dialog.accept();
                    break;
                case 4:
                    if (!Hotspot.wifiEnabledByAttempt || drawer.canTurnOffWifi) return Qt.exit(64);
                    if (!Hotspot.sendRequest("status", {})) return Qt.exit(68);
                    break;
                case 5:
                    if (Hotspot.pendingOperation) { step--; return; }
                    if (!Hotspot.errorMessage.includes("Start failed.")) return Qt.exit(69);
                    Hotspot.applySnapshot({available: true, wifiIdle: true});
                    if (!drawer.canTurnOffWifi) return Qt.exit(65);
                    Hotspot.applySnapshot({available: true, wifiIdle: false});
                    if (Hotspot.wifiEnabledByAttempt) return Qt.exit(66);
                    win.prompt("enable-radio");
                    break;
                case 6:
                    drawer.choice.checked = true;
                    drawer.dialog.accept();
                    break;
                case 7:
                    win.prompt("client-conflict");
                    break;
                case 8:
                    if (drawer.choice.visible || drawer.choice.checked) return Qt.exit(67);
                    drawer.choice.checked = true;
                    drawer.dialog.accept();
                    break;
                case 9:
                    Qt.quit();
                }
            }
        }
    }
}
""")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            requests = [json.loads(line) for line in (base / "services/requests").read_text().splitlines()]
            self.assertEqual([r.get("restoreWifiOnFailure", False) for r in requests], [False, True, False])
            self.assertEqual([r["confirmationToken"] for r in requests], ["enable-radio", "enable-radio", "client-conflict"])

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_manual_radio_off_requires_fresh_idle_snapshot(self):
        import subprocess
        from tempfile import TemporaryDirectory
        from qml_fixture import copy_component, isolated_qs_env, offline_material

        with TemporaryDirectory(prefix="rice-hotspot-radio-") as directory:
            base = Path(directory)
            offline_material(base)
            copy_component(base, "services/Hotspot.qml")
            copy_component(base, "dashboard/HotspotDrawer.qml")
            drawer = base / "dashboard/HotspotDrawer.qml"
            drawer.write_text(drawer.read_text().replace("import Quickshell.Networking", 'import "../theme"')
                              .replace("Hotspot.refresh();", ""))
            (base / "dashboard/material/qmldir").write_text("RoundedButton 1.0 RoundedButton.qml\n")
            (base / "dashboard/material/RoundedButton.qml").write_text("import QtQuick.Controls\nButton {}")
            (base / "services/qmldir").write_text("singleton Hotspot 1.0 Hotspot.qml\nsingleton Networking 1.0 Networking.qml\n")
            (base / "services/Networking.qml").write_text("pragma Singleton\nimport QtQuick\nQtObject { property bool wifiEnabled: true }")
            (base / "services/hotspot_backend.py").write_text("""import json, sys
print(json.dumps({"snapshot": {"available": True, "wifiIdle": True}}), flush=True)
for i, line in enumerate(sys.stdin, 1):
    req = json.loads(line)
    assert req["op"] == "status"
    print(json.dumps({"requestId": req["requestId"], "ok": True,
                      "snapshot": {"available": True, "wifiIdle": i != 1}}), flush=True)
""")
            (base / "shell.qml").write_text("""import QtQuick
import Quickshell
import "services"
import "dashboard"
ShellRoot {
    HotspotDrawer { id: drawer; width: 360; height: 500 }
    Timer { interval: 200; running: true; onTriggered: {
        if (!Hotspot.wifiIdle) return Qt.exit(51);
        Hotspot.wifiEnabledByAttempt = true;
        drawer.confirmRadioOff();
    } }
    Timer { interval: 400; running: true; onTriggered: {
        if (!Networking.wifiEnabled || Hotspot.wifiEnabledByAttempt) return Qt.exit(52);
        Hotspot.applySnapshot({available: true, wifiIdle: true});
        Hotspot.wifiEnabledByAttempt = true;
        drawer.confirmRadioOff();
    } }
    Timer { interval: 600; running: true; onTriggered: {
        if (Networking.wifiEnabled || Hotspot.wifiEnabledByAttempt) return Qt.exit(53);
        Qt.quit();
    } }
}
""")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_qml_worker_retry_stops_after_error_snapshot_and_can_reopen(self):
        import os
        import shutil
        import subprocess
        from tempfile import TemporaryDirectory

        from qml_fixture import copy_component, isolated_qs_env

        if not shutil.which("quickshell"):
            self.skipTest("Quickshell required")
        with TemporaryDirectory(prefix="rice-hotspot-recovery-") as directory:
            base = Path(directory)
            copy_component(base, "services/Hotspot.qml")
            source = base / "services/Hotspot.qml"
            source.write_text(source.read_text().replace("interval: 1200", "interval: 60"))
            (base / "services/qmldir").write_text("singleton Hotspot 1.0 Hotspot.qml\n")
            (base / "services/hotspot_backend.py").write_text('''import json, os, pathlib, sys
base = pathlib.Path(os.environ["HOME"])
with (base / "starts").open("a") as starts:
    starts.write("start\\n")
available = (base / "available").exists()
print(json.dumps({"ok": available, "snapshot": {"available": available}}), flush=True)
if not available:
    sys.exit(1)
for ignored in sys.stdin:
    raise RuntimeError("no operation should be replayed")
''')
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import "services"
ShellRoot {
    property bool workerAvailable: Hotspot.available
    FileView {
        id: starts; path: Quickshell.shellDir + "/starts"
        blockAllReads: true; printErrors: false
    }
    Timer {
        interval: 600; running: true
        onTriggered: {
            starts.reload();
            if (starts.text().trim().split("\n").length !== 3 || Hotspot.backendProcess.running)
                return Qt.exit(31);
            ready.exec(["touch", Quickshell.shellDir + "/available"]);
        }
    }
    Process { id: ready; onExited: Hotspot.refresh() }
    Timer {
        interval: 1050; running: true
        onTriggered: {
            starts.reload();
            if (!Hotspot.available || Hotspot.errorMessage || starts.text().trim().split("\n").length !== 4)
                return Qt.exit(32);
            Qt.quit();
        }
    }
}
'''.replace('split("\n")', 'split("\\n")'))
            env = dict(isolated_qs_env(base), DBUS_SYSTEM_BUS_ADDRESS="unix:path=/no-bus")
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr +
                             (base / "starts").read_text())


if __name__ == "__main__":
    unittest.main()
