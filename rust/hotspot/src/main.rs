use anyhow::{Result, anyhow};
use base64::Engine;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::Write;
use zbus::{Connection, Proxy, fdo::DBusProxy};
use zvariant::{Array, OwnedObjectPath, OwnedValue};

const NM: &str = "org.freedesktop.NetworkManager";
const NM_PATH: &str = "/org/freedesktop/NetworkManager";
const SETTINGS_PATH: &str = "/org/freedesktop/NetworkManager/Settings";
const SETTINGS_IFACE: &str = "org.freedesktop.NetworkManager.Settings";
const DEVICE_IFACE: &str = "org.freedesktop.NetworkManager.Device";
const WIFI_IFACE: &str = "org.freedesktop.NetworkManager.Device.Wireless";
const ACTIVE_IFACE: &str = "org.freedesktop.NetworkManager.Connection.Active";
const PROFILE_IFACE: &str = "org.freedesktop.NetworkManager.Settings.Connection";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";
const UUID: &str = "b9beef9b-89c9-4118-92e4-f18f07c8ef72";
const PROFILE_ID: &str = "Rice Shell Hotspot";
const AP: u32 = 0x40;
const CCMP: u32 = 0x08;
const RSN: u32 = 0x20;
const FREQ_VALID: u32 = 0x100;
const BAND_BG: u32 = 0x200;
const BAND_A: u32 = 0x400;

mod events;
mod nm;
mod probes;
mod state;

use nm::{Nm, boolean};
use state::{Active, Device, Inventory, State};
use std::time::Duration;
use tokio::time::{Instant, sleep};
use zvariant::Str;

const WIFI: &str = "802-11-wireless";
const SEC: &str = "802-11-wireless-security";
const BAD_PROFILE: &str =
    "The exact Rice Shell profile has unexpected settings; it was left unchanged.";
const UNSUPPORTED: &str = "Unsupported hotspot request.";
const GENERIC: &str = "NetworkManager could not complete the hotspot request.";
const CHANGED: &str = "The selected Wi-Fi adapter changed. Try again.";
const POLL: Duration = Duration::from_millis(200);
type Props = HashMap<String, OwnedValue>;
type Settings = HashMap<String, Props>;

// Only our own messages may cross stdout. A D-Bus error can include the entire request.
#[derive(Debug)]
struct Public(String);
impl std::fmt::Display for Public {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}
impl std::error::Error for Public {}
fn user(s: impl Into<String>) -> anyhow::Error {
    Public(s.into()).into()
}

fn text(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}
fn items(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}
fn string<'a>(p: &'a Props, key: &str) -> Option<&'a str> {
    <&str>::try_from(p.get(key)?).ok()
}
fn setting<'a>(s: &'a Settings, section: &str, key: &str) -> Option<&'a str> {
    string(s.get(section)?, key)
}
fn decode_ssid(w: &Props) -> Option<String> {
    let raw = Vec::<u8>::try_from(w.get("ssid")?.try_clone().ok()?).ok()?;
    String::from_utf8(raw).ok()
}
fn profile_is_valid(s: &Settings) -> bool {
    let (Some(c), Some(w), Some(sec)) = (s.get("connection"), s.get(WIFI), s.get(SEC)) else {
        return false;
    };
    string(c, "uuid") == Some(UUID)
        && string(c, "type") == Some(WIFI)
        && boolean(c, "autoconnect") == Some(false)
        && string(c, "interface-name").is_some_and(|n| !n.is_empty())
        && string(w, "mode") == Some("ap")
        && decode_ssid(w).is_some_and(|v| (1..=32).contains(&v.len()))
        && (!w.contains_key("security") || string(w, "security") == Some(SEC))
        && string(sec, "key-mgmt") == Some("wpa-psk")
        && [("proto", "rsn"), ("pairwise", "ccmp"), ("group", "ccmp")]
            .iter()
            .all(|(key, expected)| {
                sec.get(*key)
                    .and_then(|v| Vec::<String>::try_from(v.try_clone().ok()?).ok())
                    .is_some_and(|values| values == [*expected])
            })
        && sec
            .get("psk-flags")
            .is_none_or(|v| u32::try_from(v).ok() == Some(0))
        && setting(s, "ipv4", "method") == Some("shared")
}

fn success(status: Value) -> Value {
    json!({"ok":true,"snapshot":status})
}
fn check_owned(state: &State) -> Result<()> {
    if state
        .profile
        .as_ref()
        .is_some_and(|(_, s)| !profile_is_valid(s))
    {
        return Err(user(BAD_PROFILE));
    }
    Ok(())
}
fn adapter<'a>(status: &'a Value, name: &Value) -> Result<&'a Value> {
    items(&status["adapters"])
        .iter()
        .find(|v| v["name"] == *name)
        .ok_or_else(|| user("The selected Wi-Fi adapter is unavailable. Select another adapter."))
}
fn nonempty(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}
async fn configure(nm: &Nm<'_>, request: &Value, state: State) -> Result<Value> {
    let status = state.status()?;
    if status["active"] == true {
        return Err(user("Stop the hotspot before changing its profile."));
    }
    check_owned(&state)?;
    if status["canConfigure"] != true {
        return Err(user(
            "A permitted, secure-capable Wi-Fi adapter is unavailable.",
        ));
    }
    let name = request.get("deviceName").unwrap_or(&status["deviceName"]);
    let selected = adapter(&status, name)?;
    let name = text(name);
    let band = request.get("band").unwrap_or(&status["band"]);
    let zero = json!(0);
    let channel = request
        .get("channel")
        .unwrap_or(if *band == status["band"] {
            &status["channel"]
        } else {
            &zero
        });
    let (band, channel) = probes::check_radio(selected, band, channel)?;
    let keep = request["keepPassword"] == true;
    let mut password = request
        .get("password")
        .cloned()
        .unwrap_or_else(|| json!(""));
    if state.profile.is_some() && password == "" {
        if request["ssid"] == status["ssid"]
            && name == status["profileAdapter"]
            && band == status["band"]
            && channel == status["channel"]
        {
            return Ok(success(status));
        }
        if !keep {
            return Err(user("Enter the saved password or choose to keep it."));
        }
        password = nm.password(&state).await?.into();
    }
    if !nonempty(&password) {
        return Err(user("Enter a WPA2 password to save this hotspot."));
    }
    let (Some(ssid), Some(password)) = (request["ssid"].as_str(), password.as_str()) else {
        return Err(user("Enter a network name and password."));
    };
    let settings = profile(ssid, password, name, band, channel)?;
    if !band.is_empty() || keep {
        let fresh = nm.state().await?;
        let refreshed = fresh.status()?;
        if fresh.profile != state.profile
            || fresh.owned().is_some()
            || refreshed["canConfigure"] != true
            || !items(&refreshed["adapters"]).contains(selected)
            || !state.device(name).is_some_and(|d| {
                fresh
                    .devices
                    .iter()
                    .any(|b| b.name == name && b.path == d.path)
            })
        {
            return Err(user(
                "Hotspot settings or the adapter changed. Review before saving.",
            ));
        }
    }
    nm.save(state.profile.as_ref().map(|(p, _)| p), settings)
        .await?;
    let fresh = nm.state().await?.status()?;
    if fresh["profileConfigured"] != true
        || fresh["profileAdapter"] != name
        || fresh["ssid"] != ssid
        || fresh["band"] != band
        || fresh["channel"] != channel
    {
        return Err(user("NetworkManager did not accept the profile settings."));
    }
    Ok(success(fresh))
}

fn confirmation_token(
    owner: &str,
    status: &Value,
    device: &Device,
    client: Option<&Active>,
) -> String {
    let channel = status["channel"].to_string();
    let identity = [
        UUID,
        owner,
        text(&status["ssid"]),
        text(&status["band"]),
        &channel,
        if status["upstreamAvailable"] == true {
            "True"
        } else {
            "False"
        },
        &device.path,
        client.map_or("", |a| a.path.as_str()),
        client.map_or("", |a| a.uuid.as_str()),
    ]
    .join("\0");
    Sha256::digest(identity.as_bytes())[..16]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}
fn can_start(status: &Value) -> Result<()> {
    if status["canStart"] != true {
        return Err(user(format!(
            "{}. Hotspot was not started.",
            text(&status["tileStatus"])
        )));
    }
    Ok(())
}

#[derive(Default)]
struct Attempt {
    enabled: bool,
    restore: Option<(Inventory, Instant)>,
    signals: events::RadioChanges,
}

impl Attempt {
    async fn start(&mut self, nm: &Nm<'_>, request: &Value, initial: State) -> Result<Value> {
        let mut status = initial.status()?;
        if status["active"] == true {
            return Ok(success(status));
        }
        check_owned(&initial)?;
        let (profile, _) = initial
            .profile
            .as_ref()
            .ok_or_else(|| user("Set up and save the protected hotspot first."))?;
        can_start(&status)?;
        let device = initial
            .device(text(&status["deviceName"]))
            .ok_or_else(|| user("The Wi-Fi adapter was removed before the hotspot could start."))?;
        let mut state = &initial;
        let mut current;
        if initial.radio == Some(false) {
            let token = confirmation_token(&nm.owner, &status, device, None) + "-radio";
            if request["confirmationToken"] != token {
                return Ok(
                    json!({"ok":false,"confirmationRequired":true,"confirmationToken":token,"confirmationReason":"enable-radio","snapshot":status}),
                );
            }
            let started = Instant::now();
            if let Err(e) = nm.set_wifi(true).await {
                return Err(if e.is::<Public>() {
                    e
                } else {
                    user("NetworkManager did not confirm the change. Wi-Fi may remain enabled.")
                });
            }
            self.enabled = true;
            if request["restoreWifiOnFailure"] == true {
                self.restore = initial
                    .idle_adapters()
                    .map(|ids| (ids, started + Duration::from_secs(20)));
            }
            loop {
                current = nm.state().await?;
                let Some(after) = current
                    .devices
                    .iter()
                    .find(|d| d.name == device.name && d.path == device.path)
                else {
                    self.restore = None;
                    return Err(user(CHANGED));
                };
                if current.radio != Some(true)
                    || self
                        .restore
                        .as_ref()
                        .is_some_and(|(ids, _)| current.idle_adapters().as_ref() != Some(ids))
                {
                    self.restore = None;
                }
                if current.radio == Some(true) && after.state >= 30 {
                    break;
                }
                if started.elapsed() >= Duration::from_secs(4) {
                    return Err(user("The Wi-Fi adapter did not become ready."));
                }
                sleep(POLL).await;
            }
            state = &current;
            status = state.status()?;
            if state.owned().is_some() {
                self.restore = None;
                return Err(user(
                    "Another hotspot activation appeared while enabling Wi-Fi.",
                ));
            }
            can_start(&status)?;
            if status["deviceName"] != device.name || state.profile != initial.profile {
                return Err(user("The saved hotspot or its adapter changed. Try again."));
            }
        }
        let device = state
            .device(text(&status["deviceName"]))
            .ok_or_else(|| user("The Wi-Fi adapter was removed before the hotspot could start."))?;
        let checked;
        if status["band"] != "" || status["channel"] != 0 {
            probes::check_radio(
                adapter(&status, &status["deviceName"])?,
                &status["band"],
                &status["channel"],
            )?;
            checked = nm.state().await?;
            state = &checked;
            status = state.status()?;
            if status["canStart"] != true
                || state.radio != Some(true)
                || state.profile != initial.profile
                || !state.devices.contains(device)
            {
                return Err(user(
                    "The hotspot or Wi-Fi adapter changed. Review before starting.",
                ));
            }
        }
        let conflict = state.active.iter().find(|a| a.client(device));
        if let Some(client) = conflict {
            let token = confirmation_token(&nm.owner, &status, device, conflict);
            if request["confirmationToken"] != token {
                return Ok(
                    json!({"ok":false,"confirmationRequired":true,"confirmationToken":token,"snapshot":status}),
                );
            }
            if device.active.as_ref() != Some(&client.path) {
                return Err(user("The Wi-Fi client changed. Try again."));
            }
        } else if !state.idle(device) {
            self.restore = None;
            return Err(user("The Wi-Fi adapter is busy. Try again."));
        }

        let mut activation = None;
        let result = async {
            let id = match nm.activate(profile.as_str(), &device.path).await {
                Ok(id) => id,
                Err(zbus::Error::MethodError(name, _, _))
                    if name.as_str().starts_with("org.freedesktop.NetworkManager.") =>
                {
                    return Err(user(
                        "Hotspot activation failed. Check the selected adapter, band and channel.",
                    ));
                }
                Err(_) => {
                    self.restore = None;
                    return Err(user("Hotspot activation could not be confirmed."));
                }
            };
            activation = Some(id.to_string());
            let deadline = Instant::now() + Duration::from_secs(10);
            while Instant::now() < deadline {
                let fresh = nm.state().await?;
                if fresh
                    .owned()
                    .is_some_and(|a| a.path != id.as_str() || !a.devices.contains(&device.path))
                {
                    self.restore = None;
                    return Err(user("Another hotspot activation replaced this request."));
                }
                let verified = fresh.status()?;
                if verified["verifiedActive"] == true {
                    return Ok(success(verified));
                }
                sleep(POLL).await;
            }
            Err(user(
                "NetworkManager did not confirm the hotspot became active. Try Auto or 2.4 GHz.",
            ))
        }
        .await;
        if let Err(e) = result {
            let _ = rollback(
                nm,
                &device.path,
                conflict.map(|a| a.profile.as_str()),
                activation.as_deref(),
            )
            .await;
            return Err(if e.is::<Public>() {
                e
            } else {
                user("Hotspot activation failed. Check the selected adapter, band and channel.")
            });
        }
        result
    }

    async fn restore(&self, nm: &Nm<'_>, reply: &mut Value) -> Result<()> {
        let Some((ids, until)) = &self.restore else {
            return Ok(());
        };
        let state = nm.state().await?;
        if state.radio != Some(true)
            || state.idle_adapters().as_ref() != Some(ids)
            || state.permission("enable-disable-wifi") != "yes"
            || Instant::now() >= *until
        {
            return Ok(());
        }
        let safe = nm::owner(nm.conn)
            .await
            .is_ok_and(|owner| owner == nm.owner)
            && self.signals.unchanged()
            && Instant::now() < *until;
        if safe {
            nm.set_wifi(false).await?;
        }
        reply["snapshot"] = nm.state().await?.status()?;
        if safe
            && reply["snapshot"]["available"] == true
            && reply["snapshot"]["wifiEnabled"] == false
        {
            reply["wifiRestored"] = true.into();
            reply["error"] = format!("{} Wi-Fi was turned back off.", text(&reply["error"])).into();
        }
        Ok(())
    }
}

async fn rollback(
    nm: &Nm<'_>,
    device: &str,
    previous: Option<&str>,
    id: Option<&str>,
) -> Result<()> {
    let state = nm.state().await?;
    let Some(id) = id else { return Ok(()) };
    if state
        .active
        .iter()
        .any(|a| a.path == id && a.uuid == UUID && a.devices.iter().any(|d| d == device))
    {
        nm.deactivate(id).await?;
    }
    if let Some(previous) = previous.filter(|p| !p.is_empty() && *p != "/") {
        let fresh = nm.state().await?;
        if fresh.radio == Some(true)
            && fresh.hardware
            && fresh
                .devices
                .iter()
                .any(|d| d.path == device && fresh.idle(d))
        {
            nm.activate(previous, device).await?;
        }
    }
    Ok(())
}

async fn stop(nm: &Nm<'_>, state: State) -> Result<Value> {
    if let Some(active) = state.owned().filter(|a| matches!(a.state, 1..=3)) {
        if active.state != 3 {
            nm.deactivate(&active.path).await?
        }
        let deadline = Instant::now() + Duration::from_secs(8);
        while Instant::now() < deadline {
            let status = nm.state().await?.status()?;
            if status["active"] == false {
                return Ok(success(status));
            }
            sleep(POLL).await;
        }
        return Err(user("NetworkManager did not confirm the hotspot stopped."));
    }
    Ok(success(state.status()?))
}
fn unavailable(message: &str) -> Value {
    json!({"ok":false,"error":message,"snapshot":{"available":false,"state":"unavailable","active":false,"verifiedActive":false,"canStart":false,"canConfigure":false,"busy":false,"tileStatus":"NetworkManager unavailable","deviceName":"","devicePath":"","ssid":"","profileConfigured":false,"security":"","upstreamAvailable":false,"upstreamStatus":"NetworkManager status is unavailable.","clientConflict":false,"error":"NetworkManager is unavailable."}})
}
fn validate(ssid: &str, password: &str) -> Result<Vec<u8>> {
    let s = ssid.as_bytes();
    let p = password.as_bytes();
    if s.contains(&0) || p.contains(&0) {
        return Err(user("The network name or password contains invalid text."));
    }
    if !(1..=32).contains(&s.len()) {
        return Err(user("The network name must use 1 to 32 UTF-8 bytes."));
    }
    if !(8..=63).contains(&p.len()) {
        return Err(user("The WPA2 password must use 8 to 63 UTF-8 bytes."));
    }
    Ok(s.to_vec())
}
fn ov_str(value: &str) -> OwnedValue {
    OwnedValue::from(Str::from(value))
}
fn ov_bool(value: bool) -> OwnedValue {
    OwnedValue::from(value)
}
fn ov_u32(value: u32) -> OwnedValue {
    OwnedValue::from(value)
}
fn ov_bytes(value: &[u8]) -> Result<OwnedValue> {
    Ok(OwnedValue::try_from(Array::from(value.to_vec()))?)
}
fn ov_strs(value: &[&str]) -> Result<OwnedValue> {
    Ok(OwnedValue::try_from(Array::from(
        value.iter().map(|x| Str::from(*x)).collect::<Vec<_>>(),
    ))?)
}
fn profile(ssid: &str, password: &str, iface: &str, band: &str, channel: u32) -> Result<Settings> {
    let bytes = validate(ssid, password)?;
    if iface.is_empty() {
        return Err(user("No suitable Wi-Fi adapter is available."));
    }
    let mut out = Settings::new();
    let mut c = HashMap::new();
    c.insert("id".into(), ov_str(PROFILE_ID));
    c.insert("uuid".into(), ov_str(UUID));
    c.insert("type".into(), ov_str("802-11-wireless"));
    c.insert("interface-name".into(), ov_str(iface));
    c.insert("autoconnect".into(), ov_bool(false));
    out.insert("connection".into(), c);
    let mut w = HashMap::new();
    w.insert("mode".into(), ov_str("ap"));
    w.insert("ssid".into(), ov_bytes(&bytes)?);
    if !band.is_empty() {
        w.insert("band".into(), ov_str(band));
    }
    if channel != 0 {
        w.insert("channel".into(), ov_u32(channel));
    }
    w.insert("security".into(), ov_str("802-11-wireless-security"));
    w.insert("hidden".into(), ov_bool(false));
    out.insert("802-11-wireless".into(), w);
    let mut sec = HashMap::new();
    sec.insert("key-mgmt".into(), ov_str("wpa-psk"));
    sec.insert("auth-alg".into(), ov_str("open"));
    sec.insert("proto".into(), ov_strs(&["rsn"])?);
    sec.insert("pairwise".into(), ov_strs(&["ccmp"])?);
    sec.insert("group".into(), ov_strs(&["ccmp"])?);
    sec.insert("psk".into(), ov_str(password));
    sec.insert("psk-flags".into(), ov_u32(0));
    out.insert("802-11-wireless-security".into(), sec);
    let mut v4 = HashMap::new();
    v4.insert("method".into(), ov_str("shared"));
    out.insert("ipv4".into(), v4);
    let mut v6 = HashMap::new();
    v6.insert("method".into(), ov_str("ignore"));
    out.insert("ipv6".into(), v6);
    Ok(out)
}

async fn dispatch(nm: &Nm<'_>, request: &Value, op: &str, attempt: &mut Attempt) -> Result<Value> {
    if !matches!(
        op,
        "status" | "start" | "stop" | "configure" | "read-password" | "share-qr"
    ) || (matches!(op, "read-password" | "share-qr")
        && request["requestId"].as_u64().is_none_or(|id| id == 0))
    {
        return Err(user(UNSUPPORTED));
    }
    let state = nm.state().await?;
    match op {
        "status" => {
            let mut status = state.status()?;
            if request["inspect"] == true {
                probes::inspect(&mut status)
            }
            Ok(success(status))
        }
        "start" => attempt.start(nm, request, state).await,
        "stop" => stop(nm, state).await,
        "configure" => configure(nm, request, state).await,
        "read-password" => Ok(json!({"ok":true,"password":nm.password(&state).await?})),
        "share-qr" => {
            let status = state.status()?;
            if status["verifiedActive"] != true || status["ssid"] != request["ssid"] {
                return Err(user(
                    "The active hotspot changed. Check its name before sharing.",
                ));
            }
            let hidden = state
                .profile
                .as_ref()
                .and_then(|(_, s)| s.get(WIFI))
                .and_then(|w| boolean(w, "hidden"))
                .unwrap_or(false);
            let password = nm.password(&state).await?;
            Ok(json!({"ok":true,"qr":probes::wifi_qr(text(&status["ssid"]),&password,hidden)?}))
        }
        _ => Err(user(UNSUPPORTED)),
    }
}

async fn handle(conn: &Connection, request: &Value, signals: &events::RadioChanges) -> Value {
    let op = request.get("op").map_or("status", text);
    let owner = if op == "start" {
        match nm::owner(conn).await {
            Ok(owner) => owner,
            Err(_) => {
                return json!({"requestId":request["requestId"],"ok":false,"error":"NetworkManager is unavailable.","snapshot":unavailable("")["snapshot"]});
            }
        }
    } else {
        NM.to_owned()
    };
    let nm = Nm { conn, owner };
    let mut attempt = Attempt {
        signals: signals.begin(),
        ..Default::default()
    };
    let mut reply = match dispatch(&nm, request, op, &mut attempt).await {
        Ok(result) => result,
        Err(e) => {
            if let Some(msg) = e.downcast_ref::<Public>() {
                let mut reply = unavailable(&msg.0);
                if let Ok(status) = nm.state().await.and_then(|s| s.status()) {
                    reply["snapshot"] = status;
                }
                reply
            } else {
                unavailable(GENERIC)
            }
        }
    };
    if attempt.enabled && reply["ok"] != true {
        let confirmation = reply["confirmationRequired"] == true;
        if !confirmation && attempt.restore(&nm, &mut reply).await.is_err() {
            reply["snapshot"] = unavailable("")["snapshot"].take();
        }
        if reply["wifiRestored"] != true && reply["snapshot"]["wifiEnabled"] != false {
            reply["wifiEnabledByAttempt"] = true.into();
            if !confirmation {
                reply["error"] = format!(
                    "{} Wi-Fi may remain enabled; turn it off manually if desired.",
                    text(&reply["error"])
                )
                .into();
            }
        }
    }
    if !request["requestId"].is_null() {
        reply["requestId"] = request["requestId"].clone();
    }
    reply
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    if events::main().await.is_err() {
        std::process::exit(1)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use probes::qr_payload as wifi_qr_payload;
    #[test]
    fn qr_payload_escapes_wifi_fields() {
        assert_eq!(
            wifi_qr_payload(r#"a,;:""#, r#"a\b"#, true),
            r#"WIFI:T:WPA;S:a\,\;\:\";P:a\\b;H:true;;"#
        );
    }
    #[test]
    fn profile_shape() {
        let p = profile("Rice", "password", "wlan0", "bg", 6).unwrap();
        assert!(profile_is_valid(&p));
        assert_eq!(
            String::try_from(p["connection"]["uuid"].try_clone().unwrap()).unwrap(),
            UUID
        );
        assert_eq!(
            String::try_from(p["ipv6"]["method"].try_clone().unwrap()).unwrap(),
            "ignore"
        );
    }
}
