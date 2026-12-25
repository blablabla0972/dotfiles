use crate::{file_policy, runtime};
use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use rustix::fs::{Mode, OFlags, open};
use serde_json::{Value, json};
use std::fs::{self, File};
use std::io::{self, BufRead, Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::LazyLock;
use std::time::Duration;
use tokio::process::Command;
use tokio::signal::unix::{SignalKind, signal};
use tokio::time::timeout;

const FIELDS: [&str; 7] = [
    "captureId",
    "kind",
    "path",
    "originPath",
    "identity",
    "monitor",
    "status",
];
const PIN_BYTES: u64 = 8 * 1024 * 1024;
const EDIT_BYTES: u64 = 64 * 1024 * 1024;
const UNAVAILABLE: &str = "Capture file is unavailable or has changed.";

#[derive(Debug)]
struct CaptureError(&'static str);

impl std::fmt::Display for CaptureError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.0)
    }
}

impl std::error::Error for CaptureError {}

fn extension(kind: &Value) -> Result<&'static str> {
    match kind.as_str() {
        Some("screenshot") => Ok("png"),
        Some("recording") => Ok("mkv"),
        _ => bail!("invalid capture kind"),
    }
}

fn validate_receipt(row: &Value) -> Result<()> {
    static NONPRINTING: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(r"[\p{C}\p{Z}]").expect("valid monitor regex"));
    let object = row.as_object().context("invalid capture receipt")?;
    let capture_id = row["captureId"].as_str().context("missing capture ID")?;
    ensure!(
        object.len() == FIELDS.len()
            && FIELDS.iter().all(|key| object.contains_key(*key))
            && serde_json::to_string(row)?.encode_utf16().count() <= 4096
            && capture_id.len() <= 64
            && capture_id
                .as_bytes()
                .first()
                .is_some_and(u8::is_ascii_alphanumeric)
            && capture_id
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"_.-".contains(&b)),
        "invalid capture receipt"
    );
    extension(&row["kind"])?;
    if !row["monitor"].is_null() {
        let monitor = row["monitor"].as_str().context("invalid monitor")?;
        ensure!(
            !monitor.is_empty()
                && monitor.chars().count() <= 128
                && !NONPRINTING
                    .find_iter(monitor)
                    .any(|part| part.as_str() != " "),
            "invalid capture monitor"
        );
    }
    let absolute = |v: &Value| v.as_str().is_some_and(|p| p.starts_with('/'));
    if row["status"] == "success" {
        ensure!(
            absolute(&row["path"])
                && (row["originPath"].is_null() || absolute(&row["originPath"]))
                && row["identity"]
                    .as_str()
                    .is_some_and(|id| file_policy::valid_identity(id, usize::MAX)),
            "invalid capture file"
        );
    } else {
        ensure!(
            row["status"] == "failed"
                && row["kind"] == "recording"
                && ["path", "originPath", "identity"]
                    .iter()
                    .all(|key| row[*key].is_null()),
            "invalid capture status"
        );
    }
    Ok(())
}

fn target(
    row: &Value,
    excluded: &[PathBuf],
    require_version: bool,
) -> Result<(PathBuf, fs::Metadata)> {
    let path = row["path"].as_str().context("missing capture path")?;
    let origin = row["originPath"]
        .as_str()
        .filter(|path| !path.is_empty())
        .unwrap_or(path);
    let identity = row["identity"]
        .as_str()
        .context("missing capture identity")?;
    let (real, info) = file_policy::target(Path::new(origin), identity, excluded)?;
    let extension = extension(&row["kind"])?;
    ensure!(
        real.as_os_str() == path
            && real
                .extension()
                .and_then(|ext| ext.to_str())
                .is_some_and(|ext| ext.eq_ignore_ascii_case(extension))
            && info.is_file()
            && info.len() > 0
            && (!require_version
                || row["fileVersion"].as_str() == Some(&file_policy::version(&info))),
        "capture changed"
    );
    Ok((real, info))
}

fn copy_png(
    path: &Path,
    destination: &mut impl Write,
    maximum: u64,
    version: Option<&str>,
) -> Result<()> {
    let mut file = File::from(open(
        path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    )?);
    let info = file.metadata()?;
    let original = file_policy::version(&info);
    ensure!(info.is_file() && version.is_none_or(|version| version == original));
    if info.len() > maximum {
        return Err(CaptureError("Capture image exceeds the size limit.").into());
    }
    let mut header = [0; 24];
    if file.read_exact(&mut header).is_err()
        || &header[..16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
    {
        return Err(CaptureError("Capture image is not a PNG.").into());
    }
    let width = u32::from_be_bytes(header[16..20].try_into()?);
    let height = u32::from_be_bytes(header[20..24].try_into()?);
    if !(1..=8192).contains(&width) || !(1..=8192).contains(&height) || width * height > 16_777_216
    {
        return Err(CaptureError("Capture image exceeds the dimensions limit.").into());
    }
    file.rewind()?;
    let copied = io::copy(&mut (&mut file).take(info.len()), destination)?;
    ensure!(copied == info.len() && file_policy::version(&file.metadata()?) == original);
    Ok(())
}

fn random_hex<const N: usize>() -> Result<String> {
    let mut bytes = [0; N];
    File::open("/dev/urandom")?.read_exact(&mut bytes)?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

async fn edit(path: &Path, row: &Value, excluded: &[PathBuf]) -> Result<Value> {
    let scratch = tempfile::Builder::new()
        .prefix("rice-capture-edit-")
        .tempdir_in(runtime()?)?;
    let private = tempfile::NamedTempFile::new_in(scratch.path())?;
    let source = scratch.path().join("source.png");
    let mut input = private.persist_noclobber(&source)?;
    copy_png(path, &mut input, EDIT_BYTES, row["fileVersion"].as_str())?;
    drop(input);
    target(row, excluded, true)?;
    let output = scratch.path().join("edited.png");
    let config = scratch.path().join("satty.toml");
    fs::write(&config, "[general]\n")?;

    let mut term = signal(SignalKind::terminate())?;
    let mut child = Command::new("satty")
        .arg("--config")
        .arg(config)
        .arg("--filename")
        .arg(source)
        .arg("--output-filename")
        .arg(
            output
                .to_str()
                .context("invalid output path")?
                .replace('%', "%%"),
        )
        .args([
            "--copy-command",
            "true",
            "--actions-on-enter",
            "save-to-file,exit",
            "--actions-on-escape",
            "exit",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| {
            if error.kind() == io::ErrorKind::NotFound {
                anyhow::Error::from(CaptureError("Satty is unavailable."))
            } else {
                error.into()
            }
        })?;
    let status = tokio::select! {
        result = child.wait() => result?,
        _ = term.recv() => {
            child.kill().await?;
            bail!("capture edit interrupted");
        }
    };
    if !status.success() {
        return Err(CaptureError("Satty could not edit the capture copy.").into());
    }
    if !output.try_exists()? {
        return Ok(json!({"ok": true}));
    }

    let parent = path.parent().context("missing capture directory")?;
    ensure!(file_policy::allowed(parent, excluded).as_deref() == Some(parent));
    let mut staged = tempfile::Builder::new()
        .prefix(".rice-capture-edit-")
        .tempfile_in(parent)?;
    copy_png(&output, staged.as_file_mut(), EDIT_BYTES, None)?;
    staged.as_file().sync_all()?;
    let stem = path
        .file_stem()
        .and_then(|stem| stem.to_str())
        .unwrap_or("capture");
    let stem = stem.chars().take(48).collect::<String>();
    let edited = parent.join(format!("{stem}-edited-{}.png", random_hex::<4>()?));
    staged.persist_noclobber(&edited)?;
    Ok(json!({"ok": true, "path": edited}))
}

async fn work(request: &Value) -> Result<Value> {
    let operation = request["operation"].as_str().context("missing operation")?;
    let row = &request["row"];
    let excluded =
        file_policy::exclusions(request.get("exclusions")).context("invalid exclusions")?;
    if operation == "ingest" {
        validate_receipt(row)?;
        if row["status"] == "failed" {
            return Ok(json!({"ok": true, "row": row}));
        }
    } else {
        ensure!(matches!(operation, "check" | "pin" | "edit") && row["status"] == "success");
    }
    let (path, info) = target(row, &excluded, operation != "ingest")?;
    match operation {
        "ingest" => {
            let mut row = row.clone();
            row["name"] = json!(path.file_name().and_then(|name| name.to_str()));
            row["fileVersion"] = json!(file_policy::version(&info));
            Ok(json!({"ok": true, "row": row}))
        }
        "check" => Ok(json!({"ok": true})),
        "pin" if row["kind"] == "screenshot" => {
            let mut bytes = Vec::new();
            copy_png(&path, &mut bytes, PIN_BYTES, row["fileVersion"].as_str())?;
            target(row, &excluded, true)?;
            Ok(json!({"ok": true, "image": STANDARD.encode(bytes)}))
        }
        "edit" if row["kind"] == "screenshot" => edit(&path, row, &excluded).await,
        _ => bail!("invalid capture action"),
    }
}

pub async fn emit(kind: &str, file: &Path, id: &str, monitor: &str, status: &str) -> Result<()> {
    let id = if id.is_empty() {
        random_hex::<16>()?
    } else {
        id.to_owned()
    };
    let mut receipt = json!({
        "captureId": id, "kind": kind, "status": status, "path": null,
        "originPath": null, "identity": null, "monitor": (!monitor.is_empty()).then_some(monitor)
    });
    if status == "success" {
        let mut validated = || -> Result<()> {
            let real = file_policy::allowed(file, &[]).context("capture outside allowed paths")?;
            ensure!(!file.symlink_metadata()?.is_symlink());
            receipt["path"] = json!(&real);
            receipt["originPath"] = json!((file != real).then_some(file));
            receipt["identity"] = json!(file_policy::identity(&real.metadata()?));
            target(&receipt, &[], false)?;
            Ok(())
        };
        if validated().is_err() {
            if kind != "recording" {
                return Ok(());
            }
            receipt["status"] = json!("failed");
            for field in ["path", "originPath", "identity"] {
                receipt[field] = Value::Null;
            }
        }
    }
    validate_receipt(&receipt)?;

    let deadline = Duration::from_millis(500);
    let output = timeout(
        deadline,
        Command::new("systemctl")
            .kill_on_drop(true)
            .args([
                "--user",
                "show",
                "--property=MainPID",
                "--value",
                "rice-shell.service",
            ])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output(),
    )
    .await??;
    let pid = std::str::from_utf8(&output.stdout)?.trim();
    ensure!(
        output.status.success() && !pid.starts_with('0') && pid.parse::<u32>().is_ok_and(|p| p > 0)
    );
    let payload = receipt.to_string();
    for binary in ["qs", "quickshell"] {
        let attempt = timeout(
            deadline,
            Command::new(binary)
                .kill_on_drop(true)
                .args([
                    "ipc",
                    "--pid",
                    pid,
                    "call",
                    "rice",
                    "captureResult",
                    &payload,
                ])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status(),
        )
        .await;
        match attempt {
            Ok(Err(error)) if error.kind() == io::ErrorKind::NotFound => continue,
            status => {
                ensure!(status??.success());
                return Ok(());
            }
        }
    }
    Ok(())
}

pub async fn run(args: &[String]) -> Result<()> {
    match args {
        [action] if action == "work" => {
            let mut line = Vec::new();
            let reply = async {
                io::stdin()
                    .lock()
                    .take(512 * 1024 + 1)
                    .read_until(b'\n', &mut line)?;
                ensure!(line.len() <= 512 * 1024);
                let request = serde_json::from_slice(&line)?;
                work(&request).await
            }
            .await;
            let reply = reply.unwrap_or_else(|error| {
                let message = error
                    .downcast_ref::<CaptureError>()
                    .map_or(UNAVAILABLE, |error| error.0);
                json!({"ok": false, "error": message})
            });
            println!("{reply}");
        }
        [action, kind, file, extras @ ..] if action == "emit" && extras.len() <= 3 => {
            let at = |index, default| extras.get(index).map_or(default, String::as_str);
            let _ = emit(
                kind,
                Path::new(file),
                at(0, ""),
                at(1, ""),
                at(2, "success"),
            )
            .await;
        }
        _ => bail!("capture-result expects work or emit KIND FILE [ID [MONITOR [STATUS]]]"),
    }
    Ok(())
}
