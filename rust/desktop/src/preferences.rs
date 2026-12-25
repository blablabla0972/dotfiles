use crate::settings_store::{self as store, Issue, LIMIT, Member, Result};
use serde_json::{Map, Value, json};
use std::ffi::OsStr;
use std::fs::File;
use std::io::{self, BufRead, Read};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

const NAME: &str = "preferences.json";
const BACKUP: &str = "last-good.json";
const CONTROLS: [&str; 13] = [
    "volume",
    "brightness",
    "wifi",
    "bluetooth",
    "hotspot",
    "dnd",
    "audio",
    "night-light",
    "awake",
    "record",
    "power-profile",
    "vpn",
    "airplane",
];
const CARDS: [&str; 7] = [
    "profile", "clock", "calendar", "power", "player", "system", "controls",
];
const WIDGETS: [&str; 3] = ["clock", "calendar", "focus"];
const TABS: [&str; 5] = ["Home", "Notifications", "System", "Power", "Config"];
const INVALID: Issue = Issue::Invalid("invalid_document");
const REQUEST: Issue = Issue::Invalid("invalid_request");

static DEFAULTS: LazyLock<Map<String, Value>> = LazyLock::new(|| {
    json!({
        "reduceMotion": false, "compactRows": false, "automaticSessionRestore": false,
        "liveActivities": true, "showFocusActivity": true, "showExternalActivities": true,
        "adaptivePresentation": false, "autoDndWhileFocusing": false, "autoDndWhileFullscreen": false,
        "showTray": true, "showConnectivity": true, "showBattery": true, "showClockSeconds": false,
        "showMediaPreview": true, "volumeOsd": true, "brightnessOsd": true, "microphoneOsd": true,
        "showMediaQueue": false, "showDock": false, "showDesktopWidgets": false, "widgetPlacements": [],
        "islandShelf": true, "idleIslandAutoHide": false, "notificationMutes": {},
        "dashboardLayout": {"version": 1, "controlOrder": CONTROLS, "hiddenControls": [],
            "cardOrder": CARDS, "hiddenCards": [], "homePreset": "balanced"},
        "dashboardTab": "Home"
    }).as_object().expect("settings defaults").clone()
});

fn allowed(value: &Value, values: &[&str]) -> bool {
    value.as_str().is_some_and(|value| values.contains(&value))
}

fn ids(value: &Value, choices: &[&str]) -> Option<usize> {
    let rows = value.as_array()?;
    let mut seen = std::collections::HashSet::new();
    rows.iter()
        .all(|item| {
            item.as_str()
                .is_some_and(|id| choices.contains(&id) && seen.insert(id))
        })
        .then_some(rows.len())
}

fn safe_text(value: &str, limit: usize) -> bool {
    value.encode_utf16().count() <= limit && !value.chars().any(char::is_control)
}

fn valid_widget(row: &Value) -> bool {
    row.as_object().is_some_and(|row| row.len() == 7)
        && allowed(&row["kind"], &WIDGETS)
        && row["kind"] == row["id"]
        && row["output"]
            .as_str()
            .is_some_and(|output| safe_text(output, 128))
        && ["x", "y"].iter().all(|k| {
            row[*k]
                .as_i64()
                .is_some_and(|n| (-65535..=65535).contains(&n))
        })
        && ["width", "height"]
            .iter()
            .all(|k| row[*k].as_i64().is_some_and(|n| (1..=65535).contains(&n)))
}

fn valid_value(key: &str, value: &Value) -> bool {
    match key {
        "notificationMutes" => value.as_object().is_some_and(|rows| {
            rows.len() <= 128
                && rows.iter().all(|(app, muted)| {
                    muted.as_bool() == Some(true)
                        && !app.is_empty()
                        && app.trim() == app
                        && !["__proto__", "constructor", "prototype"].contains(&app.as_str())
                        && safe_text(app, 256)
                })
        }),
        "widgetPlacements" => value.as_array().is_some_and(|rows| {
            rows.len() <= 3
                && rows.iter().enumerate().all(|(index, row)| {
                    valid_widget(row) && !rows[..index].iter().any(|old| old["id"] == row["id"])
                })
        }),
        "dashboardLayout" => {
            value.as_object().is_some_and(|value| value.len() == 6)
                && value["version"].as_i64() == Some(1)
                && allowed(&value["homePreset"], &["balanced", "compact", "media"])
                && ids(&value["controlOrder"], &CONTROLS) == Some(CONTROLS.len())
                && ids(&value["cardOrder"], &CARDS) == Some(CARDS.len())
                && ids(&value["hiddenControls"], &CONTROLS).is_some()
                && ids(&value["hiddenCards"], &CARDS).is_some()
        }
        "dashboardTab" => allowed(value, &TABS),
        _ => value.is_boolean(),
    }
}

fn validate(raw: &Member) -> Result<Value> {
    let Some(raw) = raw.bytes()? else {
        return Ok(json!({"version": 1, "ui": &*DEFAULTS}));
    };
    let mut document = store::parse(raw)?;
    let values = document.as_object_mut().ok_or(INVALID)?;
    let version = values
        .get("version")
        .and_then(Value::as_number)
        .ok_or(INVALID)?;
    if version.as_i64() != Some(1) {
        return Err(if version.is_i64() || version.is_u64() {
            Issue::Invalid("unsupported_version")
        } else {
            INVALID
        });
    }
    let ui = values
        .entry("ui")
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or(INVALID)?;
    let legacy = &CONTROLS[..10];
    if let Some(Value::Array(order)) = ui
        .get_mut("dashboardLayout")
        .and_then(|layout| layout.get_mut("controlOrder"))
        && order.len() == legacy.len()
        && legacy
            .iter()
            .all(|id| order.iter().any(|item| item.as_str() == Some(id)))
    {
        order.extend(CONTROLS[legacy.len()..].iter().map(|id| json!(id)));
    }
    if ui
        .iter()
        .any(|(key, value)| DEFAULTS.contains_key(key) && !valid_value(key, value))
    {
        return Err(INVALID);
    }
    Ok(document)
}

fn values(document: &Value) -> Map<String, Value> {
    let mut ui = DEFAULTS.clone();
    for (key, value) in document["ui"].as_object().expect("validated settings") {
        if ui.contains_key(key) {
            ui.insert(key.clone(), value.clone());
        }
    }
    ui
}

fn read(directory: Option<&File>, name: &str, oversize: bool) -> Result<Member> {
    store::read(directory, OsStr::new(name), true, oversize)
}

fn can_restore(directory: Option<&File>) -> bool {
    read(directory, BACKUP, false).is_ok_and(|raw| raw != Member::Missing && validate(&raw).is_ok())
}

fn snapshot(directory: Option<&File>, status: &str) -> Result<Value> {
    let raw = read(directory, NAME, true)?;
    let rev = raw.revision();
    let can_restore = can_restore(directory);
    match validate(&raw) {
        Ok(doc) => Ok(
            json!({"status": status, "revision": rev, "values": values(&doc), "canRestore": can_restore}),
        ),
        Err(Issue::Invalid(reason)) => Ok(json!({
            "status": "invalid", "reason": reason, "revision": rev,
            "canRestore": can_restore && reason != "unsupported_version"
        })),
        Err(error) => Err(error),
    }
}

fn transfer_path(url: &Value) -> Result<PathBuf> {
    let invalid = Issue::Invalid("invalid_path");
    let url = url
        .as_str()
        .filter(|url| url.chars().count() <= 8192)
        .ok_or(invalid)?;
    let (scheme, path) = url.split_once(':').ok_or(invalid)?;
    if !scheme.eq_ignore_ascii_case("file") || path.contains(['?', '#']) {
        return Err(invalid);
    }
    let path = if let Some(after) = path.strip_prefix("//") {
        let slash = after.find('/').ok_or(invalid)?;
        if !matches!(&after[..slash], "" | "localhost") {
            return Err(invalid);
        }
        &after[slash..]
    } else {
        path
    };
    let decoded = percent_encoding::percent_decode_str(path)
        .decode_utf8()
        .map_err(|_| invalid)?;
    let path = Path::new(decoded.as_ref());
    if !path.is_absolute() || path.file_name().is_none() || decoded.contains('\0') {
        return Err(invalid);
    }
    Ok(path.to_owned())
}

fn transfer(action: &str, url: &Value, expected: &str) -> Result<Value> {
    let path = transfer_path(url)?;
    let directory = store::open_store(false)?;
    let current = snapshot(directory.as_ref(), "ok")?;
    if current["status"] != "ok" {
        return Ok(current);
    }
    if current["revision"] != expected {
        return Err(Issue::Conflict);
    }
    let parent = path.parent().ok_or(Issue::Invalid("invalid_path"))?;
    let name = path.file_name().ok_or(Issue::Invalid("invalid_path"))?;
    let external = store::open_external(parent)?;
    if action == "inspect" {
        let raw = store::read(Some(&external), name, false, false)?;
        if raw == Member::Missing {
            return Err(Issue::Invalid("invalid_path"));
        }
        let doc = validate(&raw)?;
        if doc.as_object().is_none_or(|rows| {
            rows.keys()
                .any(|key| !matches!(key.as_str(), "version" | "ui"))
        }) || doc["ui"]
            .as_object()
            .is_none_or(|rows| rows.keys().any(|key| !DEFAULTS.contains_key(key)))
        {
            return Err(INVALID);
        }
        return Ok(json!({"status": "preview", "revision": expected, "values": values(&doc)}));
    }
    if let Some(directory) = directory {
        let original = directory.metadata()?;
        let destination = external.metadata()?;
        if (original.dev(), original.ino()) == (destination.dev(), destination.ino()) {
            return Err(Issue::Invalid("invalid_path"));
        }
    }
    let data = store::encode(&json!({"version": 1, "ui": current["values"]}));
    store::write(&external, name, &data, &Member::Missing, true)?;
    Ok(json!({"status": "exported"}))
}

fn update(action: &str, request: &Value, expected: &str) -> Result<Value> {
    let patch = if action == "update" {
        Some(
            request["patch"]
                .as_object()
                .filter(|patch| {
                    !patch.is_empty()
                        && patch.iter().all(|(key, value)| {
                            DEFAULTS.contains_key(key) && valid_value(key, value)
                        })
                })
                .ok_or(REQUEST)?,
        )
    } else {
        None
    };
    let directory = store::open_store(true)?.ok_or(Issue::Invalid("unsafe_file"))?;
    let _lock = store::lock(&directory, ".lock")?;
    let current = read(Some(&directory), NAME, true)?;
    if current.revision() != expected {
        return Err(Issue::Conflict);
    }
    let document = match validate(&current) {
        Ok(doc) => Some(doc),
        Err(Issue::Invalid(reason)) if action == "restore" && reason != "unsupported_version" => {
            None
        }
        Err(error) => return Err(error),
    };
    let backup = read(Some(&directory), BACKUP, false)?;
    let replacement = if let Some(patch) = patch {
        let mut updated = document.clone().ok_or(INVALID)?;
        let ui = updated["ui"].as_object_mut().ok_or(INVALID)?;
        ui.extend(patch.clone());
        if current != Member::Missing && document.as_ref() == Some(&updated) {
            None
        } else {
            Some(Member::Data(store::encode(&updated)))
        }
    } else {
        if backup == Member::Missing {
            return Err(Issue::Invalid("no_backup"));
        }
        validate(&backup)?;
        Some(Member::Data(backup.bytes()?.ok_or(INVALID)?.to_vec()))
    };
    let replacement = replacement.as_ref().unwrap_or(&current);
    if replacement != &current {
        store::write(
            &directory,
            OsStr::new(NAME),
            replacement.bytes()?.ok_or(INVALID)?,
            &current,
            false,
        )?;
    }
    let mut result = snapshot(Some(&directory), "applied")?;
    if result["revision"] != replacement.revision() {
        return Err(Issue::Conflict);
    }
    if let Some(previous) = document
        && replacement != &current
    {
        let backup_data = match current.bytes()? {
            Some(data) => data.to_vec(),
            None => store::encode(&previous),
        };
        if store::write(&directory, OsStr::new(BACKUP), &backup_data, &backup, false).is_err() {
            result["backupWarning"] = json!(true);
        }
        result["canRestore"] = json!(can_restore(Some(&directory)));
    }
    Ok(result)
}

fn dispatch(action: &str) -> Result<Value> {
    if action == "read" {
        return snapshot(store::open_store(false)?.as_ref(), "ok");
    }
    let mut line = Vec::new();
    io::stdin()
        .lock()
        .take(LIMIT as u64 + 1)
        .read_until(b'\n', &mut line)?;
    let request = store::parse(&line)?;
    let expected = request["revision"]
        .as_str()
        .filter(|value| {
            *value == "missing"
                || (value.len() == 64
                    && value
                        .bytes()
                        .all(|b| b.is_ascii_digit() || matches!(b, b'a'..=b'f')))
        })
        .ok_or(REQUEST)?;
    match action {
        "inspect" | "export" => transfer(action, &request["url"], expected),
        "update" | "restore" => update(action, &request, expected),
        _ => Err(REQUEST),
    }
}

pub fn run(action: &str) -> Value {
    match dispatch(action) {
        Ok(reply) => reply,
        Err(Issue::Conflict) => json!({"status": "conflict", "reason": "changed"}),
        Err(Issue::Invalid(reason)) => {
            json!({"status": if reason == "busy" { "busy" } else { "invalid" }, "reason": reason})
        }
    }
}
