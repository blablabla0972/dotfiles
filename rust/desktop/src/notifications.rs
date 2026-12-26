use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::sync::Mutex;
use tokio::task::AbortHandle;
use zbus::fdo::{self, RequestNameFlags};
use zbus::message::Header;
use zbus::names::{BusName, OwnedUniqueName};
use zbus::object_server::SignalEmitter;
use zbus::zvariant::OwnedValue;
use zbus::{Connection, interface};

use crate::{Events, emit};

const NAME: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";

struct Entry {
    payload: Value,
    sender: OwnedUniqueName,
    timer: Option<AbortHandle>,
    replied: bool,
    resident: bool,
}

impl Drop for Entry {
    fn drop(&mut self) {
        if let Some(timer) = &self.timer {
            timer.abort();
        }
    }
}

struct State {
    epoch: String,
    sequence: u64,
    last_id: u32,
    entries: BTreeMap<u32, Entry>,
}

struct Notifications {
    state: Arc<Mutex<State>>,
    events: Events,
}

#[interface(name = "org.freedesktop.Notifications")]
impl Notifications {
    fn get_capabilities(&self) -> Vec<&'static str> {
        vec!["actions", "body", "persistence", "inline-reply"]
    }

    fn get_server_information(&self) -> (&'static str, &'static str, &'static str, &'static str) {
        ("Rice Shell", "Rice", env!("CARGO_PKG_VERSION"), "1.2")
    }

    #[allow(clippy::too_many_arguments)]
    async fn notify(
        &self,
        app_name: &str,
        replaces_id: u32,
        app_icon: &str,
        summary: &str,
        body: &str,
        actions: Vec<String>,
        hints: HashMap<String, OwnedValue>,
        expire_timeout: i32,
        #[zbus(header)] header: Header<'_>,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<u32> {
        let sender = header
            .sender()
            .map(|name| name.to_owned().into())
            .ok_or_else(|| fdo::Error::Failed("missing notification sender".to_owned()))?;
        let mut state = self.state.lock().await;
        let id = if replaces_id != 0 && state.entries.contains_key(&replaces_id) {
            replaces_id
        } else {
            if state.entries.len() >= 256 {
                return Err(fdo::Error::LimitsExceeded(
                    "too many active notifications".into(),
                ));
            }
            loop {
                state.last_id = 1 + state.last_id % (i32::MAX as u32 - 1);
                if !state.entries.contains_key(&state.last_id) {
                    break state.last_id;
                }
            }
        };
        state.sequence += 1;
        let revision = state.sequence;
        let actions = actions
            .chunks(2)
            .take(32)
            .filter(|pair| pair.len() == 2 && !pair[0].is_empty() && pair[0].len() <= 128)
            .map(|pair| json!({ "identifier": &pair[0], "text": truncate(&pair[1], 200) }))
            .collect::<Vec<_>>();
        let hint = |key| {
            hints
                .get(key)
                .and_then(|value| <&str>::try_from(value).ok())
                .unwrap_or("")
        };
        let has_reply = actions
            .iter()
            .any(|action| action["identifier"] == "inline-reply");
        let payload = json!({
            "id": id, "deliveryRevision": revision, "appName": truncate(app_name, 200),
            "appIcon": truncate(app_icon, 1024), "summary": truncate(summary, 512),
            "body": truncate(body, 4096), "actions": actions,
            "expireTimeout": expire_timeout, "lastGeneration": false,
            "desktopEntry": truncate(hint("desktop-entry"), 200),
            "urgency": hints.get("urgency").and_then(|value| u8::try_from(value).ok()).unwrap_or(1),
            "hasInlineReply": has_reply, "inlineReplyPlaceholder": truncate(hint("inline-reply-placeholder"), 200),
        });
        let duration = if expire_timeout < 0 {
            5000
        } else {
            expire_timeout as u64
        };
        let timer = if duration > 0 {
            let state = self.state.clone();
            let events = self.events.clone();
            let emitter = emitter.into_owned();
            Some(
                tokio::spawn(async move {
                    tokio::time::sleep(Duration::from_millis(duration)).await;
                    let mut state = state.lock().await;
                    if !current(&state, id, revision) {
                        return;
                    }
                    if let Some(entry) = state.entries.get_mut(&id) {
                        entry.timer = None;
                    }
                    let _ = finish(&mut state, &events, &emitter, id, 1).await;
                })
                .abort_handle(),
            )
        } else {
            None
        };
        state.entries.insert(
            id,
            Entry {
                payload: payload.clone(),
                sender,
                timer,
                replied: false,
                resident: hints
                    .get("resident")
                    .and_then(|value| bool::try_from(value).ok())
                    .unwrap_or(false),
            },
        );
        emit(
            &self.events,
            json!({"event": "notification", "sequence": revision, "notification": payload}),
        );
        Ok(id)
    }

    async fn close_notification(
        &self,
        id: u32,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        finish(&mut *self.state.lock().await, &self.events, &emitter, id, 3)
            .await
            .map_err(fdo::Error::ZBus)
    }

    #[zbus(signal)]
    async fn notification_closed(
        emitter: &SignalEmitter<'_>,
        id: u32,
        reason: u32,
    ) -> zbus::Result<()>;

    #[zbus(signal)]
    async fn action_invoked(emitter: &SignalEmitter<'_>, id: u32, action: &str)
    -> zbus::Result<()>;

    #[zbus(signal)]
    async fn notification_replied(
        emitter: &SignalEmitter<'_>,
        id: u32,
        text: &str,
    ) -> zbus::Result<()>;
}

fn truncate(text: &str, limit: usize) -> &str {
    text.char_indices()
        .nth(limit)
        .map_or(text, |(offset, _)| &text[..offset])
}

fn current(state: &State, id: u32, revision: u64) -> bool {
    state
        .entries
        .get(&id)
        .is_some_and(|entry| entry.payload["deliveryRevision"] == revision)
}

async fn finish(
    state: &mut State,
    events: &Events,
    emitter: &SignalEmitter<'_>,
    id: u32,
    reason: u32,
) -> zbus::Result<()> {
    if state.entries.remove(&id).is_some() {
        state.sequence += 1;
        emit(
            events,
            json!({"event": "notification-closed", "sequence": state.sequence, "id": id}),
        );
        Notifications::notification_closed(emitter, id, reason).await?;
    }
    Ok(())
}

pub async fn register(bus: &Connection, events: Events) -> Result<bool> {
    let seed = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis();
    let state = State {
        epoch: format!("{}-{}", seed, std::process::id()),
        sequence: 0,
        last_id: (seed % (i32::MAX as u128 - 1)) as u32,
        entries: BTreeMap::new(),
    };
    bus.object_server()
        .at(
            PATH,
            Notifications {
                state: Arc::new(Mutex::new(state)),
                events,
            },
        )
        .await?;
    match bus
        .request_name_with_flags(NAME, RequestNameFlags::DoNotQueue.into())
        .await
    {
        Ok(_) => Ok(true),
        Err(zbus::Error::NameTaken) => Ok(false),
        Err(error) => Err(error.into()),
    }
}

pub async fn snapshot(bus: &Connection) -> Result<(String, u64, Vec<Value>)> {
    let interface = bus
        .object_server()
        .interface::<_, Notifications>(PATH)
        .await?;
    let server = interface.get().await;
    let state = server.state.lock().await;
    let entries = state.entries.values().map(|entry| {
        json!({"event": "notification", "restored": true, "notification": entry.payload, "replied": entry.replied})
    }).collect();
    Ok((state.epoch.clone(), state.sequence, entries))
}

pub async fn ui(bus: &Connection, args: &[&str]) -> Result<Value> {
    let [operation, id, revision, rest @ ..] = args else {
        bail!("invalid notification action");
    };
    let id = id.parse()?;
    let revision = revision.parse()?;
    // Generation is optional. Only the wire shapes emitted by the shell consume it.
    let consumes_generation = match *operation {
        "reply" | "action" => rest.len() == 2,
        "dismiss" => rest.len() == 1,
        _ => false,
    };
    let tail = if consumes_generation {
        &rest[1..]
    } else {
        rest
    };
    let interface = bus
        .object_server()
        .interface::<_, Notifications>(PATH)
        .await?;
    let server = interface.get().await;
    let mut state = server.state.lock().await;
    ensure!(current(&state, id, revision), "notification changed");
    let entry = state.entries.get_mut(&id).context("notification closed")?;
    let emitter = interface.signal_emitter();
    match (*operation, tail) {
        ("dismiss", []) => finish(&mut state, &server.events, emitter, id, 2).await?,
        ("action", [action]) if *action != "inline-reply" => {
            ensure!(
                entry.payload["actions"]
                    .as_array()
                    .is_some_and(|actions| actions
                        .iter()
                        .any(|item| item["identifier"] == *action)),
                "unknown notification action"
            );
            Notifications::action_invoked(emitter, id, action).await?;
            if !entry.resident {
                finish(&mut state, &server.events, emitter, id, 2).await?;
            }
        }
        ("reply", [text]) => {
            ensure!(
                entry.payload["hasInlineReply"] == true && !entry.replied,
                "reply unavailable"
            );
            ensure!(
                !text.trim().is_empty()
                    && !text.contains('\0')
                    && text.encode_utf16().count() <= 4096,
                "invalid notification reply"
            );
            let dest = BusName::Unique(entry.sender.inner().clone());
            let directed = emitter.to_owned().set_destination(dest);
            Notifications::notification_replied(&directed, id, text).await?;
            entry.replied = true;
            if !entry.resident {
                finish(&mut state, &server.events, emitter, id, 2).await?;
            }
        }
        _ => bail!("unknown notification action"),
    }
    Ok(Value::Null)
}

#[cfg(test)]
mod tests {
    use super::truncate;

    #[test]
    fn truncate_keeps_utf8_boundaries() {
        assert_eq!(truncate("Tiếng Việt", 5), "Tiếng");
        assert_eq!(truncate("abc", 9), "abc");
    }
}
