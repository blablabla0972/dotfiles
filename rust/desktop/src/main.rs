mod calendar;
mod capture;
mod capture_result;
mod controls;
mod displays;
mod events;
mod file_policy;
mod file_tray;
mod laptop_controls;
mod media_queue;
mod notifications;
mod preferences;
mod session_restore;
mod settings_store;
mod wallpaper;
mod window_layout;

use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::env;
use std::fs::{self, DirBuilder, OpenOptions};
use std::os::linux::net::SocketAddrExt;
use std::os::unix::fs::{DirBuilderExt, FileTypeExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::net::{SocketAddr, UnixDatagram};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{UnixListener, UnixStream};
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::{OnceCell, Semaphore, broadcast, mpsc};
use tokio::time::timeout;
use zbus::Connection;

const MAX_REQUEST: u64 = 32_768;
const MAX_REPLY: u64 = 131_072;
const IO_TIMEOUT: Duration = Duration::from_secs(3);

type Events = broadcast::Sender<Arc<Value>>;

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Request {
    op: String,
    #[serde(default)]
    args: Vec<String>,
}

struct Desktop {
    session: Connection,
    system: OnceCell<Connection>,
    notifications: OnceCell<bool>,
    events: Events,
    watcher: Option<events::FileWatcher>,
    video: wallpaper::Video,
}

fn runtime() -> Result<PathBuf> {
    let dir = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").context("XDG_RUNTIME_DIR is unset")?);
    ensure!(dir.is_absolute(), "invalid XDG_RUNTIME_DIR");
    Ok(dir)
}

fn config() -> Result<PathBuf> {
    if let Some(dir) = env::var_os("XDG_CONFIG_HOME").filter(|dir| !dir.is_empty()) {
        return Ok(dir.into());
    }
    Ok(PathBuf::from(env::var_os("HOME").context("HOME is unset")?).join(".config"))
}

fn emit(events: &Events, value: Value) {
    let _ = events.send(Arc::new(value));
}

async fn read_frame<R: AsyncBufReadExt + Unpin>(reader: &mut R, max: u64) -> Result<Vec<u8>> {
    let mut line = Vec::new();
    reader.take(max + 1).read_until(b'\n', &mut line).await?;
    ensure!(line.len() as u64 <= max, "IPC frame too large");
    ensure!(
        line.is_empty() || line.ends_with(b"\n"),
        "incomplete IPC frame"
    );
    Ok(line)
}

async fn send<W: AsyncWriteExt + Unpin>(writer: &mut W, value: &impl Serialize) -> Result<()> {
    let mut line = serde_json::to_vec(value)?;
    line.push(b'\n');
    timeout(IO_TIMEOUT, writer.write_all(&line)).await??;
    Ok(())
}

impl Desktop {
    async fn call(&self, request: &Request) -> Result<Value> {
        let args = request.args.iter().map(String::as_str).collect::<Vec<_>>();
        let args = args.as_slice();
        match request.op.as_str() {
            "status" if args.is_empty() => Ok(json!({
                "notifications": self.notifications.get().copied().unwrap_or(false),
                "watch": self.watcher.as_ref().is_some_and(events::FileWatcher::active),
            })),
            "bluetooth" | "power" => {
                let system = self.system.get_or_try_init(Connection::system).await?;
                if request.op == "bluetooth" {
                    controls::bluetooth(system, args).await
                } else {
                    controls::power(system, args).await
                }
            }
            "media" => controls::media(&self.session, args).await,
            "audio" => controls::audio(args).await,
            "wallpaper" => self.video.call(args).await,
            "ui" if args == ["launcher"] => {
                ensure!(
                    self.events
                        .send(Arc::new(json!({"event": "ui", "action": args[0]})))
                        .is_ok(),
                    "Rice Shell is disconnected"
                );
                Ok(Value::Null)
            }
            _ => bail!("unknown desktop operation"),
        }
    }

    async fn client(&self, stream: UnixStream) -> Result<()> {
        let (reader, mut writer) = stream.into_split();
        let mut reader = BufReader::new(reader);
        let frame = timeout(IO_TIMEOUT, read_frame(&mut reader, MAX_REQUEST)).await??;
        if frame.is_empty() {
            return Ok(());
        }
        let request: Request = serde_json::from_slice(&frame)?;
        if request.op != "subscribe" {
            let result = timeout(Duration::from_secs(35), self.call(&request)).await;
            let reply = match result {
                Ok(Ok(data)) => json!({"ok": true, "data": data}),
                Ok(Err(error)) => json!({"ok": false, "error": error.to_string()}),
                Err(_) => json!({"ok": false, "error": "operation timed out"}),
            };
            return send(&mut writer, &reply).await;
        }

        let mut events = self.events.subscribe();
        let wants_notifications = match request.args.as_slice() {
            [mode] if mode == "notifications" => true,
            [] => false,
            _ => bail!("invalid subscription options"),
        };
        let owns_notifications = if wants_notifications {
            *self
                .notifications
                .get_or_try_init(|| notifications::register(&self.session, self.events.clone()))
                .await?
        } else {
            false
        };
        let snapshot = if owns_notifications {
            Some(notifications::snapshot(&self.session).await?)
        } else {
            None
        };
        send(
            &mut writer,
            &json!({
                "event": "ready", "notifications": owns_notifications,
                "daemonEpoch": snapshot.as_ref().map(|item| item.0.as_str()).unwrap_or(""),
                "watch": self.watcher.as_ref().is_some_and(events::FileWatcher::active),
            }),
        )
        .await?;
        let watermark = if owns_notifications {
            let (epoch, sequence, entries) = snapshot.expect("notification snapshot exists");
            send(
                &mut writer,
                &json!({"event":"notification-snapshot", "phase":"begin", "epoch":epoch}),
            )
            .await?;
            for entry in entries {
                send(&mut writer, &entry).await?;
            }
            send(
                &mut writer,
                &json!({"event":"notification-snapshot", "phase":"end", "epoch":epoch}),
            )
            .await?;
            sequence
        } else {
            0
        };
        // The reader survives event delivery while a request frame is incomplete.
        let (ack_tx, mut ack_rx) = mpsc::channel(16);
        let actions = async move {
            loop {
                let frame = read_frame(&mut reader, MAX_REQUEST).await?;
                if frame.is_empty() {
                    return Ok(());
                }
                let request: Request = serde_json::from_slice(&frame)?;
                ensure!(
                    request.op == "notification" && owns_notifications,
                    "invalid subscription command"
                );
                let args = request.args.iter().map(String::as_str).collect::<Vec<_>>();
                let result = timeout(IO_TIMEOUT, notifications::ui(&self.session, &args)).await;
                let ok = matches!(result, Ok(Ok(_)));
                if let [operation, id, revision, generation, _tail @ ..] = args.as_slice() {
                    let _ = ack_tx.send(json!({"event":"notification-result", "id": id.parse::<u32>().ok(), "deliveryRevision": revision.parse::<u64>().ok(), "generation": generation.parse::<u64>().ok(), "operation": operation, "ok": ok})).await;
                }
            }
        };
        tokio::pin!(actions);
        loop {
            tokio::select! {
                item = events.recv() => {
                    let item = item?;
                    if item["sequence"].as_u64().is_none_or(|seq| seq > watermark) {
                        send(&mut writer, item.as_ref()).await?;
                    }
                }
                Some(ack) = ack_rx.recv() => send(&mut writer, &ack).await?,
                result = &mut actions => return result,
            }
        }
    }
}

async fn daemon() -> Result<()> {
    let dir = runtime()?.join("rice-desktop");
    match DirBuilder::new().mode(0o700).create(&dir) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
        Err(error) => return Err(error.into()),
    }
    let info = dir.symlink_metadata()?;
    ensure!(
        info.is_dir() && info.permissions().mode() & 0o077 == 0,
        "unsafe desktop runtime directory"
    );

    let lock = OpenOptions::new()
        .write(true)
        .create(true)
        .mode(0o600)
        .truncate(false)
        .open(dir.join("lock"))?;
    rustix::fs::flock(&lock, rustix::fs::FlockOperation::NonBlockingLockExclusive)
        .context("rice-desktop is already running")?;
    let path = dir.join("socket");
    match path.symlink_metadata() {
        Ok(info) if info.file_type().is_socket() => fs::remove_file(&path)?,
        Ok(_) => bail!("refusing to replace {}", path.display()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error.into()),
    }

    let (events, _) = broadcast::channel(64);
    let session = Connection::session().await?;
    let watcher = events::FileWatcher::start(&config()?, events.clone())
        .inspect_err(|error| eprintln!("rice-desktop: config watch unavailable: {error}"))
        .ok();
    let desktop = Arc::new(Desktop {
        session,
        system: OnceCell::new(),
        notifications: OnceCell::new(),
        events,
        watcher,
        video: wallpaper::Video::default(),
    });
    let listener = UnixListener::bind(&path)?;
    fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
    let mut term = signal(SignalKind::terminate())?;
    let slots = Arc::new(Semaphore::new(32));
    if let Some(socket) = env::var_os("NOTIFY_SOCKET") {
        let address = match socket.as_encoded_bytes().strip_prefix(b"@") {
            Some(name) => SocketAddr::from_abstract_name(name)?,
            None => SocketAddr::from_pathname(socket)?,
        };
        UnixDatagram::unbound()?.send_to_addr(b"READY=1", &address)?;
    }
    loop {
        tokio::select! {
            _ = term.recv() => break,
            _ = tokio::signal::ctrl_c() => break,
            stream = listener.accept() => {
                let (stream, _) = stream?;
                let Ok(slot) = slots.clone().try_acquire_owned() else { continue };
                let desktop = desktop.clone();
                tokio::spawn(async move {
                    let _slot = slot;
                    let _ = desktop.client(stream).await;
                });
            }
        }
    }
    fs::remove_file(path)?;
    Ok(())
}

async fn call(op: String, args: Vec<String>) -> Result<()> {
    let mut stream = UnixStream::connect(runtime()?.join("rice-desktop/socket")).await?;
    send(&mut stream, &Request { op, args }).await?;
    let line = timeout(
        Duration::from_secs(40),
        read_frame(&mut BufReader::new(stream), MAX_REPLY),
    )
    .await??;
    let reply: Value = serde_json::from_slice(&line)?;
    ensure!(
        reply["ok"] == true,
        "{}",
        reply["error"]
            .as_str()
            .unwrap_or("backend returned an invalid reply")
    );
    if !reply["data"].is_null() {
        println!("{}", reply["data"]);
    }
    Ok(())
}

fn text_args(args: impl Iterator<Item = std::ffi::OsString>) -> Result<Vec<String>> {
    args.map(|arg| {
        arg.into_string()
            .map_err(|_| anyhow::anyhow!("arguments must be UTF-8"))
    })
    .collect()
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    let mut args = env::args_os().skip(1);
    match args.next().as_deref().and_then(|s| s.to_str()) {
        Some(
            mode @ ("session-restore" | "session-save" | "session-checkpoint" | "session-capture"),
        ) => {
            use std::process::ExitCode;
            let args = text_args(args)?;
            let flag = match (mode, args.as_slice()) {
                ("session-restore", []) => "",
                ("session-restore", [flag]) if flag == "--protocol" => {
                    println!("rice-session-restore-v1");
                    return Ok(());
                }
                ("session-restore", [flag]) if flag.starts_with("--") => flag,
                ("session-save", [action]) if action == "prepare" => "--prepare",
                ("session-save", [action]) if action == "skip" => "--skip",
                ("session-save", [action]) if action == "cancel" => "--cancel",
                ("session-checkpoint", []) => "--checkpoint",
                ("session-capture", []) => "--capture",
                _ => std::process::exit(2),
            };
            let code = session_restore::run(flag).await;
            if code != ExitCode::SUCCESS {
                std::process::exit(if code == ExitCode::FAILURE { 1 } else { 2 });
            }
            Ok(())
        }
        Some("daemon") if args.next().is_none() => daemon().await,
        Some("calendar") if args.next().is_none() => {
            println!("{}", calendar::run());
            Ok(())
        }
        Some("capture-result") => capture_result::run(&text_args(args)?).await,
        Some("preferences") => {
            let args = text_args(args)?;
            let action = match args.as_slice() {
                [action] => action,
                _ => "",
            };
            println!("{}", preferences::run(action));
            Ok(())
        }
        Some("file-tray") => file_tray::run(&text_args(args)?).await,
        Some("media-queue") => {
            let args = text_args(args)?;
            let args = args.iter().map(String::as_str).collect::<Vec<_>>();
            media_queue::run(&args).await
        }
        Some("displays") => displays::run(&text_args(args)?).await,
        Some("window-layout") => {
            let args = text_args(args)?;
            let action = match args.as_slice() {
                [action] => action,
                _ => "",
            };
            println!("{}", window_layout::run(action).await);
            Ok(())
        }
        Some("laptop-controls") => {
            let action = args.next().context("missing laptop controls action")?;
            ensure!(args.next().is_none(), "laptop-controls accepts one action");
            let action = action
                .into_string()
                .map_err(|_| anyhow::anyhow!("action must be UTF-8"))?;
            println!("{}", laptop_controls::run(&action, &runtime()?).await?);
            Ok(())
        }
        Some("capture") => {
            let mode = args.next().unwrap_or_else(|| "region".into());
            ensure!(args.next().is_none(), "capture accepts one mode");
            capture::run(&mode, &runtime()?).await
        }
        Some("call") => {
            let args = text_args(args)?;
            let (op, args) = args.split_first().context("missing operation")?;
            call(op.clone(), args.to_vec()).await
        }
        Some("help" | "--help") => {
            println!(
                "rice-desktop daemon | capture-result OP | calendar | preferences OP | file-tray [--once] | displays OP [TOKEN] | window-layout OP | laptop-controls ACTION | media-queue probe|watch NAME [OWNER] | session-restore [--capture|--checkpoint|--prepare|--skip|--cancel] | session-capture | session-checkpoint | session-save OP | capture [region|full] | call OP [ARGS...]"
            );
            Ok(())
        }
        _ => bail!(
            "usage: rice-desktop daemon | capture-result OP | calendar | preferences OP | file-tray [--once] | displays OP [TOKEN] | window-layout OP | laptop-controls ACTION | media-queue probe|watch NAME [OWNER] | session-restore [--capture|--checkpoint|--prepare|--skip|--cancel] | session-capture | session-checkpoint | session-save OP | capture [region|full] | call OP [ARGS...]"
        ),
    }
}

fn validate_file(path: &str) -> Result<&Path> {
    let path = Path::new(path);
    ensure!(
        path.is_absolute() && path.is_file(),
        "expected an existing absolute file"
    );
    Ok(path)
}
