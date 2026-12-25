use anyhow::{Context, Result, bail, ensure};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::Read;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::process::Command;

const RADIO_TYPES: [&str; 4] = ["wlan", "bluetooth", "wwan", "wimax"];

#[derive(Debug, Deserialize)]
struct TailscaleStatus {
    #[serde(rename = "BackendState")]
    backend_state: Option<String>,
    #[serde(rename = "Self")]
    self_node: Option<TailscaleSelf>,
}

#[derive(Debug, Deserialize)]
struct TailscaleSelf {
    #[serde(rename = "Online")]
    online: Option<bool>,
}

#[derive(Debug, Deserialize)]
struct RfkillOutput {
    rfkilldevices: Vec<RfkillDevice>,
}

#[derive(Debug, Deserialize)]
struct RfkillDevice {
    id: u64,
    #[serde(rename = "type")]
    kind: String,
    device: String,
    soft: String,
    hard: String,
}

type Radios = BTreeMap<String, (u64, bool)>;

async fn command(program: &str, args: &[&str], timeout: Duration) -> Result<Vec<u8>> {
    let output = tokio::time::timeout(
        timeout,
        Command::new(program)
            .args(args)
            .env("LC_ALL", "C")
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .output(),
    )
    .await
    .with_context(|| format!("{program} timed out"))??;
    ensure!(output.status.success(), "{program} failed");
    Ok(output.stdout)
}

async fn vpn() -> Result<&'static str> {
    let raw = command(
        "tailscale",
        &["status", "--json", "--peers=false"],
        Duration::from_secs(3),
    )
    .await?;
    let status: TailscaleStatus =
        serde_json::from_slice(&raw).context("invalid Tailscale status")?;
    Ok(match status.backend_state.as_deref() {
        Some("Running") if status.self_node.as_ref().and_then(|node| node.online) == Some(true) => {
            "online"
        }
        Some("Running") => "connecting",
        Some("Stopped") => "off",
        Some("Starting") => "connecting",
        Some("NeedsLogin") => "login",
        _ => "",
    })
}

async fn radios() -> Result<Radios> {
    let raw = command(
        "rfkill",
        &["--json", "--output", "ID,TYPE,DEVICE,SOFT,HARD"],
        Duration::from_secs(3),
    )
    .await?;
    let output: RfkillOutput = serde_json::from_slice(&raw).context("invalid rfkill output")?;
    Ok(output
        .rfkilldevices
        .into_iter()
        .filter(|item| {
            RADIO_TYPES.contains(&item.kind.as_str())
                && item.hard == "unblocked"
                && (item.soft == "blocked" || item.soft == "unblocked")
        })
        .map(|item| {
            (
                format!("{}:{}", item.kind, item.device),
                (item.id, item.soft == "blocked"),
            )
        })
        .collect())
}

fn write_saved(path: &Path, names: &[String]) -> Result<()> {
    let parent = path.parent().context("missing radio state directory")?;
    let mut file = tempfile::NamedTempFile::new_in(parent)?;
    serde_json::to_writer(file.as_file_mut(), names)?;
    file.as_file().sync_all()?;
    file.persist(path)?;
    Ok(())
}

fn read_saved(path: &Path) -> Result<Option<Vec<String>>> {
    use rustix::fs::{Mode, OFlags, open};
    let fd = match open(
        path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK,
        Mode::empty(),
    ) {
        Ok(fd) => fd,
        Err(rustix::io::Errno::NOENT) => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    let file = fs::File::from(fd);
    ensure!(file.metadata()?.is_file(), "invalid saved radio state");
    let mut data = Vec::new();
    file.take(65537).read_to_end(&mut data)?;
    ensure!(data.len() <= 65536, "invalid saved radio state");
    Ok(Some(
        serde_json::from_slice(&data).context("invalid saved radio state")?,
    ))
}

async fn rfkill_change(enable: bool, ids: &[u64]) -> Result<()> {
    let action = if enable { "block" } else { "unblock" };
    let values = ids.iter().map(u64::to_string).collect::<Vec<_>>();
    let mut args = vec![action];
    args.extend(values.iter().map(String::as_str));
    command("rfkill", &args, Duration::from_secs(3))
        .await
        .map(|_| ())
}

async fn airplane(enable: bool, path: &Path) -> Result<()> {
    let devices = radios().await?;
    ensure!(!devices.is_empty(), "No available radios");
    let current = devices
        .iter()
        .filter_map(|(name, (_, blocked))| (!blocked).then_some(name.clone()))
        .collect::<Vec<_>>();
    let targets = if enable {
        if current.is_empty() {
            return Ok(());
        }
        write_saved(path, &current)?;
        current
    } else {
        if !current.is_empty() {
            return Ok(());
        }
        let saved = read_saved(path)?.unwrap_or_else(|| devices.keys().cloned().collect());
        let targets = devices
            .keys()
            .filter(|name| saved.iter().any(|saved_name| saved_name == *name))
            .cloned()
            .collect::<Vec<_>>();
        ensure!(!targets.is_empty(), "Previously active devices are gone");
        targets
    };
    let ids = targets
        .iter()
        .filter_map(|name| devices.get(name).map(|(id, _)| *id))
        .collect::<Vec<_>>();
    let result = async {
        rfkill_change(enable, &ids).await?;
        let after = radios().await?;
        ensure!(
            targets.iter().all(|name| after
                .get(name)
                .is_some_and(|(_, blocked)| *blocked == enable)),
            "Radio change was not confirmed"
        );
        Ok(())
    }
    .await;
    if let Err(error) = result {
        if let Ok(after) = radios().await {
            // Device numbers may be reassigned during hotplug.
            let changed = targets
                .iter()
                .filter_map(|name| after.get(name))
                .filter_map(|(id, blocked)| (*blocked == enable).then_some(*id))
                .collect::<Vec<_>>();
            if !changed.is_empty() {
                rfkill_change(!enable, &changed)
                    .await
                    .context("radio rollback failed")?;
            }
        }
        return Err(error);
    }
    if !enable {
        let _ = fs::remove_file(path);
    }
    Ok(())
}

async fn status() -> Value {
    let (vpn, radios) = tokio::join!(vpn(), radios());
    let airplane = radios.ok().and_then(|devices| {
        (!devices.is_empty()).then(|| devices.values().all(|(_, blocked)| *blocked))
    });
    json!({"vpn": vpn.unwrap_or(""), "airplane": airplane})
}

pub async fn run(action: &str, runtime: &Path) -> Result<Value> {
    let lock_path = runtime.join("rice-laptop-controls.lock");
    let lock = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32)
        .open(lock_path)?;
    rustix::fs::flock(&lock, rustix::fs::FlockOperation::NonBlockingLockExclusive)
        .context("laptop controls are busy")?;
    let state = runtime.join("rice-airplane.json");
    match action {
        "status" => {}
        "vpn-on" | "vpn-off" => {
            ensure!(
                matches!(vpn().await?, "online" | "off" | "connecting"),
                "Sign in to Tailscale"
            );
            command(
                "tailscale",
                &[if action == "vpn-on" { "up" } else { "down" }],
                Duration::from_secs(10),
            )
            .await?;
        }
        "airplane-on" | "airplane-off" => airplane(action == "airplane-on", &state).await?,
        _ => bail!("unknown laptop controls action"),
    }
    Ok(status().await)
}
