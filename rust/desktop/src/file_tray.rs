use crate::file_policy::{allowed, exclusions, home, identity, target, valid_identity, version};
use anyhow::{Context, Result, bail, ensure};
use percent_encoding::{NON_ALPHANUMERIC, percent_decode_str, utf8_percent_encode};
use rustix::fs::{FlockOperation, Mode, OFlags, flock, open};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs::{self, File};
use std::io::{self, BufRead, Read};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncWriteExt;

const ITEMS: usize = 128;
const PINS: usize = 32;
const LIMIT: u64 = 4 * 1024 * 1024;
const UNAVAILABLE: &str = "File unavailable or excluded";
const ACTION_UNAVAILABLE: &str = "This file action is unavailable";
const PATH_LIMIT: usize = 4095;

#[derive(Clone, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Reference {
    id: String,
    path: String,
    origin_path: Option<String>,
    identity: String,
}

impl Reference {
    fn new(path: &str, origin: Option<&str>, identity: &str) -> Result<Self> {
        let valid_path = |s: &str| {
            s.starts_with('/')
                && !s.starts_with("//")
                && s.len() <= PATH_LIMIT
                && !s.bytes().any(|b| b < 0x20)
        };
        ensure!(valid_path(path) && origin.is_none_or(valid_path) && valid_identity(identity, 24));
        let mut digest = Sha256::new();
        digest.update(path);
        digest.update([0]);
        digest.update(identity);
        Ok(Self {
            id: digest
                .finalize()
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect(),
            path: path.into(),
            origin_path: origin.map(str::to_owned),
            identity: identity.into(),
        })
    }

    fn target(&self, excluded: &[PathBuf]) -> Result<(PathBuf, fs::Metadata)> {
        let (path, info) = target(
            Path::new(self.origin_path.as_deref().unwrap_or(&self.path)),
            &self.identity,
            excluded,
        )?;
        ensure!(path.as_os_str() == self.path.as_str());
        Ok((path, info))
    }

    fn display(&self, pinned: bool, excluded: &[PathBuf]) -> Value {
        let mut row = json!(self);
        let name = Path::new(self.origin_path.as_deref().unwrap_or(&self.path))
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("/");
        row["name"] = json!(name);
        row["pinned"] = json!(pinned);
        row["available"] = json!(false);
        row["directory"] = json!(false);
        row["icon"] = json!("text-x-generic");
        row["kind"] = json!("files");
        row["uri"] = json!("");
        row["fileVersion"] = json!("");
        if let Ok((path, info)) = self.target(excluded) {
            let dir = info.is_dir();
            let icon = if dir {
                "folder"
            } else {
                match path
                    .extension()
                    .and_then(|s| s.to_str())
                    .unwrap_or("")
                    .to_ascii_lowercase()
                    .as_str()
                {
                    "png" | "jpg" | "jpeg" | "gif" | "webp" | "svg" | "ico" | "bmp" | "avif"
                    | "tiff" | "heic" => "image-x-generic",
                    "mp3" | "flac" | "aac" | "wav" | "opus" | "oga" | "m4a" | "mid" | "ogg" => {
                        "audio-x-generic"
                    }
                    "mp4" | "mkv" | "webm" | "avi" | "mov" | "ogv" | "mpeg" | "mpg" => {
                        "video-x-generic"
                    }
                    "pdf" => "application-pdf",
                    _ => "text-x-generic",
                }
            };
            row["available"] = json!(true);
            row["directory"] = json!(dir);
            row["icon"] = json!(icon);
            row["kind"] = json!(if dir { "folders" } else { "files" });
            row["uri"] = json!(uri(&path));
            row["fileVersion"] = json!(version(&info));
            row["size"] = json!((!dir).then_some(info.len()));
        }
        row
    }
}

fn uri(path: &Path) -> String {
    const ESCAPE: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
        .remove(b'/')
        .remove(b'-')
        .remove(b'_')
        .remove(b'.')
        .remove(b'~');
    format!(
        "file://{}",
        utf8_percent_encode(path.to_str().expect("validated path"), ESCAPE)
    )
}

fn deserialize(value: &Value, limit: usize) -> Result<Vec<Reference>> {
    let rows = value.as_array().context("invalid references")?;
    ensure!(rows.len() <= limit);
    let mut result: Vec<Reference> = Vec::with_capacity(rows.len());
    for row in rows {
        let reference = Reference::new(
            string(&row["path"])?,
            origin(row)?,
            string(&row["identity"])?,
        )?;
        ensure!(
            row["id"].as_str() == Some(&reference.id)
                && !result.iter().any(|r| r.id == reference.id)
        );
        result.push(reference);
    }
    Ok(result)
}

fn string(value: &Value) -> Result<&str> {
    value.as_str().context("expected string")
}

fn origin(row: &Value) -> Result<Option<&str>> {
    (!row["originPath"].is_null())
        .then(|| string(&row["originPath"]))
        .transpose()
}

fn intake(value: &Value, excluded: &[PathBuf]) -> Result<Reference> {
    if value.is_object() {
        let reference = Reference::new(
            string(&value["path"])?,
            origin(value)?,
            string(&value["identity"])?,
        )?;
        let (_, info) = reference.target(excluded)?;
        ensure!(
            value["fileVersion"].is_null()
                || value["fileVersion"].as_str() == Some(&version(&info))
        );
        return Ok(reference);
    }
    let url = string(value)?;
    ensure!(
        url.get(..5)
            .is_some_and(|scheme| scheme.eq_ignore_ascii_case("file:"))
            && url.len() <= PATH_LIMIT * 12 + 32
            && !url.bytes().any(|b| b < 0x20 || matches!(b, b'?' | b'#'))
    );
    let mut path = &url[5..];
    if let Some(authority_path) = path.strip_prefix("//") {
        let slash = authority_path.find('/').context("missing URL path")?;
        let authority = &authority_path[..slash];
        ensure!(authority.is_empty() || authority.eq_ignore_ascii_case("localhost"));
        path = &authority_path[slash..];
    }
    for (index, byte) in path.bytes().enumerate() {
        if byte == b'%' {
            ensure!(
                path.as_bytes()
                    .get(index + 1..index + 3)
                    .is_some_and(|bytes| bytes.iter().all(u8::is_ascii_hexdigit))
            );
        }
    }
    let decoded = percent_decode_str(path).decode_utf8()?;
    let canonical = allowed(Path::new(decoded.as_ref()), excluded).context(UNAVAILABLE)?;
    let canonical_text = canonical.to_str().context(UNAVAILABLE)?;
    let info = fs::symlink_metadata(&canonical)?;
    let reference = Reference::new(
        canonical_text,
        (decoded != canonical_text).then_some(decoded.as_ref()),
        &identity(&info),
    )?;
    reference.target(excluded)?;
    Ok(reference)
}

fn state_path() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| home().join(".local/state"))
        .join("rice-file-tray/pinned.json")
}

fn load(path: &Path) -> Result<Vec<Reference>> {
    let fd = match open(
        path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    ) {
        Ok(fd) => fd,
        Err(rustix::io::Errno::NOENT) => return Ok(Vec::new()),
        Err(error) => return Err(error.into()),
    };
    let file = File::from(fd);
    ensure!(file.metadata()?.is_file());
    let mut bytes = Vec::new();
    file.take(LIMIT + 1).read_to_end(&mut bytes)?;
    ensure!(bytes.len() as u64 <= LIMIT);
    let payload: Value = serde_json::from_slice(&bytes)?;
    ensure!(payload["version"] == 1);
    deserialize(&payload["pinned"], PINS)
}

fn lock(parent: &Path) -> Result<File> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(parent)?;
    let dir = open(
        parent,
        OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
        Mode::empty(),
    )?;
    flock(&dir, FlockOperation::LockExclusive)?;
    Ok(File::from(dir))
}

fn save(path: &Path, dir: &File, pinned: &[Reference]) -> Result<()> {
    let mut staged = tempfile::Builder::new()
        .prefix(".pinned-")
        .tempfile_in(path.parent().context("missing state directory")?)?;
    serde_json::to_writer(
        staged.as_file_mut(),
        &json!({"version": 1, "pinned": pinned}),
    )?;
    staged.as_file().sync_all()?;
    staged.persist(path)?;
    dir.sync_all()?;
    Ok(())
}

fn executable(name: &str) -> Option<PathBuf> {
    std::env::split_paths(&std::env::var_os("PATH")?)
        .map(|path| path.join(name))
        .find(|path| {
            path.metadata()
                .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        })
}

async fn action(
    op: &str,
    reference: &Reference,
    excluded: &[PathBuf],
    reply: &mut Value,
) -> &'static str {
    let Ok((path, _)) = reference.target(excluded) else {
        return UNAVAILABLE;
    };
    match op {
        "drag" => reply["uri"] = json!(uri(&path)),
        "copy-uri" => {
            let Some(copier) = executable("wl-copy") else {
                return ACTION_UNAVAILABLE;
            };
            let copy = async {
                let mut child = tokio::process::Command::new(copier)
                    .args(["--type", "text/uri-list"])
                    .stdin(Stdio::piped())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .kill_on_drop(true)
                    .spawn()?;
                child
                    .stdin
                    .take()
                    .context("missing clipboard stdin")?
                    .write_all(format!("{}\r\n", uri(&path)).as_bytes())
                    .await?;
                Ok::<_, anyhow::Error>(child.wait().await?.success())
            };
            return match tokio::time::timeout(Duration::from_secs(1), copy).await {
                Ok(Ok(true)) => "",
                Ok(Ok(false)) => ACTION_UNAVAILABLE,
                _ => UNAVAILABLE,
            };
        }
        _ => {
            let destination = if op == "open" {
                Some(path)
            } else {
                path.parent().and_then(|parent| allowed(parent, excluded))
            };
            let (Some(opener), Some(destination)) = (executable("xdg-open"), destination) else {
                return ACTION_UNAVAILABLE;
            };
            reply["command"] = json!([opener, destination]);
        }
    }
    ""
}

async fn update(request: &Value, operation: &str) -> Result<Value> {
    let path = state_path();
    let directory = matches!(operation, "add" | "pin" | "remove")
        .then(|| lock(path.parent().expect("state parent")))
        .transpose()?;
    let excluded = exclusions(request.get("exclusions")).context("invalid exclusions")?;
    let (mut pinned, mut error) = match load(&path) {
        Ok(pinned) => (pinned, ""),
        Err(_) => (Vec::new(), "Pinned file tray data could not be read"),
    };
    let original = pinned.clone();
    let mut unpinned = request
        .get("unpinned")
        .map(|rows| deserialize(rows, ITEMS))
        .transpose()?
        .unwrap_or_default();
    unpinned.retain(|r| !pinned.iter().any(|p| p.id == r.id));
    unpinned.truncate(ITEMS - pinned.len());
    let mut reply = json!({});
    match operation {
        "add" => {
            let urls = request["urls"].as_array().context("invalid file list")?;
            if urls.len() > ITEMS {
                error = "File tray is limited to 128 references";
            }
            for url in urls.iter().take(ITEMS) {
                let Ok(reference) = intake(url, &excluded) else {
                    if error.is_empty() {
                        error = UNAVAILABLE;
                    }
                    continue;
                };
                if let Some(existing) = pinned
                    .iter_mut()
                    .chain(unpinned.iter_mut())
                    .find(|r| r.id == reference.id)
                {
                    if reference.origin_path.is_some() && existing.origin_path.is_none() {
                        *existing = reference;
                    }
                } else if pinned.len() + unpinned.len() < ITEMS {
                    unpinned.push(reference);
                } else {
                    error = "File tray is limited to 128 references";
                }
            }
        }
        "pin" => {
            let key = string(&request["id"])?;
            let should_pin = request["pinned"]
                .as_bool()
                .context("invalid pin operation")?;
            if !error.is_empty() {
                error = "Pinned data unreadable. Back up and repair pinned.json before pinning.";
            } else if should_pin {
                if let Some(index) = unpinned.iter().position(|r| r.id == key) {
                    if pinned.len() == PINS {
                        error = "File tray is limited to 32 pinned references";
                    } else {
                        pinned.push(unpinned.remove(index));
                    }
                }
            } else if let Some(index) = pinned.iter().position(|r| r.id == key) {
                unpinned.push(pinned.remove(index));
            }
        }
        "remove" => {
            let ids = request["ids"].as_array().context("invalid file IDs")?;
            let retain =
                |r: &Reference| !ids.iter().take(ITEMS).any(|id| id.as_str() == Some(&r.id));
            pinned.retain(retain);
            unpinned.retain(retain);
        }
        "clear" => unpinned.clear(),
        "open-reference" | "reveal-reference" => {
            let row = &request["row"];
            ensure!(!string(&row["fileVersion"])?.is_empty());
            let reference = intake(row, &excluded)?;
            error = action(
                operation.trim_end_matches("-reference"),
                &reference,
                &excluded,
                &mut reply,
            )
            .await;
        }
        "open" | "reveal" | "copy-uri" | "drag" => {
            let id = string(&request["id"])?;
            let action_error = match pinned.iter().chain(&unpinned).find(|r| r.id == id) {
                Some(reference) => action(operation, reference, &excluded, &mut reply).await,
                None => UNAVAILABLE,
            };
            if !action_error.is_empty() {
                error = action_error;
            }
        }
        "refresh" => {}
        _ => bail!("unknown operation"),
    }
    if pinned != original {
        save(
            &path,
            directory.as_ref().context("state lock missing")?,
            &pinned,
        )?;
    }
    let items = pinned
        .iter()
        .map(|r| r.display(true, &excluded))
        .chain(unpinned.iter().map(|r| r.display(false, &excluded)))
        .collect::<Vec<_>>();
    reply["items"] = json!(items);
    reply["unpinned"] = json!(unpinned);
    reply["error"] = json!(error);
    Ok(reply)
}

pub async fn run(args: &[String]) -> Result<()> {
    ensure!(
        args == ["--once"] || args.is_empty(),
        "unknown file tray options"
    );
    let mut input = io::stdin().lock();
    loop {
        let mut line = Vec::new();
        if (&mut input).take(LIMIT + 1).read_until(b'\n', &mut line)? == 0 {
            return Ok(());
        }
        let request: Value = if line.len() as u64 <= LIMIT {
            serde_json::from_slice(&line).unwrap_or(Value::Null)
        } else {
            if !line.ends_with(b"\n") {
                loop {
                    line.clear();
                    if (&mut input).take(LIMIT + 1).read_until(b'\n', &mut line)? == 0
                        || line.ends_with(b"\n")
                    {
                        break;
                    }
                }
            }
            Value::Null
        };
        let mut reply = json!({"error": "File tray request failed"});
        if request["revision"]
            .as_u64()
            .is_some_and(|rev| rev > 0 && rev < (1 << 53))
            && let Some(operation) = request["operation"].as_str()
            && let Ok(updated) = update(&request, operation).await
        {
            reply = updated;
        }
        reply["revision"] = request["revision"].clone();
        println!("{reply}");
        if !args.is_empty() {
            return Ok(());
        }
    }
}
