use anyhow::{Result, bail};
use rustix::fs::{OFlags, fcntl_getfl, fcntl_setfl};
use serde::Serialize;
use serde_json::{Value, json};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::future::poll_fn;
use std::io::{self, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::pin::Pin;
use std::time::Duration;
use tokio::io::{Interest, unix::AsyncFd};
use tokio::time::{Instant, sleep, timeout};
use zbus::export::futures_core::Stream;
use zbus::names::{OwnedUniqueName, WellKnownName};
use zbus::proxy::{Builder, CacheProperties, MethodFlags, SignalStream};
use zbus::zvariant::{
    DynamicDeserialize, DynamicType, OwnedObjectPath, OwnedValue, Value as DbusValue,
};
use zbus::{Connection, Message, Proxy};

const ROOT: &str = "org.mpris.MediaPlayer2";
const TRACK_LIST: &str = "org.mpris.MediaPlayer2.TrackList";
const PATH: &str = "/org/mpris/MediaPlayer2";
const NO_TRACK: &str = "/org/mpris/MediaPlayer2/TrackList/NoTrack";
const DBUS: &str = "org.freedesktop.DBus";
const DBUS_PATH: &str = "/org/freedesktop/DBus";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const MAX_TRACKS: usize = 200;
const INPUT_CHUNK: usize = 4096;
const TIMEOUT: Duration = Duration::from_secs(1);
const REFRESH: Duration = Duration::from_millis(80);
const OWNER_CHANGED: &str = "owner-changed";
const REQUEST_FAILED: &str = "request-failed";

type Properties = HashMap<String, OwnedValue>;
type QueueResult<T> = std::result::Result<T, &'static str>;

pub async fn run(args: &[&str]) -> Result<()> {
    let (name, expected_owner) = match args {
        ["probe", name] => (*name, None),
        ["watch", name, owner] => (*name, Some(*owner)),
        _ => bail!("expected media-queue probe NAME or watch NAME OWNER"),
    };
    if !name.starts_with("org.mpris.MediaPlayer2.") || WellKnownName::try_from(name).is_err() {
        return emit(name, "", None, "invalid-request", None);
    }

    let Ok(builder) = zbus::connection::Builder::session() else {
        return emit(name, "", None, "unavailable", None);
    };
    let Ok(bus) = builder.method_timeout(TIMEOUT).build().await else {
        return emit(name, "", None, "unavailable", None);
    };
    let dbus = proxy(&bus, DBUS, DBUS_PATH, DBUS).await?;
    let Ok(owner) = resolve_owner(&dbus, name).await else {
        return emit(name, "", None, "unavailable", None);
    };
    if let Some(expected) = expected_owner
        && owner.as_str() != expected
    {
        return emit(name, expected, None, OWNER_CHANGED, None);
    }

    let mut queue = MediaQueue {
        name,
        properties: proxy(&bus, owner.as_str().to_owned(), PATH, PROPERTIES).await?,
        track_list: proxy(&bus, owner.as_str().to_owned(), PATH, TRACK_LIST).await?,
        owner,
        dbus,
        shown: Vec::new(),
    };
    if expected_owner.is_some() {
        queue.watch().await
    } else {
        queue.reply(true, "", None).await?;
        Ok(())
    }
}

async fn proxy(
    bus: &Connection,
    destination: impl TryInto<zbus::names::BusName<'static>, Error: Into<zbus::Error>>,
    path: &'static str,
    interface: &'static str,
) -> zbus::Result<Proxy<'static>> {
    Builder::new(bus)
        .destination(destination)?
        .path(path)?
        .interface(interface)?
        .cache_properties(CacheProperties::No)
        .build()
        .await
}

async fn call<B, T>(proxy: &Proxy<'_>, method: &str, body: &B) -> QueueResult<T>
where
    B: Serialize + DynamicType,
    T: for<'de> DynamicDeserialize<'de>,
{
    match timeout(
        TIMEOUT,
        proxy.call_with_flags(method, MethodFlags::NoAutoStart.into(), body),
    )
    .await
    {
        Ok(Ok(Some(reply))) => Ok(reply),
        _ => Err(REQUEST_FAILED),
    }
}

async fn resolve_owner(dbus: &Proxy<'_>, name: &str) -> QueueResult<OwnedUniqueName> {
    call(dbus, "GetNameOwner", &(name,)).await
}

fn emit(
    name: &str,
    owner: &str,
    queue: Option<(bool, Vec<Value>)>,
    error: &str,
    request_id: Option<&Value>,
) -> Result<()> {
    let supported = queue.is_some();
    let (editable, tracks) = queue.unwrap_or_default();
    let mut reply = json!({
        "busName": name,
        "playerOwner": owner,
        "supported": supported,
        "editable": editable,
        "tracks": tracks,
        "error": error,
    });
    if let Some(id) = request_id.filter(|id| id.is_i64() || id.is_u64()) {
        reply["requestId"] = id.clone();
    }

    let mut stdout = io::stdout().lock();
    writeln!(stdout, "{reply}")?;
    stdout.flush()?;
    Ok(())
}

fn unvariant<'a, 'v>(mut value: &'a DbusValue<'v>) -> &'a DbusValue<'v> {
    while let DbusValue::Value(inner) = value {
        value = inner;
    }
    value
}

fn dbus_string<'a>(value: &'a DbusValue<'_>) -> Option<Cow<'a, str>> {
    match unvariant(value) {
        DbusValue::Str(value) => Some(Cow::Borrowed(value.as_str())),
        DbusValue::ObjectPath(value) => Some(Cow::Borrowed(value.as_str())),
        DbusValue::Signature(value) => Some(Cow::Owned(value.to_string())),
        _ => None,
    }
}

fn metadata_id(metadata: &Properties) -> Option<Cow<'_, str>> {
    dbus_string(metadata.get("mpris:trackid")?)
}

fn track_rows(ids: &[OwnedObjectPath], metadata: &[Properties]) -> Vec<Value> {
    let rows: HashMap<_, _> = metadata
        .iter()
        .take(MAX_TRACKS)
        .filter_map(|row| Some((metadata_id(row)?, row)))
        .collect();

    ids.iter()
        .map(|id| {
            let row = rows.get(id.as_str());
            let title: String = row
                .and_then(|row| row.get("xesam:title"))
                .and_then(|value| dbus_string(value))
                .map(|value| value.chars().take(320).collect())
                .unwrap_or_default();
            let artist = match row
                .and_then(|row| row.get("xesam:artist"))
                .map(|value| unvariant(value))
            {
                Some(DbusValue::Array(names)) => names
                    .inner()
                    .iter()
                    .take(8)
                    .filter_map(dbus_string)
                    .map(|name| name.chars().take(160).collect::<String>())
                    .collect::<Vec<_>>()
                    .join(", "),
                _ => String::new(),
            };
            json!({"trackId": id.as_str(), "title": title, "artist": artist})
        })
        .collect()
}

struct MediaQueue<'a> {
    name: &'a str,
    owner: OwnedUniqueName,
    dbus: Proxy<'static>,
    properties: Proxy<'static>,
    track_list: Proxy<'static>,
    shown: Vec<OwnedObjectPath>,
}

impl MediaQueue<'_> {
    async fn check_owner(&self) -> QueueResult<()> {
        if resolve_owner(&self.dbus, self.name).await.as_ref() != Ok(&self.owner) {
            return Err(OWNER_CHANGED);
        }
        Ok(())
    }

    async fn metadata(&self, ids: &[OwnedObjectPath]) -> QueueResult<Vec<Properties>> {
        call(&self.track_list, "GetTracksMetadata", &(ids,)).await
    }

    async fn tracks(&self, probe: bool) -> QueueResult<(Vec<OwnedObjectPath>, bool)> {
        self.check_owner().await?;
        let root: Properties = call(&self.properties, "GetAll", &(ROOT,)).await?;
        let advertised = matches!(
            root.get("HasTrackList").map(|value| unvariant(value)),
            Some(DbusValue::Bool(true))
        );
        let props: Properties = call(&self.properties, "GetAll", &(TRACK_LIST,))
            .await
            .map_err(|error| if advertised { error } else { "unsupported" })?;
        let Some(DbusValue::Array(tracks)) = props.get("Tracks").map(|value| unvariant(value))
        else {
            return Err("unsupported");
        };

        let mut seen = HashSet::new();
        let ids: Vec<_> = tracks
            .inner()
            .iter()
            .take(MAX_TRACKS)
            .filter_map(dbus_string)
            .filter(|path| path != NO_TRACK)
            .filter_map(|path| OwnedObjectPath::try_from(path.as_ref()).ok())
            .filter(|path| seen.insert(path.clone()))
            .collect();

        // VLC 3 may expose a functional TrackList while reporting HasTrackList=false.
        if probe && !advertised {
            let first = ids.first().ok_or("unsupported")?;
            let rows = self.metadata(std::slice::from_ref(first)).await?;
            if !rows
                .iter()
                .any(|row| metadata_id(row).as_deref() == Some(first.as_str()))
            {
                return Err("unsupported");
            }
        }
        let editable = advertised
            && matches!(
                props.get("CanEditTracks").map(|value| unvariant(value)),
                Some(DbusValue::Bool(true))
            );
        Ok((ids, editable))
    }

    async fn reply(
        &mut self,
        probe: bool,
        action_error: &str,
        request_id: Option<&Value>,
    ) -> Result<Option<&'static str>> {
        let current = async {
            let (ids, editable) = self.tracks(probe).await?;
            let rows = if probe || ids.is_empty() {
                Vec::new()
            } else {
                track_rows(&ids, &self.metadata(&ids).await?)
            };
            self.check_owner().await?;
            Ok((ids, editable, rows))
        }
        .await;

        match current {
            Ok((ids, editable, rows)) => {
                self.shown = ids;
                emit(
                    self.name,
                    self.owner.as_str(),
                    Some((editable, rows)),
                    action_error,
                    request_id,
                )?;
                Ok(None)
            }
            Err(mut error) => {
                if error != OWNER_CHANGED && self.check_owner().await.is_err() {
                    error = OWNER_CHANGED;
                }
                self.shown.clear();
                emit(self.name, self.owner.as_str(), None, error, request_id)?;
                Ok(Some(error))
            }
        }
    }

    async fn action(&self, request: &Value) -> QueueResult<()> {
        let request = request.as_object().ok_or("invalid-request")?;
        if request.get("busName").and_then(Value::as_str) != Some(self.name)
            || request.get("playerOwner").and_then(Value::as_str) != Some(self.owner.as_str())
        {
            return Err("stale-selection");
        }
        let method = match request.get("action").and_then(Value::as_str) {
            Some("remove") => "RemoveTrack",
            Some("goto") => "GoTo",
            _ => return Err("invalid-request"),
        };
        let track = request
            .get("trackId")
            .and_then(Value::as_str)
            .and_then(|id| self.shown.iter().find(|track| track.as_str() == id))
            .ok_or("invalid-request")?;
        let (ids, editable) = self.tracks(false).await?;
        if !editable {
            return Err("read-only");
        }
        if !ids.contains(track) {
            return Err("track-gone");
        }
        self.check_owner().await?;
        call(&self.track_list, method, &(track,)).await
    }

    async fn watch(&mut self) -> Result<()> {
        let mut owner_changed = self
            .dbus
            .receive_signal_with_args("NameOwnerChanged", &[(0, self.name)])
            .await?;
        let mut track_changed = self.track_list.receive_all_signals().await?;
        let mut root_properties = self
            .properties
            .receive_signal_with_args("PropertiesChanged", &[(0, ROOT)])
            .await?;
        let mut track_properties = self
            .properties
            .receive_signal_with_args("PropertiesChanged", &[(0, TRACK_LIST)])
            .await?;

        if self.reply(false, "", None).await?.is_some() {
            return Ok(());
        }
        let input = WatchInput::new()?;
        let mut chunk = [0u8; INPUT_CHUNK];
        let mut buffer = Vec::new();
        let mut refresh = std::pin::pin!(sleep(REFRESH));
        let mut pending = false;
        loop {
            tokio::select! {
                biased;
                signal = next_signal(&mut owner_changed) => {
                    let Some(signal) = signal else { break };
                    if let Ok((_, old, new)) = signal.body().deserialize::<(&str, &str, &str)>()
                        && old == self.owner.as_str()
                        && new != old
                    {
                        return emit(self.name, self.owner.as_str(), None, OWNER_CHANGED, None);
                    }
                }
                count = input.read(&mut chunk) => {
                    if count == 0 { break }
                    buffer.extend_from_slice(&chunk[..count]);
                    let mut lines = buffer.split(|byte| *byte == b'\n');
                    let tail = lines.next_back().unwrap_or_default();
                    if tail.len() > INPUT_CHUNK { break }
                    for line in lines {
                        let request = serde_json::from_slice::<Value>(line).unwrap_or(Value::Null);
                        let error = self.action(&request).await.err().unwrap_or_default();
                        if self.reply(false, error, request.get("requestId")).await? == Some(OWNER_CHANGED) {
                            return Ok(());
                        }
                    }
                    let consumed = buffer.len() - tail.len();
                    buffer.drain(..consumed);
                }
                _ = &mut refresh, if pending => {
                    pending = false;
                    if self.reply(false, "", None).await? == Some(OWNER_CHANGED) { break }
                }
                signal = async {
                    tokio::select! {
                        signal = next_signal(&mut track_changed) => signal,
                        signal = next_signal(&mut root_properties) => signal,
                        signal = next_signal(&mut track_properties) => signal,
                    }
                } => {
                    if signal.is_none() { break }
                    if !pending {
                        refresh.as_mut().reset(Instant::now() + REFRESH);
                        pending = true;
                    }
                }
            }
        }
        Ok(())
    }
}

async fn next_signal(stream: &mut SignalStream<'_>) -> Option<Message> {
    poll_fn(|context| Pin::new(&mut *stream).poll_next(context)).await
}

struct WatchInput {
    ready: Option<AsyncFd<OwnedFd>>,
    flags: OFlags,
}

impl WatchInput {
    fn new() -> io::Result<Self> {
        let fd = io::stdin().as_fd().try_clone_to_owned()?;
        let flags = fcntl_getfl(&fd)?;
        // SAFETY: AsyncFd owns the duplicate descriptor for the registration's lifetime.
        let ready = match unsafe { AsyncFd::register_with_interest(fd, Interest::READABLE) } {
            Ok(ready) => {
                fcntl_setfl(ready.get_ref(), flags | OFlags::NONBLOCK)?;
                Some(ready)
            }
            Err(error) => {
                let (_, error) = error.into_parts();
                if error.raw_os_error() != Some(rustix::io::Errno::PERM.raw_os_error()) {
                    return Err(error);
                }
                // Regular files and /dev/null are ready to read without an epoll registration.
                None
            }
        };
        Ok(Self { ready, flags })
    }

    async fn read(&self, chunk: &mut [u8]) -> usize {
        let Some(fd) = &self.ready else {
            return rustix::io::read(io::stdin(), chunk).unwrap_or_default();
        };
        loop {
            let Ok(mut ready) = fd.readable().await else {
                return 0;
            };
            if ready.ready().is_read_closed() || ready.ready().is_error() {
                return 0;
            }
            if let Ok(result) = ready
                .try_io(|fd| rustix::io::read(fd.get_ref(), &mut *chunk).map_err(io::Error::from))
            {
                return result.unwrap_or_default();
            }
        }
    }
}

impl Drop for WatchInput {
    fn drop(&mut self) {
        if let Some(fd) = &self.ready {
            let _ = fcntl_setfl(fd.get_ref(), self.flags);
        }
    }
}
