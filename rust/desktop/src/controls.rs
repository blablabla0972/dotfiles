use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::process::Stdio;
use tokio::process::Command;
use zbus::fdo::{DBusProxy, ManagedObjects, ObjectManagerProxy};
use zbus::zvariant::{OwnedObjectPath, OwnedValue};
use zbus::{Connection, Proxy};

const BLUEZ: &str = "org.bluez";
const ADAPTER: &str = "org.bluez.Adapter1";
const DEVICE: &str = "org.bluez.Device1";

fn bluez_object<'a>(
    objects: &'a ManagedObjects,
    interface: &str,
    address: &str,
    adapter: Option<&OwnedObjectPath>,
) -> Result<&'a OwnedObjectPath> {
    objects
        .iter()
        .find_map(|(path, interfaces)| {
            let properties = interfaces.get(interface)?;
            let found = <&str>::try_from(properties.get("Address")?).ok()?;
            let object_name = path.as_str().rsplit('/').next().unwrap_or_default();
            if !found.eq_ignore_ascii_case(address) && !object_name.eq_ignore_ascii_case(address) {
                return None;
            }
            if let Some(adapter) = adapter {
                let owner =
                    <&zbus::zvariant::ObjectPath>::try_from(properties.get("Adapter")?).ok()?;
                if owner.as_str() != adapter.as_str() {
                    return None;
                }
            }
            Some(path)
        })
        .with_context(|| format!("BlueZ object {address} is unavailable"))
}

pub async fn bluetooth(bus: &Connection, args: &[&str]) -> Result<Value> {
    let objects = ObjectManagerProxy::builder(bus)
        .destination(BLUEZ)?
        .path("/")?
        .build()
        .await?
        .get_managed_objects()
        .await?;
    if args == ["list"] {
        let devices = objects
            .values()
            .filter_map(|interfaces| {
                let props = interfaces.get(DEVICE)?;
                Some(json!({
                    "address": <&str>::try_from(props.get("Address")?).ok()?,
                    "alias": props.get("Alias").and_then(|v| <&str>::try_from(v).ok()),
                    "connected": props.get("Connected").and_then(|v| bool::try_from(v).ok()),
                    "paired": props.get("Paired").and_then(|v| bool::try_from(v).ok()),
                }))
            })
            .collect::<Vec<_>>();
        return Ok(json!(devices));
    }

    let [action, adapter, value] = args else {
        bail!("invalid Bluetooth arguments")
    };
    let adapter = bluez_object(&objects, ADAPTER, adapter, None)?;
    if *action == "power" {
        let powered = match *value {
            "on" => true,
            "off" => false,
            _ => bail!("expected on or off"),
        };
        Proxy::new(bus, BLUEZ, adapter.as_str(), ADAPTER)
            .await?
            .set_property("Powered", powered)
            .await?;
    } else {
        let device = bluez_object(&objects, DEVICE, value, Some(adapter))?;
        match *action {
            "forget" => {
                Proxy::new(bus, BLUEZ, adapter.as_str(), ADAPTER)
                    .await?
                    .call::<_, _, ()>("RemoveDevice", &(device,))
                    .await?
            }
            "connect" | "disconnect" => {
                let method = if *action == "connect" {
                    "Connect"
                } else {
                    "Disconnect"
                };
                Proxy::new(bus, BLUEZ, device.as_str(), DEVICE)
                    .await?
                    .call::<_, _, ()>(method, &())
                    .await?;
            }
            _ => bail!("unknown Bluetooth action"),
        }
    }
    Ok(Value::Null)
}

pub async fn media(bus: &Connection, args: &[&str]) -> Result<Value> {
    const PREFIX: &str = "org.mpris.MediaPlayer2.";
    if args == ["list"] {
        let names = DBusProxy::new(bus).await?.list_names().await?;
        let players = names
            .iter()
            .map(|name| name.as_str())
            .filter(|name| name.starts_with(PREFIX));
        return Ok(json!(players.collect::<Vec<_>>()));
    }
    let [action, name, tail @ ..] = args else {
        bail!("missing MPRIS player")
    };
    ensure!(name.starts_with(PREFIX), "invalid MPRIS bus name");
    let player = Proxy::new(
        bus,
        *name,
        "/org/mpris/MediaPlayer2",
        "org.mpris.MediaPlayer2.Player",
    )
    .await?;
    let method = match (*action, tail) {
        ("play", []) => "Play",
        ("pause", []) => "Pause",
        ("toggle", []) => "PlayPause",
        ("next", []) => "Next",
        ("previous", []) => "Previous",
        ("state", []) => {
            return Ok(json!(
                player.get_property::<String>("PlaybackStatus").await?
            ));
        }
        ("loop", [state @ ("None" | "Track" | "Playlist")]) => {
            player.set_property("LoopStatus", *state).await?;
            return Ok(Value::Null);
        }
        ("seek", tail) if tail.len() == 1 || tail.len() == 2 => {
            let position = tail[tail.len() - 1].parse::<i64>()?;
            ensure!(position >= 0, "negative media position");
            let track = if tail.len() == 2 {
                zbus::zvariant::ObjectPath::try_from(tail[0])
                    .context("invalid MPRIS track ID")?
            } else {
                let metadata = player
                    .get_property::<HashMap<String, OwnedValue>>("Metadata")
                    .await?;
                <&zbus::zvariant::ObjectPath>::try_from(
                    metadata
                        .get("mpris:trackid")
                        .context("player has no current track")?,
                )?.to_owned()
            };
            ensure!(
                track.as_str() != "/org/mpris/MediaPlayer2/TrackList/NoTrack",
                "player has no current track"
            );
            player
                .call::<_, _, ()>("SetPosition", &(track, position))
                .await?;
            return Ok(Value::Null);
        }
        _ => bail!("unknown MPRIS action"),
    };
    player.call::<_, _, ()>(method, &()).await?;
    Ok(Value::Null)
}

pub async fn power(bus: &Connection, args: &[&str]) -> Result<Value> {
    match args {
        ["get"] | ["set", "power-saver" | "balanced" | "performance"] => {
            let profiles = Proxy::new(
                bus,
                "net.hadess.PowerProfiles",
                "/net/hadess/PowerProfiles",
                "net.hadess.PowerProfiles",
            )
            .await?;
            if let ["set", profile] = args {
                profiles.set_property("ActiveProfile", *profile).await?;
                return Ok(Value::Null);
            }
            Ok(json!(
                profiles.get_property::<String>("ActiveProfile").await?
            ))
        }
        [
            action
            @ ("sleep" | "shutdown" | "reboot" | "can-sleep" | "can-shutdown" | "can-reboot"),
        ] => {
            let manager = Proxy::new(
                bus,
                "org.freedesktop.login1",
                "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager",
            )
            .await?;
            let method = match *action {
                "sleep" => "Suspend",
                "shutdown" => "PowerOff",
                "reboot" => "Reboot",
                "can-sleep" => "CanSuspend",
                "can-shutdown" => "CanPowerOff",
                _ => "CanReboot",
            };
            if action.starts_with("can-") {
                return Ok(json!(manager.call::<_, _, String>(method, &()).await?));
            }
            manager.call::<_, _, ()>(method, &(true,)).await?;
            Ok(Value::Null)
        }
        _ => bail!("invalid power action"),
    }
}

pub async fn audio(args: &[&str]) -> Result<Value> {
    let mut command = Command::new("wpctl");
    command.kill_on_drop(true).stdin(Stdio::null());
    match args {
        ["get"] => {
            command.args(["get-volume", "@DEFAULT_AUDIO_SINK@"]);
        }
        ["list"] => {
            command.arg("status");
        }
        ["default", id] if id.parse::<u32>().is_ok() => {
            command.args(["set-default", id]);
        }
        ["mute", id, mode @ ("0" | "1" | "toggle")] if id.parse::<u32>().is_ok() => {
            command.args(["set-mute", id, mode]);
        }
        ["volume", id, value, limit @ ("1" | "1.5")] if id.parse::<u32>().is_ok() => {
            let level = value.parse::<f64>()?;
            let cap = limit.parse::<f64>()?;
            ensure!((0.0..=cap).contains(&level), "volume is out of range");
            command.args(["set-volume", "-l", limit, id, value]);
        }
        _ => bail!("invalid audio action"),
    }
    let output = tokio::time::timeout(std::time::Duration::from_secs(2), command.output())
        .await?
        .context("run wpctl")?;
    ensure!(
        output.status.success(),
        "wpctl failed: {}",
        String::from_utf8_lossy(&output.stderr).trim()
    );
    let text = String::from_utf8(output.stdout)?;
    Ok(if text.is_empty() {
        Value::Null
    } else {
        json!(text.trim())
    })
}
