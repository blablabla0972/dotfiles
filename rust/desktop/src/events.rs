use anyhow::{Context, Result, bail};
use rustix::fs::inotify::{self, CreateFlags, ReadFlags, WatchFlags};
use serde_json::json;
use std::env;
use std::ffi::OsStr;
use std::mem::MaybeUninit;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use tokio::io::unix::AsyncFd;
use tokio::task::JoinHandle;

use crate::{Events, emit};

pub struct FileWatcher(JoinHandle<()>);

impl Drop for FileWatcher {
    fn drop(&mut self) {
        self.0.abort();
    }
}

impl FileWatcher {
    pub fn active(&self) -> bool {
        !self.0.is_finished()
    }

    pub fn start(config: &Path, events: Events) -> Result<Self> {
        let state = match env::var_os("XDG_STATE_HOME").filter(|value| !value.is_empty()) {
            Some(dir) => PathBuf::from(dir),
            None => {
                PathBuf::from(env::var_os("HOME").context("HOME is unset")?).join(".local/state")
            }
        };
        let fd = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
        let flags = WatchFlags::CLOSE_WRITE
            | WatchFlags::CREATE
            | WatchFlags::MOVED_TO
            | WatchFlags::MOVED_FROM
            | WatchFlags::DELETE
            | WatchFlags::DELETE_SELF
            | WatchFlags::MOVE_SELF;
        let config_watch = inotify::add_watch(&fd, config.join("rice/theme"), flags)?;
        let state_watch = inotify::add_watch(&fd, state.join("desktop-wallpaper"), flags)?;
        // SAFETY: the OwnedFd remains inside AsyncFd for the task lifetime and is not closed elsewhere.
        let watch = unsafe { AsyncFd::register(fd)? };
        Ok(Self(tokio::spawn(async move {
            let result: Result<()> = async {
                let mut buffer = [MaybeUninit::uninit(); 4096];
                let mut reader = inotify::Reader::new(watch.get_ref(), &mut buffer);
                loop {
                    let mut ready = watch.readable().await?;
                    let mut changed = false;
                    loop {
                        let entry = match reader.next() {
                            Ok(entry) => entry,
                            Err(rustix::io::Errno::INTR) => continue,
                            Err(rustix::io::Errno::AGAIN) => {
                                ready.clear_ready();
                                break;
                            }
                            Err(error) => return Err(error.into()),
                        };
                        let flags = entry.events();
                        if flags.intersects(
                            ReadFlags::DELETE_SELF | ReadFlags::MOVE_SELF | ReadFlags::IGNORED,
                        ) {
                            bail!("theme watch directory changed");
                        }
                        let name = entry
                            .file_name()
                            .map(|name| OsStr::from_bytes(name.to_bytes()));
                        changed |= flags.contains(ReadFlags::QUEUE_OVERFLOW)
                            || (entry.wd() == config_watch
                                && name == Some(OsStr::new("neutral.json")))
                            || (entry.wd() == state_watch
                                && name == Some(OsStr::new("adaptive-theme.json")));
                    }
                    if changed {
                        emit(&events, json!({"event": "theme-files"}));
                    }
                }
            }
            .await;
            if let Err(error) = result {
                eprintln!("rice-desktop: file watcher: {error}");
                emit(&events, json!({"event": "watch-disabled"}));
            }
        })))
    }
}
