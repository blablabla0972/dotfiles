use crate::settings_store::{self as store, Issue, LIMIT, Member, Result};
use serde_json::{Map, Value, json};
use std::ffi::OsStr;
use std::fs::File;
use std::io::{self, BufRead, Read};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio::process::Command;
use tokio::time::{Instant, sleep, timeout};

const FILENAME: &str = "window-layout.conf";
const PENDING: &str = "display-preview.json";
const HOOK: &str = "package.loaded[\"config.rice-settings-window-layout\"]";
const UNAVAILABLE: Issue = Issue::Invalid("layout_unavailable");
const COMPOSITOR: Issue = Issue::Invalid("compositor_unavailable");
const EFFECTS: [(&str, &str, &str); 4] = [
    ("rounding", "decoration:rounding", "int"),
    ("blur", "decoration:blur:enabled", "bool"),
    ("shadows", "decoration:shadow:enabled", "bool"),
    ("animation", "animations:enabled", "bool"),
];

fn valid(layout: &Value) -> bool {
    layout.as_object().is_some_and(|layout| layout.len() == 3)
        && layout["border"].as_u64().is_some_and(|border| border <= 12)
        && ["inner", "outer"].into_iter().all(|key| {
            layout[key].as_array().is_some_and(|gaps| {
                gaps.len() == 4
                    && gaps
                        .iter()
                        .all(|gap| gap.as_u64().is_some_and(|gap| gap <= 40))
            })
        })
}

fn encode(layout: Option<&Value>) -> String {
    let Some(layout) = layout else {
        return String::new();
    };
    let gaps = |key: &str| {
        layout[key]
            .as_array()
            .expect("validated layout")
            .iter()
            .map(Value::to_string)
            .collect::<Vec<_>>()
            .join(" ")
    };
    format!(
        "gaps_in {}\ngaps_out {}\nborder_size {}\n",
        gaps("inner"),
        gaps("outer"),
        layout["border"]
    )
}

fn digits(value: &str, limit: usize) -> Option<u16> {
    if value.len() <= limit && value.bytes().all(|byte| byte.is_ascii_digit()) {
        value.parse().ok()
    } else {
        None
    }
}

fn gaps(value: &str, limit: usize) -> Option<[u16; 4]> {
    let mut parts = value.split(' ');
    let mut gaps = [0; 4];
    for gap in &mut gaps {
        *gap = digits(parts.next()?, limit)?;
    }
    parts.next().is_none().then_some(gaps)
}

fn decode_layout(content: &str) -> Option<Value> {
    let mut lines = content.strip_suffix('\n')?.split('\n');
    let inner = gaps(lines.next()?.strip_prefix("gaps_in ")?, 2)?;
    let outer = gaps(lines.next()?.strip_prefix("gaps_out ")?, 2)?;
    let border = digits(lines.next()?.strip_prefix("border_size ")?, 2)?;
    let layout = json!({"inner": inner, "outer": outer, "border": border});
    (lines.next().is_none() && valid(&layout)).then_some(layout)
}

fn decode(raw: &Member) -> Result<Option<Value>> {
    match raw.bytes()? {
        None | Some([]) => Ok(None),
        Some(bytes) => std::str::from_utf8(bytes)
            .ok()
            .and_then(decode_layout)
            .map(Some)
            .ok_or(Issue::Invalid("invalid_layout_file")),
    }
}

async fn command(args: &[&str]) -> Result<String> {
    let mut child = Command::new("hyprctl")
        .args(args)
        .kill_on_drop(true)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| COMPOSITOR)?;
    timeout(Duration::from_secs(3), async {
        let mut output = Vec::new();
        child
            .stdout
            .take()
            .ok_or(COMPOSITOR)?
            .take(LIMIT as u64 + 1)
            .read_to_end(&mut output)
            .await
            .map_err(|_| COMPOSITOR)?;
        if output.len() > LIMIT {
            return Err(Issue::Invalid("invalid_inventory"));
        }
        if !child.wait().await.map_err(|_| COMPOSITOR)?.success() {
            return Err(COMPOSITOR);
        }
        Ok(std::str::from_utf8(&output)
            .map_err(|_| UNAVAILABLE)?
            .trim()
            .to_owned())
    })
    .await
    .map_err(|_| COMPOSITOR)?
}

fn option_value(reply: &str, key: &str, kind: &str) -> Result<Value> {
    let reply = store::parse(reply.as_bytes())?;
    let value = &reply[kind];
    let valid = match kind {
        "css" => value.is_string(),
        "int" => value.is_i64() || value.is_u64(),
        "bool" => value.is_boolean(),
        _ => false,
    };
    if reply["option"] == key && valid {
        Ok(value.clone())
    } else {
        Err(Issue::Invalid("option_unavailable"))
    }
}

async fn getoption(key: &str, kind: &str) -> Result<Value> {
    option_value(&command(&["-j", "getoption", key]).await?, key, kind)
}

async fn current_gaps(key: &str) -> Result<[u16; 4]> {
    let option = getoption(key, "css").await?;
    option
        .as_str()
        .and_then(|css| gaps(css, 4))
        .ok_or(Issue::Invalid("unknown_gaps"))
}

async fn current() -> Result<Value> {
    Ok(json!({
        "inner": current_gaps("general:gaps_in").await?,
        "outer": current_gaps("general:gaps_out").await?,
        "border": getoption("general:border_size", "int").await?
    }))
}

async fn effects() -> Result<Map<String, Value>> {
    let query = EFFECTS
        .map(|(_, option, _)| format!("getoption {option}"))
        .join(";");
    if let Ok(reply) = command(&["-j", "--batch", &query]).await {
        let replies = reply.split("\n\n").collect::<Vec<_>>();
        if replies.len() == EFFECTS.len()
            && let Ok(values) = EFFECTS
                .into_iter()
                .zip(replies)
                .map(|((flag, option, kind), reply)| {
                    Ok((flag.to_owned(), option_value(reply, option, kind)?))
                })
                .collect::<Result<Map<String, Value>>>()
        {
            return Ok(values);
        }
    }
    let mut values = Map::new();
    for (flag, option, kind) in EFFECTS {
        let value = getoption(option, kind).await.unwrap_or(Value::Null);
        values.insert(flag.to_owned(), value);
    }
    Ok(values)
}

async fn supported() -> Result<bool> {
    match command(&["eval", &format!("assert(type({HOOK}) == \"table\")")]).await {
        Ok(reply) => Ok(reply == "ok"),
        Err(_) => Ok(false),
    }
}

async fn reload(profile: Option<&Value>) -> Result<()> {
    if command(&["reload", "config-only"]).await? != "ok" {
        return Err(Issue::Invalid("reload_failed"));
    }
    let expected = if profile.is_some() {
        serde_json::to_string(&encode(profile)).expect("ASCII profile serializes")
    } else {
        "nil".to_owned()
    };
    let assertion = format!("assert({HOOK}.profile == {expected})");
    let deadline = Instant::now() + Duration::from_millis(2500);
    while Instant::now() < deadline {
        if command(&["eval", &assertion]).await? == "ok" {
            if !command(&["configerrors"]).await?.is_empty() {
                return Err(Issue::Invalid("reload_failed"));
            }
            return Ok(());
        }
        sleep(Duration::from_millis(100)).await;
    }
    Err(Issue::Invalid("reload_unconfirmed"))
}

fn read_layout(directory: Option<&File>) -> Result<Member> {
    store::read(directory, OsStr::new(FILENAME), true, false)
}

async fn snapshot(directory: Option<&File>, status: &str) -> Result<Value> {
    let raw = read_layout(directory)?;
    Ok(json!({
        "status": status,
        "active": current().await?,
        "saved": decode(&raw)?,
        "effects": effects().await?,
        "writable": supported().await?,
        "revision": raw.revision()
    }))
}

fn sides(values: &Value) -> String {
    ["top", "right", "bottom", "left"]
        .into_iter()
        .zip(values.as_array().expect("validated gaps"))
        .map(|(name, value)| format!("{name}={value}"))
        .collect::<Vec<_>>()
        .join(",")
}

async fn rollback(directory: &File, raw: &Member, staged: &Member, before: &Value) -> Result<()> {
    let file = OsStr::new(FILENAME);
    if let Some(bytes) = raw.bytes()? {
        store::write(directory, file, bytes, staged, false)?;
    } else {
        if read_layout(Some(directory))? != *staged {
            return Err(Issue::Conflict);
        }
        rustix::fs::unlinkat(directory, file, rustix::fs::AtFlags::empty())?;
        directory.sync_all()?;
    }
    let restored = decode(raw)?;
    reload(restored.as_ref()).await?;
    if current().await? == *before {
        return Ok(());
    }
    let unconfirmed = Issue::Invalid("recovery_unconfirmed");
    if restored.is_some() || read_layout(Some(directory))? != *raw || !valid(before) {
        return Err(unconfirmed);
    }
    // A config reload can discard spacing set earlier through a session command.
    let apply = format!(
        "hl.config({{general={{gaps_in={{{}}},gaps_out={{{}}},border_size={}}}}})",
        sides(&before["inner"]),
        sides(&before["outer"]),
        before["border"]
    );
    if command(&["eval", &apply]).await? != "ok" || current().await? != *before {
        return Err(unconfirmed);
    }
    Ok(())
}

async fn execute(action: &str, payload: &Value) -> Result<Value> {
    if action == "read" {
        return snapshot(store::open_store(false)?.as_ref(), "ok").await;
    }
    if !matches!(action, "save" | "reset") || !payload.is_object() {
        return Err(Issue::Invalid("invalid_request"));
    }
    let layout = if action == "save" {
        Some(
            payload
                .get("layout")
                .filter(|layout| valid(layout))
                .ok_or(Issue::Invalid("invalid_layout"))?,
        )
    } else {
        None
    };
    if !supported().await? || !command(&["configerrors"]).await?.is_empty() {
        return Err(Issue::Invalid("hook_unavailable"));
    }
    let directory = store::open_store(true)?.ok_or(Issue::Invalid("unsafe_file"))?;
    let _display_lock = store::lock(&directory, ".display.lock")?;
    let _layout_lock = store::lock(&directory, ".layout.lock")?;
    if store::read(Some(&directory), OsStr::new(PENDING), true, false)? != Member::Missing {
        return Err(Issue::Invalid("display_preview"));
    }

    let original = read_layout(Some(&directory))?;
    let before = current().await?;
    if payload["revision"] != original.revision() || payload["active"] != before {
        return Err(Issue::Conflict);
    }
    let saved = decode(&original)?;
    if !valid(&before) || saved.is_some_and(|saved| saved != before) {
        return Err(Issue::Conflict);
    }

    let staged = Member::Data(encode(layout).into_bytes());
    if let Err(error) = store::write(
        &directory,
        OsStr::new(FILENAME),
        staged.bytes()?.expect("staged data"),
        &original,
        original == Member::Missing,
    ) {
        // A directory fsync error can follow a successful replacement.
        if error == Issue::Conflict || read_layout(Some(&directory))? == original {
            return Err(error);
        }
    } else if reload(layout).await.is_ok()
        && let Ok(reply) = snapshot(
            Some(&directory),
            if layout.is_some() { "applied" } else { "reset" },
        )
        .await
        && reply["revision"] == staged.revision()
        && layout.is_none_or(|layout| reply["active"] == *layout)
    {
        return Ok(reply);
    }
    rollback(&directory, &original, &staged, &before)
        .await
        .map_err(|_| Issue::Invalid("recovery_unconfirmed"))?;
    Err(Issue::Invalid("layout_reverted"))
}

fn payload(action: &str) -> Result<Value> {
    if action == "read" {
        return Ok(json!({}));
    }
    let mut line = Vec::new();
    io::stdin()
        .lock()
        .take(LIMIT as u64 + 1)
        .read_until(b'\n', &mut line)
        .map_err(|_| UNAVAILABLE)?;
    store::parse(&line)
}

pub async fn run(action: &str) -> Value {
    let result = match payload(action) {
        Ok(payload) => execute(action, &payload).await,
        Err(error) => Err(error),
    };
    match result {
        Ok(reply) => reply,
        Err(Issue::Conflict) => json!({"status": "error", "reason": "conflict"}),
        Err(Issue::Invalid(reason)) => json!({"status": "error", "reason": reason}),
    }
}
