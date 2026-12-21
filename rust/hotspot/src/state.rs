use super::*;
use caseless::Caseless;

#[derive(Clone, Default, PartialEq)]
pub struct Device {
    pub path: String,
    pub name: String,
    pub managed: bool,
    pub state: u32,
    pub mode: u32,
    pub caps: u32,
    pub active: Option<String>,
}

#[derive(Default)]
pub struct Active {
    pub path: String,
    pub profile: String,
    pub uuid: String,
    pub kind: String,
    pub devices: Vec<String>,
    pub state: u32,
    pub default: bool,
}

impl Active {
    pub fn client(&self, device: &Device) -> bool {
        self.kind == WIFI
            && self.uuid != UUID
            && matches!(self.state, 1 | 2)
            && self.devices.contains(&device.path)
    }
    fn route(&self) -> bool {
        self.uuid != UUID && self.state == 2 && self.default
    }
}

#[derive(Default)]
pub struct State {
    pub networking: bool,
    pub radio: Option<bool>,
    pub hardware: bool,
    pub modify: bool,
    pub permissions: HashMap<String, String>,
    pub devices: Vec<Device>,
    pub active: Vec<Active>,
    pub profile: Option<(OwnedObjectPath, Settings)>,
}

pub type Inventory = Vec<(String, String)>;

impl State {
    pub fn owned(&self) -> Option<&Active> {
        self.active.iter().find(|a| a.uuid == UUID)
    }
    pub fn device(&self, name: &str) -> Option<&Device> {
        self.devices.iter().find(|d| d.name == name)
    }
    pub fn permission(&self, name: &str) -> &str {
        self.permissions
            .get(&format!("{NM}.{name}"))
            .or_else(|| self.permissions.get(name))
            .map_or("no", String::as_str)
    }
    pub fn idle(&self, device: &Device) -> bool {
        device.managed
            && device.state == 30
            && device.mode != 3
            && device.active.as_deref() == Some("/")
            && !self.active.iter().any(|a| a.devices.contains(&device.path))
    }
    pub fn idle_adapters(&self) -> Option<Inventory> {
        if !self.hardware
            || !self.networking
            || self.devices.is_empty()
            || self.devices.iter().any(|d| {
                !d.managed
                    || d.name.is_empty()
                    || d.path.is_empty()
                    || d.active.as_deref() != Some("/")
                    || d.mode == 3
                    || !matches!(d.state, 20 | 30)
            })
            || self
                .active
                .iter()
                .any(|a| a.kind == WIFI || self.devices.iter().any(|d| a.devices.contains(&d.path)))
        {
            return None;
        }
        let mut ids: Vec<_> = self
            .devices
            .iter()
            .map(|d| (d.path.clone(), d.name.clone()))
            .collect();
        ids.sort();
        Some(ids)
    }

    pub fn status(&self) -> Result<Value> {
        let radio = self
            .radio
            .ok_or_else(|| user("NetworkManager did not report the Wi-Fi radio state."))?;
        let settings = self.profile.as_ref().map(|(_, s)| s);
        let configured = settings.is_some_and(profile_is_valid);
        let bound = settings
            .and_then(|s| setting(s, "connection", "interface-name"))
            .unwrap_or_default();
        let owned = self.owned();
        let phase = owned.map_or(0, |a| a.state);
        let active = matches!(phase, 1..=3);
        let on_ap = |d: &Device| owned.is_some_and(|a| a.devices.contains(&d.path));
        let client = |d: &Device| self.active.iter().rfind(|a| a.client(d));
        let mut devices: Vec<_> = self
            .devices
            .iter()
            .filter(|d| {
                d.managed
                    && !d.name.is_empty()
                    && !d.path.is_empty()
                    && d.caps & (AP | RSN | CCMP) == (AP | RSN | CCMP)
                    && (d.mode != 3 || on_ap(d))
            })
            .collect();
        devices.sort_by_key(|d| {
            (
                client(d).is_some(),
                d.name.chars().default_case_fold().collect::<String>(),
            )
        });
        let adapters: Vec<_> = devices
            .iter()
            .map(|d| {
                let bands: Vec<_> = [("bg", BAND_BG), ("a", BAND_A)]
                    .into_iter()
                    .filter_map(|(band, bit)| {
                        (d.caps & FREQ_VALID == 0 || d.caps & bit != 0).then_some(band)
                    })
                    .collect();
                json!({"name":d.name,"client":client(d).is_some(),"bands":bands})
            })
            .collect();
        let selected = devices
            .iter()
            .copied()
            .find(|d| on_ap(d))
            .or_else(|| devices.iter().copied().find(|d| d.name == bound))
            .or_else(|| devices.first().copied());
        let name = selected.map_or("", |d| d.name.as_str());
        let conflict = selected.and_then(client);
        let disruptive = conflict.is_some_and(|a| a.default);
        let matches_profile = configured && selected.is_some() && name == bound;
        let verified = matches_profile
            && phase == 2
            && selected.is_some_and(|d| {
                on_ap(d)
                    && d.mode == 3
                    && d.active
                        .as_ref()
                        .is_none_or(|path| owned.is_some_and(|a| a.path == *path))
            });
        let independent = self
            .active
            .iter()
            .find(|a| a.route() && selected.is_none_or(|d| !a.devices.contains(&d.path)));
        let allowed = |key| matches!(self.permission(key), "yes" | "auth");
        let modify = self.modify && allowed("settings.modify.system");
        let can_control = (radio || allowed("enable-disable-wifi"))
            && allowed("network-control")
            && allowed("wifi.share.protected");
        let can_start = matches_profile
            && self.hardware
            && self.networking
            && can_control
            && (independent.is_some() || disruptive)
            && !active;
        let invalid = settings.is_some() && !configured;
        let (tile, lifecycle) = if verified {
            ("On", "active")
        } else if phase == 1 {
            ("Starting…", "starting")
        } else if phase == 3 {
            ("Stopping…", "stopping")
        } else if active {
            ("Active profile needs review", "error")
        } else if !self.networking {
            ("Unavailable", "unavailable")
        } else if !self.hardware {
            ("Hardware blocked", "unavailable")
        } else if devices.is_empty() {
            ("Secure AP unavailable", "unavailable")
        } else if (!configured && !modify) || !can_control {
            ("Permission required", "unavailable")
        } else if invalid {
            ("Profile needs repair", "error")
        } else if configured && !matches_profile {
            ("Saved adapter unavailable", "error")
        } else if !configured {
            ("Set up hotspot", "off")
        } else if !self.active.iter().any(Active::route) {
            ("No upstream", "off")
        } else if independent.is_none() {
            ("Local AP only", "off")
        } else {
            ("Ready", "off")
        };
        let upstream = if active && !verified {
            "NetworkManager status is unverified; internet sharing is unavailable.".to_owned()
        } else if let Some(route) = independent {
            let kind = match route.kind.as_str() {
                "802-3-ethernet" => "Ethernet",
                WIFI => "Wi-Fi",
                "vpn" => "VPN",
                _ => "Other network",
            };
            format!(
                "{kind} route available.{}",
                if verified {
                    " Internet access not tested."
                } else {
                    ""
                }
            )
        } else if verified {
            "No active upstream route; internet sharing is unavailable.".to_owned()
        } else if disruptive {
            format!(
                "Wi-Fi on {name} will disconnect. Devices can connect locally without Internet."
            )
        } else {
            "Connect an upstream network before starting.".to_owned()
        };
        let free = radio && selected.is_some() && self.idle_adapters().is_some();
        let idle = free && self.devices.iter().all(|d| d.state == 30);
        let wireless = settings.and_then(|s| s.get(WIFI));
        let band = wireless.and_then(|m| string(m, "band")).unwrap_or_default();
        let channel = wireless
            .and_then(|m| m.get("channel"))
            .and_then(|v| u32::try_from(v).ok())
            .unwrap_or(0);
        let ssid = wireless.and_then(decode_ssid).unwrap_or_default();
        let error = if invalid {
            "The owned profile settings do not match the secure hotspot configuration."
        } else if active && !verified {
            "NetworkManager has not verified the owned adapter in AP mode."
        } else {
            ""
        };
        let security = if verified {
            "WPA2-Personal (RSN)"
        } else if active {
            "Unverified active profile"
        } else {
            "WPA2-Personal (RSN) required"
        };
        Ok(json!({
            "available": !devices.is_empty(), "state": lifecycle, "active":active, "verifiedActive":verified,
            "canStart":can_start, "canConfigure":selected.is_some() && modify && !invalid,
            "busy":false,"tileStatus":tile,"adapters":adapters, "profileAdapter": if configured {bound} else {""},
            "band":band,"channel":channel, "qrAvailable":verified && std::fs::metadata(probes::QR).is_ok_and(|m| std::os::unix::fs::PermissionsExt::mode(&m.permissions()) & 0o111 != 0),
            "deviceName":name,"devicePath":name,"ssid":ssid, "profileConfigured":configured, "security":security,
            "upstreamAvailable": independent.is_some() && (!active || verified), "upstreamStatus":upstream,
            "clientConflict":conflict.is_some(),"wifiEnabled":radio, "wifiIdle":idle,"wifiWaiting":free && !idle,"error":error
        }))
    }
}
