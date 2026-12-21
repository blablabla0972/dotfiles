use super::*;
use zvariant::ObjectPath;

pub struct Nm<'a> {
    pub conn: &'a Connection,
    pub owner: String,
}

pub async fn owner(conn: &Connection) -> Result<String> {
    let service = NM.try_into()?;
    Ok(tokio::time::timeout(Duration::from_secs(3), async {
        DBusProxy::new(conn).await?.get_name_owner(service).await
    })
    .await??
    .to_string())
}

fn paths(p: &Props, key: &str) -> Result<Vec<OwnedObjectPath>> {
    Ok(match p.get(key) {
        Some(value) => Vec::try_from(value.try_clone()?)?,
        None => Vec::new(),
    })
}

fn path(p: &Props, key: &str) -> Result<Option<String>> {
    p.get(key)
        .map(|v| Ok(OwnedObjectPath::try_from(v.try_clone()?)?.to_string()))
        .transpose()
}

fn number(p: &Props, key: &str) -> u32 {
    p.get(key)
        .and_then(|v| u32::try_from(v).ok())
        .unwrap_or_default()
}

pub fn boolean(p: &Props, key: &str) -> Option<bool> {
    p.get(key).and_then(|v| bool::try_from(v).ok())
}

impl Nm<'_> {
    pub async fn proxy<'a>(&'a self, path: &'a str, iface: &'a str) -> zbus::Result<Proxy<'a>> {
        Proxy::new(self.conn, self.owner.as_str(), path, iface).await
    }

    async fn props(&self, path: &str, iface: &str) -> zbus::Result<Props> {
        self.proxy(path, PROPS_IFACE)
            .await?
            .call("GetAll", &(iface,))
            .await
    }

    async fn owned_profile(&self) -> zbus::Result<(OwnedObjectPath, Settings)> {
        let path: OwnedObjectPath = self
            .proxy(SETTINGS_PATH, SETTINGS_IFACE)
            .await?
            .call("GetConnectionByUuid", &(UUID,))
            .await?;
        let settings = self
            .proxy(path.as_str(), PROFILE_IFACE)
            .await?
            .call("GetSettings", &())
            .await?;
        Ok((path, settings))
    }

    pub async fn state(&self) -> Result<State> {
        let manager = self.props(NM_PATH, NM).await?;
        let settings = self.props(SETTINGS_PATH, SETTINGS_IFACE).await?;
        let permissions = self
            .proxy(NM_PATH, NM)
            .await?
            .call("GetPermissions", &())
            .await?;
        let mut devices = Vec::new();
        for id in paths(&manager, "Devices")? {
            let p = self.props(id.as_str(), DEVICE_IFACE).await?;
            if number(&p, "DeviceType") != 2 {
                continue;
            }
            let wifi = self.props(id.as_str(), WIFI_IFACE).await?;
            devices.push(Device {
                path: id.to_string(),
                name: string(&p, "Interface").unwrap_or_default().to_owned(),
                managed: boolean(&p, "Managed").unwrap_or(false),
                state: number(&p, "State"),
                mode: number(&wifi, "Mode"),
                caps: number(&wifi, "WirelessCapabilities"),
                active: path(&p, "ActiveConnection")?,
            });
        }
        let mut active = Vec::new();
        for id in paths(&manager, "ActiveConnections")? {
            let p = match self.props(id.as_str(), ACTIVE_IFACE).await {
                Err(zbus::Error::MethodError(name, _, _))
                    if matches!(
                        name.as_str(),
                        "org.freedesktop.DBus.Error.UnknownObject"
                            | "org.freedesktop.DBus.Error.UnknownMethod"
                    ) =>
                {
                    continue;
                }
                other => other?,
            };
            active.push(Active {
                path: id.to_string(),
                profile: path(&p, "Connection")?.unwrap_or_else(|| "/".into()),
                uuid: string(&p, "Uuid").unwrap_or_default().to_owned(),
                kind: string(&p, "Type").unwrap_or_default().to_owned(),
                devices: paths(&p, "Devices")?
                    .iter()
                    .map(ToString::to_string)
                    .collect(),
                state: number(&p, "State"),
                default: boolean(&p, "Default").unwrap_or(false),
            });
        }
        let profile = match self.owned_profile().await {
            Ok((id, data)) if setting(&data, "connection", "uuid") == Some(UUID) => {
                Some((id, data))
            }
            Ok(_) => None,
            Err(e) => {
                let msg = e.to_string().to_lowercase();
                if ![
                    "no connection with the uuid",
                    "invalidconnection",
                    "not found",
                ]
                .iter()
                .any(|s| msg.contains(s))
                {
                    return Err(e.into());
                }
                None
            }
        };
        Ok(State {
            networking: boolean(&manager, "NetworkingEnabled").unwrap_or(false),
            radio: boolean(&manager, "WirelessEnabled"),
            hardware: boolean(&manager, "WirelessHardwareEnabled").unwrap_or(false),
            modify: boolean(&settings, "CanModify").unwrap_or(false),
            permissions,
            devices,
            active,
            profile,
        })
    }

    pub async fn set_wifi(&self, enabled: bool) -> Result<()> {
        if enabled && boolean(&self.props(NM_PATH, NM).await?, "WirelessEnabled") != Some(false) {
            return Err(user("The Wi-Fi radio state changed. Try again."));
        }
        Ok(self
            .proxy(NM_PATH, PROPS_IFACE)
            .await?
            .call("Set", &(NM, "WirelessEnabled", OwnedValue::from(enabled)))
            .await?)
    }

    pub async fn activate(&self, profile: &str, device: &str) -> zbus::Result<OwnedObjectPath> {
        self.proxy(NM_PATH, NM)
            .await?
            .call(
                "ActivateConnection",
                &(
                    ObjectPath::try_from(profile)?,
                    ObjectPath::try_from(device)?,
                    ObjectPath::try_from("/")?,
                ),
            )
            .await
    }

    pub async fn deactivate(&self, id: &str) -> Result<()> {
        Ok(self
            .proxy(NM_PATH, NM)
            .await?
            .call("DeactivateConnection", &(ObjectPath::try_from(id)?,))
            .await?)
    }

    pub async fn save(&self, path: Option<&OwnedObjectPath>, settings: Settings) -> Result<()> {
        let args = (settings, 1u32, Props::new());
        if let Some(path) = path {
            let _: Props = self
                .proxy(path.as_str(), PROFILE_IFACE)
                .await?
                .call("Update2", &args)
                .await?;
        } else {
            let _: (OwnedObjectPath, Props) = self
                .proxy(SETTINGS_PATH, SETTINGS_IFACE)
                .await?
                .call("AddConnection2", &args)
                .await?;
        }
        Ok(())
    }

    pub async fn password(&self, state: &State) -> Result<String> {
        let (id, _) = state
            .profile
            .as_ref()
            .filter(|(_, s)| profile_is_valid(s))
            .ok_or_else(|| user("No saved Rice Shell hotspot password is available."))?;
        let secrets: Settings = async {
            self.proxy(id.as_str(), PROFILE_IFACE)
                .await?
                .call("GetSecrets", &(SEC,))
                .await
        }
        .await
        .map_err(|_| user("NetworkManager did not allow reading the saved hotspot password."))?;
        setting(&secrets, SEC, "psk")
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .ok_or_else(|| user("NetworkManager did not return a saved hotspot password."))
    }
}
