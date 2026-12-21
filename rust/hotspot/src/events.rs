use super::*;
use futures_util::StreamExt;
use std::sync::{
    Arc,
    atomic::{AtomicU64, Ordering},
};
use tokio::sync::mpsc;
use zbus::{MatchRule, Message, MessageStream, message::Type};

const BUS: &str = "org.freedesktop.DBus";
const RADIO_KEYS: &[&str] = &[
    "NetworkingEnabled",
    "WirelessEnabled",
    "WirelessHardwareEnabled",
    "ActiveConnections",
    "Devices",
];

// Keep consuming the stream during long requests. A radio-off decision must also see
// transitions that vanished between two GetAll replies.
#[derive(Default, Clone)]
pub struct RadioChanges {
    risk: Arc<AtomicU64>,
    signals: Arc<AtomicU64>,
    start: (u64, u64),
}

impl RadioChanges {
    fn now(&self) -> (u64, u64) {
        (
            self.risk.load(Ordering::SeqCst),
            self.signals.load(Ordering::SeqCst),
        )
    }
    pub fn begin(&self) -> Self {
        Self {
            start: self.now(),
            ..self.clone()
        }
    }
    pub fn unchanged(&self) -> bool {
        let (risk, signals) = self.now();
        risk == self.start.0 && signals.wrapping_sub(self.start.1) < 64
    }
    fn observe(&self, risky: bool) {
        self.signals.fetch_add(1, Ordering::SeqCst);
        if risky {
            self.risk.fetch_add(1, Ordering::SeqCst);
        }
    }
}

fn relevant(msg: &Message, radio: &RadioChanges) -> bool {
    let hdr = msg.header();
    let (Some(path), Some(iface), Some(member)) = (hdr.path(), hdr.interface(), hdr.member())
    else {
        return false;
    };
    let path = path.as_str();
    match (iface.as_str(), member.as_str()) {
        (BUS, "NameOwnerChanged") => {
            if hdr.sender().is_none_or(|n| n.as_str() != BUS) || path != "/org/freedesktop/DBus" {
                return false;
            }
            radio.observe(true);
            true
        }
        (PROFILE_IFACE, "Updated" | "Removed") => true,
        (SETTINGS_IFACE, "NewConnection" | "ConnectionRemoved") => path == SETTINGS_PATH,
        (NM, "CheckPermissions" | "StateChanged" | "DeviceAdded" | "DeviceRemoved") => {
            path == NM_PATH
        }
        (DEVICE_IFACE | ACTIVE_IFACE, "StateChanged") => true,
        (PROPS_IFACE, "PropertiesChanged") => {
            let Ok((changed, props, invalidated)) =
                msg.body().deserialize::<(String, Props, Vec<String>)>()
            else {
                return false;
            };
            let keys: &[&str] = match changed.as_str() {
                NM if path == NM_PATH => {
                    radio.observe(
                        invalidated.iter().any(|k| RADIO_KEYS.contains(&k.as_str()))
                            || (props.contains_key("WirelessEnabled")
                                && boolean(&props, "WirelessEnabled") != Some(true))
                            || RADIO_KEYS
                                .iter()
                                .any(|k| *k != "WirelessEnabled" && props.contains_key(*k)),
                    );
                    RADIO_KEYS
                }
                SETTINGS_IFACE if path == SETTINGS_PATH => &["CanModify", "Connections"],
                DEVICE_IFACE if path.starts_with("/org/freedesktop/NetworkManager/Devices/") => {
                    &["State", "ActiveConnection", "Managed", "DeviceType"]
                }
                WIFI_IFACE if path.starts_with("/org/freedesktop/NetworkManager/Devices/") => {
                    &["Mode", "WirelessCapabilities"]
                }
                ACTIVE_IFACE
                    if path.starts_with("/org/freedesktop/NetworkManager/ActiveConnection/") =>
                {
                    &["State", "Default", "Default6", "Devices", "Uuid", "Type"]
                }
                _ => return false,
            };
            keys.iter().any(|key| props.contains_key(*key))
        }
        _ => false,
    }
}

async fn listen(conn: &Connection, radio: RadioChanges) -> Result<mpsc::Receiver<()>> {
    let changes = MatchRule::builder()
        .msg_type(Type::Signal)
        .sender(NM)?
        .path_namespace(NM_PATH)?
        .build();
    let owners = MatchRule::builder()
        .msg_type(Type::Signal)
        .sender(BUS)?
        .path("/org/freedesktop/DBus")?
        .interface(BUS)?
        .member("NameOwnerChanged")?
        .add_arg(NM)?
        .build();
    let mut stream = futures_util::stream::select(
        MessageStream::for_match_rule(changes, conn, None).await?,
        MessageStream::for_match_rule(owners, conn, None).await?,
    );
    let (tx, rx) = mpsc::channel(1);
    tokio::spawn(async move {
        while let Some(Ok(signal)) = stream.next().await {
            if relevant(&signal, &radio) {
                let _ = tx.try_send(());
            }
        }
        radio.observe(true);
    });
    Ok(rx)
}

fn emit(value: &Value) -> std::io::Result<()> {
    let mut stdout = std::io::stdout().lock();
    writeln!(stdout, "{}", rice_io::encode(value, true, true))?;
    stdout.flush()
}

pub async fn run(conn: &Connection) -> Result<()> {
    use tokio::io::AsyncReadExt;
    let radio = RadioChanges::default();
    let mut changes = listen(conn, radio.clone()).await?;
    let mut stdin = tokio::io::stdin();
    let mut chunk = [0u8; 4096];
    let mut buffer = Vec::new();
    let status = json!({"op":"status"});
    emit(&handle(conn, &status, &radio).await)?;
    let timer = sleep(Duration::ZERO);
    tokio::pin!(timer);
    let mut pending = false;
    let too_large = json!({"ok":false,"error":"Hotspot request is too large."});
    loop {
        tokio::select! {
            _ = &mut timer, if pending => {
                pending=false;
                emit(&handle(conn,&status,&radio).await)?;
            },
            event = changes.recv() => {
                if event.is_none() {return Err(anyhow!("system bus disconnected"))}
                if !pending {
                    pending=true;
                    timer.as_mut().reset(Instant::now()+Duration::from_millis(150));
                }
            },
            bytes = stdin.read(&mut chunk) => {
                let size=bytes?;
                if size==0 {return Ok(())}
                buffer.extend_from_slice(&chunk[..size]);
                if buffer.len()>8192 && !buffer.contains(&b'\n') {
                    buffer.clear();
                    emit(&too_large)?;
                    continue
                }
                let mut offset=0;
                while let Some(len)=buffer[offset..].iter().position(|&b|b==b'\n') {
                    let line=&buffer[offset..offset+len];
                    offset+=len+1;
                    if len>8192 {emit(&too_large)?;continue;}
                    match serde_json::from_slice::<Value>(line) {
                        Ok(request) if request.is_object()=>emit(&handle(conn,&request,&radio).await)?,
                        _=>emit(&json!({"ok":false,"error":"Invalid hotspot request."}))?,
                    }
                }
                buffer.drain(..offset);
            }
        }
    }
}

pub async fn main() -> Result<()> {
    let connect = async {
        zbus::connection::Builder::system()?
            .method_timeout(Duration::from_secs(8))
            .build()
            .await
    };
    let conn = match connect.await {
        Ok(c) => c,
        Err(e) => {
            emit(&unavailable(
                "GIO D-Bus support or the NetworkManager system bus is unavailable.",
            ))?;
            return Err(e.into());
        }
    };
    run(&conn).await
}
