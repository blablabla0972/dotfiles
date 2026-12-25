use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::env;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::process::{Child, Command};
use tokio::sync::Mutex;
use tokio::time::{sleep, timeout};

#[derive(Default)]
pub struct Video(Mutex<Option<Child>>);

impl Video {
    pub async fn call(&self, args: &[&str]) -> Result<Value> {
        let mut video = self.0.lock().await;
        match args {
            ["status"] => Ok(
                json!({"video": video.as_mut().is_some_and(|child| matches!(child.try_wait(), Ok(None)))}),
            ),
            ["stop-video"] => {
                if let Some(mut child) = video.take() {
                    child.kill().await?;
                }
                Ok(Value::Null)
            }
            ["video", path] | ["video", path, _] => {
                let path = crate::validate_file(path)?;
                ensure!(
                    path.extension()
                        .and_then(|ext| ext.to_str())
                        .is_some_and(|ext| matches!(
                            ext.to_ascii_lowercase().as_str(),
                            "mp4" | "webm" | "mkv" | "mov" | "avi"
                        )),
                    "expected a local video"
                );
                let output = args.get(2).copied().unwrap_or("ALL");
                ensure!(
                    output == "ALL"
                        || (!output.is_empty()
                            && output.len() <= 64
                            && output
                                .bytes()
                                .all(|c| c.is_ascii_alphanumeric() || b"-_.".contains(&c))),
                    "invalid output name"
                );
                let program = env::current_exe()?.with_file_name("mpvpaper");
                let program = if program.is_file() {
                    program.as_path()
                } else {
                    Path::new("mpvpaper")
                };
                let mut child = Command::new(program)
                    .kill_on_drop(true)
                    .args(["-o", "no-config no-audio loop-file=inf", output])
                    .arg(path)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .spawn()
                    .context("start mpvpaper")?;
                sleep(Duration::from_millis(350)).await;
                ensure!(
                    child.try_wait()?.is_none(),
                    "mpvpaper could not open that video/output"
                );
                if let Some(mut old) = video.replace(child) {
                    old.kill().await?;
                }
                Ok(Value::Null)
            }
            ["query"] => {
                let output = timeout(
                    Duration::from_secs(2),
                    Command::new("swww")
                        .kill_on_drop(true)
                        .arg("query")
                        .output(),
                )
                .await??;
                ensure!(output.status.success(), "wallpaper daemon did not answer");
                Ok(json!(String::from_utf8(output.stdout)?.trim()))
            }
            _ => bail!("invalid wallpaper action"),
        }
    }
}
