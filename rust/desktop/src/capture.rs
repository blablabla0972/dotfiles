use anyhow::{Context, Result, bail, ensure};
use serde_json::Value;
use std::ffi::OsStr;
use std::fs::{self, File, OpenOptions};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};
use tokio::process::{Child, Command};
use tokio::signal::unix::{SignalKind, signal};
use tokio::time::{sleep, timeout};

fn command(program: &str) -> Command {
    let mut command = Command::new(program);
    command.kill_on_drop(true).stdin(Stdio::null());
    command
}

async fn capture(geometry: Option<&str>, file: &Path) -> Result<()> {
    let mut grim = command("grim");
    grim.args(["-l", "0"]);
    if let Some(geometry) = geometry {
        grim.args(["-g", geometry]);
    }
    let status = timeout(Duration::from_secs(8), grim.arg(file).status()).await??;
    ensure!(status.success(), "Grim không chụp được màn hình");
    Ok(())
}

async fn freeze(picker: &mut Child) -> Result<()> {
    let pid = picker.id().context("hyprpicker chưa chạy")?;
    let limit = Instant::now() + Duration::from_secs(2);
    while Instant::now() < limit {
        ensure!(
            picker.try_wait()?.is_none(),
            "lớp đóng băng màn hình đã thoát"
        );
        let output = timeout(
            Duration::from_secs(1),
            command("hyprctl").args(["-j", "layers"]).output(),
        )
        .await??;
        ensure!(output.status.success(), "Hyprland không trả lời");
        let data: Value = serde_json::from_slice(&output.stdout)?;
        if data.as_object().is_some_and(|outputs| {
            !outputs.is_empty()
                && outputs.values().all(|output| {
                    output["levels"].as_object().is_some_and(|levels| {
                        levels
                            .values()
                            .filter_map(Value::as_array)
                            .flatten()
                            .any(|layer| {
                                layer["pid"] == pid
                                    && layer["namespace"] == "hyprpicker"
                                    && layer["alpha"].as_f64().is_some_and(|alpha| alpha >= 0.99)
                            })
                    })
                })
        }) {
            sleep(Duration::from_millis(80)).await;
            return Ok(());
        }
        sleep(Duration::from_millis(25)).await;
    }
    bail!("hết thời gian chờ đóng băng màn hình")
}

async fn pictures() -> Result<PathBuf> {
    let from_xdg = timeout(
        Duration::from_secs(1),
        command("xdg-user-dir").arg("PICTURES").output(),
    )
    .await;
    let dir = if let Ok(Ok(result)) = from_xdg
        && result.status.success()
        && let Ok(path) = String::from_utf8(result.stdout)
        && Path::new(path.trim()).is_absolute()
    {
        PathBuf::from(path.trim())
    } else {
        PathBuf::from(std::env::var_os("HOME").context("HOME is unset")?).join("Pictures")
    };
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

async fn publish(source: &Path, dir: &Path) -> Result<PathBuf> {
    let output = timeout(
        Duration::from_secs(1),
        command("date")
            .arg("+Screenshot-%Y%m%d-%H%M%S-%N.png")
            .output(),
    )
    .await??;
    ensure!(output.status.success(), "không tạo được tên ảnh");
    let file = std::str::from_utf8(&output.stdout)?.trim();
    ensure!(
        file.starts_with("Screenshot-") && !file.contains('/'),
        "tên ảnh không hợp lệ"
    );
    let path = dir.join(file);
    let mut pending = tempfile::NamedTempFile::new_in(dir)?;
    std::io::copy(&mut File::open(source)?, pending.as_file_mut())?;
    pending.as_file().sync_all()?;
    pending.persist_noclobber(&path)?;
    Ok(path)
}

async fn workflow(mode: &OsStr, runtime: &Path) -> Result<()> {
    let lock = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .open(runtime.join("hypr-screenshot-region.lock"))?;
    match rustix::fs::flock(&lock, rustix::fs::FlockOperation::NonBlockingLockExclusive) {
        Ok(()) => {}
        Err(rustix::io::Errno::WOULDBLOCK) => return Ok(()),
        Err(error) => return Err(error.into()),
    }
    let temp = tempfile::Builder::new()
        .prefix("hypr-screenshot.")
        .tempdir_in(runtime)?;
    let frame = temp.path().join("capture.png");
    if mode == "full" {
        capture(None, &frame).await?;
        let dir = pictures().await?;
        let edited = command("satty")
            .arg("--filename")
            .arg(&frame)
            .args(["--copy-command", "wl-copy", "--output-filename"])
            .arg(dir.join("Screenshot-%Y%m%d-%H%M%S-%f.png"))
            .args(["--actions-on-enter", "save-to-clipboard"])
            .status()
            .await;
        if !edited.is_ok_and(|status| status.success()) {
            let output = publish(&frame, &dir).await?;
            bail!(
                "trình chỉnh sửa ảnh gặp lỗi. Đã lưu ảnh gốc tại {}",
                output.display()
            );
        }
        return Ok(());
    }
    ensure!(mode == "region", "expected region or full");
    let mut picker = command("hyprpicker")
        .args(["-r", "-z", "-d"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    freeze(&mut picker).await?;
    let selection = command("slurp")
        .args([
            "-b",
            "#18161188",
            "-s",
            "#e6c57222",
            "-c",
            "#e6c572ff",
            "-w",
            "2",
        ])
        .output()
        .await?;
    if selection.status.code() == Some(1) {
        return Ok(());
    }
    ensure!(selection.status.success(), "trình chọn vùng gặp lỗi");
    let geometry = std::str::from_utf8(&selection.stdout)?.trim();
    if geometry.is_empty() {
        return Ok(());
    }
    ensure!(
        picker.try_wait()?.is_none(),
        "lớp đóng băng màn hình đã đóng"
    );
    capture(Some(geometry), &frame).await?;
    let _ = picker.kill().await;
    let output = publish(&frame, &pictures().await?).await?;
    let copy = timeout(
        Duration::from_secs(5),
        command("wl-copy")
            .args(["--type", "image/png"])
            .stdin(Stdio::from(File::open(&output)?))
            .status(),
    )
    .await;
    let _ = crate::capture_result::emit("screenshot", &output, "", "", "success").await;
    ensure!(
        matches!(copy, Ok(Ok(status)) if status.success()),
        "đã lưu {} nhưng không sao chép được clipboard",
        output.display()
    );
    Ok(())
}

pub async fn run(mode: &OsStr, runtime: &Path) -> Result<()> {
    let mut term = signal(SignalKind::terminate())?;
    let mut hup = signal(SignalKind::hangup())?;
    let outcome = tokio::select! {
        result = workflow(mode, runtime) => result,
        _ = tokio::signal::ctrl_c() => return Ok(()),
        _ = term.recv() => return Ok(()),
        _ = hup.recv() => return Ok(()),
    };
    if let Err(error) = &outcome {
        let _ = timeout(
            Duration::from_secs(2),
            command("notify-send")
                .args([
                    "-u",
                    "critical",
                    "-a",
                    "Rice Screenshot",
                    "--",
                    "Lỗi chụp màn hình",
                    &error.to_string(),
                ])
                .status(),
        )
        .await;
    }
    outcome
}
