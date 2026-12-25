//! Shutdown capture reads stdin and never sends IPC back to the compositor.

use percent_encoding::{AsciiSet, NON_ALPHANUMERIC, percent_decode_str, utf8_percent_encode};
use rustix::fs::{FlockOperation, Mode, OFlags, flock, open};
use rustix::process::getuid;
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, DirBuilder, File};
use std::io::{self, Read, Write as _};
use std::ops::RangeInclusive;
use std::os::unix::fs::{DirBuilderExt, MetadataExt};
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::UnixStream;
use unicode_general_category::{GeneralCategory, get_general_category};

mod launch;
mod layout;
use launch::{Owned, Request, app_class, clients, identity, matches};

const LIMIT: usize = 262_144;
const CWD_ESCAPES: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~')
    .remove(b'/');

enum CaptureError {
    Io(io::Error),
    Invalid,
    Unicode,
    Index,
    Environment,
    Command(&'static str),
}

type Result<T> = std::result::Result<T, CaptureError>;

impl From<io::Error> for CaptureError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<rustix::io::Errno> for CaptureError {
    fn from(error: rustix::io::Errno) -> Self {
        Self::Io(error.into())
    }
}

impl CaptureError {
    fn name(&self) -> &'static str {
        match self {
            Self::Io(error) => match error.kind() {
                io::ErrorKind::NotFound => "FileNotFoundError",
                io::ErrorKind::PermissionDenied => "PermissionError",
                io::ErrorKind::WouldBlock => "BlockingIOError",
                io::ErrorKind::AlreadyExists => "FileExistsError",
                io::ErrorKind::IsADirectory => "IsADirectoryError",
                io::ErrorKind::NotADirectory => "NotADirectoryError",
                _ => "OSError",
            },
            Self::Invalid => "ValueError",
            Self::Unicode => "UnicodeDecodeError",
            Self::Index => "IndexError",
            Self::Environment => "KeyError",
            Self::Command(name) => name,
        }
    }
}

fn home() -> Result<PathBuf> {
    if let Some(path) = env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
    {
        return Ok(path);
    }
    match env::home_dir() {
        Some(path) if path.as_os_str().is_empty() => Ok(PathBuf::from("/")),
        Some(path) => Ok(path),
        None => Err(CaptureError::Environment),
    }
}

fn xdg(name: &str, fallback: &str) -> Result<PathBuf> {
    if let Some(path) = env::var_os(name)
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
    {
        return Ok(path);
    }
    Ok(home()?.join(fallback))
}

fn read_bounded(reader: impl Read, limit: usize) -> io::Result<Vec<u8>> {
    let mut data = Vec::new();
    reader.take((limit + 1) as u64).read_to_end(&mut data)?;
    Ok(data)
}

fn decode(data: Vec<u8>) -> Result<String> {
    String::from_utf8(data).map_err(|_| CaptureError::Unicode)
}

fn read_text(path: &Path, limit: usize) -> Result<String> {
    let file = File::from(open(
        path,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    )?);
    if !file.metadata()?.is_file() {
        return Err(CaptureError::Invalid);
    }
    let data = read_bounded(file, limit)?;
    if data.len() > limit {
        return Err(CaptureError::Invalid);
    }
    decode(data)
}

fn enabled() -> bool {
    let Some(value) = xdg("XDG_CONFIG_HOME", ".config")
        .and_then(|config| {
            read_text(
                &config.join("rice-settings/preferences.json"),
                crate::settings_store::LIMIT,
            )
        })
        .ok()
        .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
    else {
        return false;
    };
    (value["version"].as_f64() == Some(1.0) || value["version"] == true)
        && value["ui"]["automaticSessionRestore"] == true
}

fn snapshot_lock(state: &Path, nonblocking: bool) -> Result<File> {
    let mut builder = DirBuilder::new();
    builder.mode(0o700);
    let exists = |error| if state.is_dir() { Ok(()) } else { Err(error) };
    match builder.create(state) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            fs::create_dir_all(state.parent().ok_or(CaptureError::Invalid)?)?;
            builder.create(state).or_else(exists)?;
        }
        result => result.or_else(exists)?,
    }
    let uid = getuid().as_raw();
    let info = state.symlink_metadata()?;
    if !info.is_dir() || info.uid() != uid || info.mode() & 0o077 != 0 {
        return Err(CaptureError::Invalid);
    }
    let lock = File::from(open(
        state.join("snapshot.lock"),
        OFlags::RDWR | OFlags::CREATE | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::RUSR | Mode::WUSR,
    )?);
    let info = lock.metadata()?;
    if !info.is_file() || info.uid() != uid || info.mode() & 0o077 != 0 {
        return Err(CaptureError::Invalid);
    }
    let operation = if nonblocking {
        FlockOperation::NonBlockingLockExclusive
    } else {
        FlockOperation::LockExclusive
    };
    flock(&lock, operation)?;
    Ok(lock)
}

fn atomic_write(path: &Path, data: &str) -> Result<()> {
    let parent = path.parent().ok_or(CaptureError::Invalid)?;
    let mut temp = tempfile::Builder::new()
        .prefix(".session-")
        .tempfile_in(parent)?;
    temp.write_all(data.as_bytes())?;
    temp.as_file().sync_all()?;
    temp.persist(path).map_err(|error| error.error)?;
    File::from(open(
        parent,
        OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
        Mode::empty(),
    )?)
    .sync_all()?;
    Ok(())
}

fn digest(signature: &str, payload: &str) -> String {
    crate::settings_store::sha256(format!("{signature}\n{payload}").as_bytes())
}

fn valid_signature(value: &str) -> bool {
    (1..=180).contains(&value.chars().count())
        && value.chars().all(|c| {
            matches!(c, '_' | '-')
                || get_general_category(c)
                    .abbreviation()
                    .starts_with(['L', 'N'])
        })
}

fn printable(value: &str) -> bool {
    value.chars().all(|c| {
        c == ' '
            || !get_general_category(c)
                .abbreviation()
                .starts_with(['C', 'Z'])
    })
}

fn unquote(value: &str) -> Result<String> {
    percent_decode_str(value)
        .decode_utf8()
        .map(|value| value.into_owned())
        .map_err(|_| CaptureError::Unicode)
}

fn field(value: &str) -> Result<String> {
    let value = unquote(value)?;
    if !(1..=256).contains(&value.chars().count()) || value.chars().any(|c| c < ' ') {
        return Err(CaptureError::Invalid);
    }
    Ok(value)
}

fn workspace(value: &str) -> Result<String> {
    let value = field(value)?;
    let numeric =
        value.len() <= 9 && !value.starts_with('0') && value.bytes().all(|c| c.is_ascii_digit());
    let named = value
        .strip_prefix("name:")
        .or_else(|| value.strip_prefix("special:"))
        .is_some_and(|label| (1..=128).contains(&label.chars().count()));
    if numeric || named || value == "special" {
        Ok(value)
    } else {
        Err(CaptureError::Invalid)
    }
}

fn decimal_digit(c: char) -> Option<u32> {
    if c.is_ascii() {
        return c.to_digit(10);
    }
    if get_general_category(c) != GeneralCategory::DecimalNumber {
        return None;
    }
    // Decimal_Number code points occur in contiguous zero-to-nine groups.
    let mut first = c as u32;
    while char::from_u32(first - 1)
        .is_some_and(|previous| get_general_category(previous) == GeneralCategory::DecimalNumber)
    {
        first -= 1;
    }
    Some((c as u32 - first) % 10)
}

fn decimal(value: &str) -> Result<Option<i64>> {
    let value = value.trim();
    if value.len() <= 20
        && let Ok(number) = value.parse()
    {
        return Ok(Some(number));
    }
    let negative = value.starts_with('-');
    let mut number = Some(0_i64);
    let mut need_digit = true;
    let mut digits = 0;
    for c in value.strip_prefix(['-', '+']).unwrap_or(value).chars() {
        if c == '_' && !need_digit {
            need_digit = true;
            continue;
        }
        let digit = i64::from(decimal_digit(c).ok_or(CaptureError::Invalid)?);
        let digit = if negative { -digit } else { digit };
        number = number.and_then(|n| n.checked_mul(10)?.checked_add(digit));
        need_digit = false;
        digits += 1;
    }
    if need_digit || digits > 4300 {
        return Err(CaptureError::Invalid);
    }
    Ok(number)
}

fn require_number(value: &str, bounds: RangeInclusive<i64>) -> Result<()> {
    if decimal(value)?.is_some_and(|n| bounds.contains(&n)) {
        Ok(())
    } else {
        Err(CaptureError::Invalid)
    }
}

fn working_directory(pid: u32, app: &str) -> Result<Option<String>> {
    let proc = Path::new("/proc").join(pid.to_string());
    if proc.metadata()?.uid() != getuid().as_raw()
        || fs::read_link(proc.join("exe"))?
            .file_name()
            .and_then(|name| name.to_str())
            != Some(app)
    {
        return Ok(None);
    }
    let mut children = String::new();
    for _ in 0..20 {
        children = read_text(
            &proc.join("task").join(pid.to_string()).join("children"),
            4096,
        )?;
        if !children.trim().is_empty() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    let mut shell = None;
    for child in children.split_whitespace() {
        let proc = Path::new("/proc").join(child);
        let exe = fs::read_link(proc.join("exe"))?;
        if matches!(
            exe.file_name().and_then(|name| name.to_str()),
            Some("zsh" | "bash" | "fish" | "sh" | "nu" | "dash" | "elvish"),
        ) && shell.replace(proc).is_some()
        {
            return Ok(None);
        }
    }
    let Some(shell) = shell else { return Ok(None) };
    let path = fs::read_link(shell.join("cwd"))?;
    let Some(cwd) = path.to_str() else {
        return Ok(None);
    };
    if cwd.chars().count() > 1024
        || !path.is_absolute()
        || cwd.contains(['$', '%'])
        || !printable(cwd)
        || !path.starts_with(home()?)
        || path.canonicalize()? != path
    {
        return Ok(None);
    }
    let metadata = path.metadata()?;
    Ok((metadata.is_dir() && metadata.uid() == getuid().as_raw()).then(|| cwd.to_owned()))
}

fn seal(raw: &str, signature: &str) -> Result<String> {
    let rows: Vec<_> = raw.trim_end_matches('\n').split('\n').collect();
    if rows.len() < 3
        || rows.first().copied() != Some(&format!("rice-capture-v2\t{signature}"))
        || rows.last().copied() != Some(&format!("end\t{}", rows.len() - 2))
    {
        return Err(CaptureError::Invalid);
    }
    let mut payload = String::new();
    for row in &rows[1..rows.len() - 1] {
        if row.starts_with("W\t") {
            let (row, pid) = row.rsplit_once('\t').ok_or(CaptureError::Invalid)?;
            let pid = decimal(pid)?
                .and_then(|pid| u32::try_from(pid).ok())
                .filter(|pid| *pid > 0);
            let app = field(row.split('\t').nth(1).ok_or(CaptureError::Index)?)?;
            payload.push_str(row);
            payload.push('\t');
            let terminal = ["alacritty", "foot"]
                .into_iter()
                .find(|name| app.eq_ignore_ascii_case(name));
            if let Some((pid, app)) = pid.zip(terminal)
                && let Ok(Some(cwd)) = working_directory(pid, app)
            {
                payload.push_str(&utf8_percent_encode(&cwd, CWD_ESCAPES).to_string());
            }
        } else {
            payload.push_str(row);
        }
        payload.push('\n');
    }
    Ok(format!(
        "rice-session-v2\t{signature}\t{}\n{payload}",
        digest(signature, &payload),
    ))
}

fn validate(raw: &str) -> Result<(&str, usize)> {
    let (header, payload) = raw.split_once('\n').ok_or(CaptureError::Invalid)?;
    let (v2, signature) = match header.split('\t').collect::<Vec<_>>().as_slice() {
        ["rice-session-v1", signature] => (false, *signature),
        ["rice-session-v2", signature, checksum] if *checksum == digest(signature, payload) => {
            (true, *signature)
        }
        _ => return Err(CaptureError::Invalid),
    };
    if !valid_signature(signature)
        || !raw.ends_with('\n')
        || raw.bytes().filter(|c| *c == b'\n').count() >= 530
    {
        return Err(CaptureError::Invalid);
    }
    let mut monitors = HashSet::new();
    let (mut windows, mut focused) = (0, 0);
    for row in payload.split('\n').filter(|row| !row.is_empty()) {
        let fields = row.split('\t').collect::<Vec<_>>();
        match fields.as_slice() {
            ["M", monitor, ws, "0" | "1", special, screen @ ..]
                if screen.len() == if v2 { 3 } else { 0 } =>
            {
                if !monitors.insert(field(monitor)?) {
                    return Err(CaptureError::Invalid);
                }
                workspace(ws)?;
                if !special.is_empty() {
                    let special = workspace(special)?;
                    if special != "special" && !special.starts_with("special:") {
                        return Err(CaptureError::Invalid);
                    }
                }
                if let [width, height, fingerprint] = screen {
                    require_number(width, 1..=65_536)?;
                    require_number(height, 1..=65_536)?;
                    require_number(fingerprint, 0..=i64::from(u32::MAX))?;
                }
            }
            [
                "W",
                app,
                title,
                ws,
                monitor,
                x,
                y,
                width,
                height,
                floating,
                pinned,
                full,
                client_full,
                view @ ..,
            ] if view.len() == if v2 { 2 } else { 0 } => {
                if !monitors.contains(&field(monitor)?) {
                    return Err(CaptureError::Invalid);
                }
                if let [active, cwd] = view {
                    if !matches!(*active, "0" | "1") {
                        return Err(CaptureError::Invalid);
                    }
                    let cwd = unquote(cwd)?;
                    if !cwd.is_empty()
                        && (!cwd.starts_with('/') || !printable(&cwd) || cwd.chars().count() > 1024)
                    {
                        return Err(CaptureError::Invalid);
                    }
                    focused += usize::from(*active == "1");
                }
                for pos in [x, y] {
                    require_number(pos, -65_536..=65_536)?;
                }
                for size in [width, height] {
                    require_number(size, 1..=65_536)?;
                }
                require_number(title, 0..=i64::from(u32::MAX))?;
                for flag in [floating, pinned] {
                    require_number(flag, 0..=1)?;
                }
                for mode in [full, client_full] {
                    require_number(mode, 0..=3)?;
                }
                field(app)?;
                workspace(ws)?;
                windows += 1;
            }
            _ => return Err(CaptureError::Invalid),
        }
    }
    if monitors.is_empty() || windows > 512 || focused > 1 {
        return Err(CaptureError::Invalid);
    }
    Ok((signature, windows))
}

fn valid_saved_signature(raw: &str) -> Option<&str> {
    if raw.len() > LIMIT {
        return None;
    }
    let (signature, windows) = validate(raw).ok()?;
    (windows != 0).then_some(signature)
}

fn save_locked(state: &Path, raw: &str, signature: &str) -> Result<()> {
    if raw.len() > LIMIT {
        return Err(CaptureError::Invalid);
    }
    let latest = state.join("latest.tsv");
    if let Ok(old) = read_text(&latest, LIMIT)
        && let Some(old_signature) = valid_saved_signature(&old)
    {
        let backup = state.join("previous.tsv");
        if old_signature != signature
            || !read_text(&backup, LIMIT).is_ok_and(|data| valid_saved_signature(&data).is_some())
        {
            atomic_write(&backup, &old)?;
        }
        if old == raw {
            return Ok(());
        }
    }
    atomic_write(&latest, raw)
}

fn directories(signature: &str) -> Result<(PathBuf, PathBuf)> {
    let runtime = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").ok_or(CaptureError::Environment)?)
        .join("hypr")
        .join(signature);
    let state = xdg("XDG_STATE_HOME", ".local/state")?.join("rice-session-restore");
    Ok((runtime, state))
}

fn captured(raw: &str, signature: &str) -> Result<String> {
    if raw.len() > LIMIT {
        return Err(CaptureError::Invalid);
    }
    if raw.starts_with(&format!("rice-session-v1\t{signature}\n")) {
        Ok(raw.to_owned())
    } else {
        seal(raw, signature)
    }
}

fn save_capture(state: &Path, guard: &Path, raw: &str) -> Result<bool> {
    let (signature, windows) = validate(raw)?;
    if windows == 0 {
        return Ok(false);
    }
    save_locked(state, raw, signature)?;
    remove_optional(guard)?;
    Ok(true)
}

fn remove_optional(path: &Path) -> Result<()> {
    match fs::remove_file(path) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        result => Ok(result?),
    }
}

async fn output(
    args: &[&str],
    input: Option<&[u8]>,
    limit: usize,
    budget: Duration,
) -> Result<String> {
    let (program, args) = args.split_first().ok_or(CaptureError::Invalid)?;
    let mut child = tokio::process::Command::new(program)
        .args(args)
        .kill_on_drop(true)
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    tokio::time::timeout(budget, async {
        if let Some(input) = input {
            child
                .stdin
                .take()
                .ok_or(CaptureError::Invalid)?
                .write_all(input)
                .await?;
        }
        let mut bytes = Vec::new();
        child
            .stdout
            .take()
            .ok_or(CaptureError::Invalid)?
            .take(limit as u64 + 1)
            .read_to_end(&mut bytes)
            .await?;
        if bytes.len() > limit {
            return Err(CaptureError::Invalid);
        }
        if !child.wait().await?.success() {
            return Err(CaptureError::Command("CalledProcessError"));
        }
        decode(bytes)
    })
    .await
    .map_err(|_| CaptureError::Command("TimeoutExpired"))?
}

async fn command(args: &[&str]) -> Result<String> {
    output(args, None, 2 * 1024 * 1024, Duration::from_secs(2)).await
}

async fn query(name: &str) -> Result<Value> {
    serde_json::from_str(&command(&["hyprctl", "-j", name]).await?)
        .map_err(|_| CaptureError::Command("JSONDecodeError"))
}

fn process_start(pid: i32) -> Result<u64> {
    let stat = read_text(&Path::new("/proc").join(pid.to_string()).join("stat"), 4096)?;
    let (_, tail) = stat.rsplit_once(") ").ok_or(CaptureError::Invalid)?;
    tail.split_whitespace()
        .nth(19)
        .ok_or(CaptureError::Index)?
        .parse()
        .map_err(|_| CaptureError::Invalid)
}

fn preparation_active(marker: &Path) -> Result<bool> {
    let raw = match read_text(marker, 64) {
        Ok(raw) => raw,
        Err(CaptureError::Io(error)) if error.kind() == io::ErrorKind::NotFound => {
            return Ok(false);
        }
        Err(CaptureError::Invalid | CaptureError::Unicode) => return Ok(false),
        Err(error) => return Err(error),
    };
    let mut parts = raw.split_whitespace();
    let Some(pid) = parts
        .next()
        .and_then(|p| p.parse::<i32>().ok())
        .filter(|p| *p > 1)
    else {
        return Ok(false);
    };
    let Some(start) = parts
        .next()
        .and_then(|p| p.parse::<u64>().ok())
        .filter(|_| parts.next().is_none())
    else {
        return Ok(false);
    };
    match process_start(pid) {
        Ok(actual) => Ok(actual == start),
        Err(CaptureError::Io(error))
            if matches!(error.kind(), io::ErrorKind::NotFound)
                || error.raw_os_error() == Some(libc::ESRCH) =>
        {
            Ok(false)
        }
        Err(CaptureError::Index | CaptureError::Invalid | CaptureError::Unicode) => Ok(false),
        Err(error) => Err(error),
    }
}

fn monotonic() -> i64 {
    rustix::time::clock_gettime(rustix::time::ClockId::Monotonic).tv_sec
}

fn readiness_deadline(guard: &Path) -> Result<i64> {
    let marker = match read_text(guard, 64) {
        Ok(marker) => marker,
        Err(CaptureError::Io(error)) if error.kind() == io::ErrorKind::NotFound => return Ok(0),
        Err(error) => return Err(error),
    };
    Ok(marker
        .strip_prefix("readiness ")
        .filter(|value| value.bytes().all(|b| b.is_ascii_digit()))
        .and_then(|value| value.parse().ok())
        .unwrap_or(0))
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct SavedWindow {
    app: String,
    title_hash: u32,
    workspace: String,
    monitor: String,
    x: i64,
    y: i64,
    width: i64,
    height: i64,
    floating: bool,
    pinned: bool,
    fullscreen: i64,
    fullscreen_client: i64,
    cwd: String,
    active: bool,
    screen: Option<(i64, i64, u32)>,
}

impl SavedWindow {
    fn label(&self) -> &str {
        self.workspace
            .strip_prefix("name:")
            .unwrap_or(&self.workspace)
    }
}

#[derive(Debug)]
struct SavedMonitor {
    name: String,
    focused: bool,
    screen: Option<(i64, i64, u32)>,
}

fn title_hash(value: &str) -> u32 {
    value.bytes().fold(2_166_136_261u32, |hash, byte| {
        (hash ^ u32::from(byte)).wrapping_mul(16_777_619)
    })
}

fn saved_snapshot(raw: &str) -> Result<(&str, Vec<SavedMonitor>, Vec<SavedWindow>)> {
    let (signature, count) = validate(raw)?;
    let (header, payload) = raw.split_once('\n').ok_or(CaptureError::Invalid)?;
    let v2 = header.starts_with("rice-session-v2\t");
    let mut monitors: Vec<SavedMonitor> = Vec::new();
    let mut windows = Vec::with_capacity(count);
    let number = |part| decimal(part)?.ok_or(CaptureError::Invalid);
    for row in payload.split('\n').filter(|row| !row.is_empty()) {
        let parts = row.split('\t').collect::<Vec<_>>();
        if parts[0] == "M" {
            monitors.push(SavedMonitor {
                name: field(parts[1])?,
                focused: parts[3] == "1",
                screen: if v2 {
                    Some((
                        number(parts[5])?,
                        number(parts[6])?,
                        number(parts[7])? as u32,
                    ))
                } else {
                    None
                },
            });
        } else {
            let monitor = field(parts[4])?;
            let screen = monitors
                .iter()
                .find(|m| m.name == monitor)
                .and_then(|m| m.screen);
            windows.push(SavedWindow {
                app: caseless::default_case_fold_str(&field(parts[1])?),
                title_hash: number(parts[2])? as u32,
                workspace: workspace(parts[3])?,
                monitor,
                x: number(parts[5])?,
                y: number(parts[6])?,
                width: number(parts[7])?,
                height: number(parts[8])?,
                floating: number(parts[9])? == 1,
                pinned: number(parts[10])? == 1,
                fullscreen: number(parts[11])?,
                fullscreen_client: number(parts[12])?,
                active: v2 && parts[13] == "1",
                cwd: if v2 {
                    unquote(parts[14])?
                } else {
                    String::new()
                },
                screen,
            });
        }
    }
    Ok((signature, monitors, windows))
}

fn load_snapshot(state: &Path, current: &str) -> (Vec<SavedMonitor>, Vec<SavedWindow>) {
    for name in ["latest.tsv", "previous.tsv"] {
        if let Ok(raw) = read_text(&state.join(name), LIMIT)
            && let Ok((signature, monitors, windows)) = saved_snapshot(&raw)
            && !windows.is_empty()
        {
            return if signature == current {
                (Vec::new(), Vec::new())
            } else {
                (monitors, windows)
            };
        }
    }
    (Vec::new(), Vec::new())
}

fn monitor_on(monitor: &Value) -> bool {
    monitor["disabled"] == false && monitor["mirrorOf"] == "none"
}

fn scale_tile(
    window: &SavedWindow,
    windows: &[SavedWindow],
    dx: i64,
    dy: i64,
) -> (i64, i64, i64, i64) {
    let group = windows
        .iter()
        .filter(|w| {
            w.workspace == window.workspace
                && w.monitor == window.monitor
                && !w.floating
                && w.fullscreen == 0
        })
        .collect::<Vec<_>>();
    if group.is_empty() || window.fullscreen != 0 {
        return (window.x, window.y, window.width, window.height);
    }
    let axis = |pos: fn(&SavedWindow) -> i64, size: fn(&SavedWindow) -> i64, delta| {
        let lo = group.iter().map(|w| pos(w)).min().unwrap_or(0);
        let hi = group.iter().map(|w| pos(w) + size(w)).max().unwrap_or(1);
        let (first, last) = (pos(window), pos(window) + size(window));
        let shift = |edge, start: bool| {
            if edge == lo || edge == hi {
                return edge + if edge == hi { delta } else { 0 };
            }
            let other = group
                .iter()
                .map(|w| pos(w) + if start { size(w) } else { 0 })
                .min_by_key(|opposite| i64::abs(edge - opposite))
                .unwrap_or(edge);
            edge + (delta as f64 * ((edge + other) as f64 / 2.0 - lo as f64) / (hi - lo) as f64)
                .round_ties_even() as i64
        };
        let first = shift(first, true);
        (first, (shift(last, false) - first).max(1))
    };
    let (x, width) = axis(|w| w.x, |w| w.width, dx);
    let (y, height) = axis(|w| w.y, |w| w.height, dy);
    (x, y, width, height)
}

fn remap_monitors(
    windows: &mut [SavedWindow],
    monitors: &[SavedMonitor],
    current: &[Value],
) -> Result<()> {
    let outputs = current
        .iter()
        .filter(|m| monitor_on(m))
        .map(|m| Ok((m["name"].as_str().ok_or(CaptureError::Invalid)?, m)))
        .collect::<Result<Vec<_>>>()?;
    let Some(&fallback) = outputs
        .iter()
        .find(|(_, m)| m["focused"] == true)
        .or_else(|| outputs.first())
    else {
        return Ok(());
    };
    let saved = monitors
        .iter()
        .filter(|m| windows.iter().any(|w| w.monitor == m.name))
        .collect::<Vec<_>>();
    let mut map = HashMap::new();
    let mut used = HashSet::new();
    for old in &saved {
        let Some((_, _, fingerprint)) = old.screen else {
            continue;
        };
        if saved
            .iter()
            .filter(|m| m.screen.is_some_and(|s| s.2 == fingerprint))
            .count()
            != 1
        {
            continue;
        }
        let mut candidates = outputs.iter().filter(|(_, m)| {
            m["fingerprint"].as_u64() == Some(fingerprint.into())
                || m["description"]
                    .as_str()
                    .is_some_and(|desc| !desc.is_empty() && title_hash(desc) == fingerprint)
        });
        if let Some(&candidate) = candidates.next()
            && candidates.next().is_none()
            && used.insert(candidate.0)
        {
            map.insert(old.name.as_str(), candidate);
        }
    }
    for old in &saved {
        if !map.contains_key(old.name.as_str())
            && let Some(&output) = outputs.iter().find(|(name, _)| *name == old.name)
            && used.insert(output.0)
        {
            map.insert(old.name.as_str(), output);
        }
    }
    let mut unused = outputs
        .iter()
        .copied()
        .filter(|(name, _)| !used.contains(name));
    for old in &saved {
        map.entry(&old.name)
            .or_insert_with(|| unused.next().unwrap_or(fallback));
    }
    let originals = windows.to_vec();
    for window in windows {
        let (name, display) = map
            .get(window.monitor.as_str())
            .copied()
            .unwrap_or(fallback);
        if let Some((old_width, old_height, _)) = window.screen
            && !display["width"].is_null()
        {
            let mut width = display["width"].as_i64().ok_or(CaptureError::Invalid)?;
            let mut height = display["height"].as_i64().ok_or(CaptureError::Invalid)?;
            let transform = display["transform"].as_i64().ok_or(CaptureError::Invalid)?;
            let scale = display["scale"]
                .as_f64()
                .filter(|s| s.is_finite() && *s > 0.0)
                .ok_or(CaptureError::Invalid)?;
            if transform % 2 != 0 {
                std::mem::swap(&mut width, &mut height);
            }
            let (width, height) = (
                (width as f64 / scale + 0.5) as i64,
                (height as f64 / scale + 0.5) as i64,
            );
            if !(1..=65536).contains(&width) || !(1..=65536).contains(&height) {
                return Err(CaptureError::Invalid);
            }
            if (width, height) != (old_width, old_height) {
                if window.floating {
                    let scale = |n, now, before| {
                        (n as f64 * now as f64 / before as f64).round_ties_even() as i64
                    };
                    window.x = scale(window.x, width, old_width);
                    window.y = scale(window.y, height, old_height);
                    window.width = scale(window.width, width, old_width).max(1);
                    window.height = scale(window.height, height, old_height).max(1);
                } else {
                    (window.x, window.y, window.width, window.height) =
                        scale_tile(window, &originals, width - old_width, height - old_height);
                }
            }
        }
        window.monitor = name.to_owned();
    }
    Ok(())
}

struct Events(UnixStream);

impl Events {
    async fn connect(runtime: &Path) -> Result<Self> {
        Ok(Self(
            tokio::time::timeout(
                Duration::from_secs(2),
                UnixStream::connect(runtime.join(".socket2.sock")),
            )
            .await
            .map_err(|_| CaptureError::Command("TimeoutError"))??,
        ))
    }

    async fn wait(&mut self, deadline: Instant, allow_reload: bool) -> Result<bool> {
        let mut buffer = [0u8; 65536];
        let mut size = match self.0.try_read(&mut buffer) {
            Ok(size) => size,
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                if let Ok(read) =
                    tokio::time::timeout_at(deadline.into(), self.0.read(&mut buffer)).await
                {
                    read?
                } else {
                    return Ok(false);
                }
            }
            Err(error) => return Err(error.into()),
        };
        while size != 0 && buffer[size - 1] != b'\n' && size < buffer.len() {
            let read =
                tokio::time::timeout(Duration::from_secs(2), self.0.read(&mut buffer[size..]))
                    .await
                    .map_err(|_| CaptureError::Command("TimeoutError"))??;
            if read == 0 {
                break;
            }
            size += read;
        }
        if !buffer[..size].ends_with(b"\n") {
            return Err(CaptureError::Invalid);
        }
        for line in buffer[..size].split(|&b| b == b'\n') {
            let event = line.split(|&b| b == b'>').next().unwrap_or_default();
            if matches!(event, b"monitorremoved" | b"monitorremovedv2")
                || (!allow_reload && event == b"configreloaded")
            {
                return Err(CaptureError::Invalid);
            }
        }
        Ok(true)
    }
}

struct Report {
    file: File,
    partial: bool,
    retry: bool,
}

impl Report {
    fn record(&mut self, code: &str) -> Result<()> {
        self.retry |= code == "autostart-timeout";
        self.partial |= !matches!(
            code,
            "matched" | "verified" | "no-layout" | "wait-area" | "wait-focus" | "started"
        );
        writeln!(self.file, "{code}")?;
        self.file.flush()?;
        Ok(())
    }
}

#[derive(Default)]
struct Activity {
    instance: Option<String>,
    generation: u64,
}

impl Activity {
    async fn send(&mut self, action: &str, mut payload: Value) {
        let mut args = vec!["rice-activity"];
        if action == "start" {
            self.generation = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_millis() as u64;
        } else if let Some(instance) = &self.instance {
            args.extend(["--instance", instance]);
        } else {
            return;
        }
        args.extend(["send", action]);
        payload["id"] = json!("rice.session");
        payload["generation"] = json!(self.generation);
        if let Ok(reply) = output(
            &args,
            Some(payload.to_string().as_bytes()),
            4096,
            Duration::from_millis(1200),
        )
        .await
            && action == "start"
            && let Ok(value) = serde_json::from_str::<Value>(&reply)
        {
            self.instance = value["instance"].as_str().map(str::to_owned);
        }
    }
}

fn destinations_match(windows: &[SavedWindow], monitors: &[Value], live: &[Value]) -> Result<bool> {
    let outputs = monitors
        .iter()
        .filter(|m| monitor_on(m))
        .map(|m| {
            Ok((
                m["id"].as_i64().ok_or(CaptureError::Invalid)?,
                m["name"].as_str().ok_or(CaptureError::Invalid)?,
            ))
        })
        .collect::<Result<HashMap<_, _>>>()?;
    let mut destinations = HashMap::new();
    for w in live {
        let label = w["workspace"]["address"]
            .as_str()
            .ok_or(CaptureError::Invalid)?;
        let output = w["monitor"]
            .as_i64()
            .and_then(|id| outputs.get(&id).copied());
        *destinations
            .entry((app_class(w), label, output))
            .or_insert(0usize) += 1;
    }
    Ok(windows.iter().all(|w| {
        take_destination(
            &mut destinations,
            (w.app.clone(), w.label(), Some(w.monitor.as_str())),
        )
    }))
}

fn take_destination<K: Eq + std::hash::Hash>(destinations: &mut HashMap<K, usize>, key: K) -> bool {
    if let Some(count) = destinations.get_mut(&key).filter(|count| **count > 0) {
        *count -= 1;
        true
    } else {
        false
    }
}

async fn restore_windows(
    mut windows: Vec<SavedWindow>,
    saved_monitors: &[SavedMonitor],
    runtime: &Path,
    report: &mut Report,
    activity: &mut Activity,
) -> Result<bool> {
    let mut events = Events::connect(runtime).await?;
    let grace = Instant::now() + Duration::from_millis(1250);
    while Instant::now() < grace && events.wait(grace, true).await? {}
    let deadline = Instant::now() + Duration::from_secs(18);
    let monitors = query("monitors").await?;
    remap_monitors(
        &mut windows,
        saved_monitors,
        monitors.as_array().ok_or(CaptureError::Invalid)?,
    )?;
    let mut group_order = Vec::new();
    let mut slots_by_app = HashMap::<&str, Vec<usize>>::new();
    for (i, window) in windows.iter().enumerate() {
        let slots = slots_by_app.entry(window.app.as_str()).or_default();
        if slots.is_empty() {
            group_order.push(window.app.as_str());
        }
        slots.push(i);
    }
    let mut launched = Vec::new();
    let mut requests = Vec::new();
    let mut requested = false;
    let installed = launch::desktop_apps(&group_order.iter().copied().collect());
    let initial = clients().await?;

    for name in group_order {
        let Some(app) = installed.get(name) else {
            continue;
        };
        let slots = &slots_by_app[name];
        let saved = slots.iter().map(|&i| &windows[i]).collect::<Vec<_>>();
        let mut occupied = initial
            .iter()
            .filter(|w| app_class(w) == name)
            .map(|w| identity(w).map(owned_identity))
            .collect::<Result<HashSet<_>>>()?;
        let unique_titles = saved
            .iter()
            .map(|w| w.title_hash)
            .collect::<HashSet<_>>()
            .len();
        let mut fresh =
            occupied.is_empty() && (saved.iter().all(|w| w.screen.is_some()) || unique_titles == 1);
        while occupied.len() < saved.len() && Instant::now() < deadline && enabled() {
            let Some(automatic) = launch::autostart().await? else {
                let limit = grace + Duration::from_secs(8);
                if Instant::now() >= limit {
                    report.record(if requested {
                        "autostart-interrupted"
                    } else {
                        "autostart-timeout"
                    })?;
                    return Ok(false);
                }
                events
                    .wait(
                        limit.min(Instant::now() + Duration::from_millis(250)),
                        false,
                    )
                    .await?;
                continue;
            };
            let monitors = query("monitors").await?;
            let outputs = monitors
                .as_array()
                .ok_or(CaptureError::Invalid)?
                .iter()
                .filter(|m| monitor_on(m))
                .filter_map(|m| m["name"].as_str())
                .collect::<HashSet<_>>();
            if saved.iter().any(|w| !outputs.contains(w.monitor.as_str())) {
                break;
            }
            let live = clients().await?;
            let current = live
                .iter()
                .filter(|w| app_class(w) == name)
                .map(|w| identity(w).map(owned_identity))
                .collect::<Result<HashSet<_>>>()?;
            if current.len() >= saved.len() || !occupied.is_subset(&current) {
                break;
            }
            let classes = live
                .iter()
                .map(|w| {
                    (
                        caseless::default_case_fold_str(
                            w["initialClass"].as_str().unwrap_or_default(),
                        ),
                        caseless::default_case_fold_str(w["class"].as_str().unwrap_or_default()),
                    )
                })
                .collect::<Vec<_>>();
            if classes
                .iter()
                .any(|(a, b)| a != b && (a == name || b == name))
            {
                break;
            }
            let found = matches(&saved, &live);
            if found.len() == saved.len() {
                break;
            }
            fresh &= current == occupied;
            let same = saved.iter().all(|w| *w == saved[0]);
            let slot = (fresh || same).then(|| slots[current.len()]);
            let cwd = slot.map_or("", |i| windows[i].cwd.as_str());
            let existing = classes.into_iter().flat_map(|(a, b)| [a, b]).collect();
            let Some(argv) = launch::launch_plan(name, app, cwd, &automatic, &existing) else {
                break;
            };
            if Instant::now() >= deadline || !enabled() {
                break;
            }
            if events.wait(Instant::now(), false).await? {
                continue;
            }
            requested = true;
            if !launch::is_terminal(name) {
                if saved.len() <= 16 && unique_titles == saved.len() {
                    requests.push(Request {
                        unit: launch::start_service(&argv).await?,
                        name: name.to_owned(),
                        slots: slots.iter().copied().map(Some).collect(),
                        before: live,
                    });
                } else {
                    command(&argv.iter().map(String::as_str).collect::<Vec<_>>()).await?;
                }
                break;
            }
            let request = Request {
                unit: launch::start_service(&argv).await?,
                name: name.to_owned(),
                slots: vec![slot],
                before: live,
            };
            let mut owned = launch::service_windows(
                vec![request],
                &windows,
                &mut events,
                deadline.min(Instant::now() + Duration::from_secs(4)),
            )
            .await?;
            let Some(owned) = owned.pop() else { break };
            occupied = current;
            occupied.insert(owned_identity(identity(&owned.client)?));
            if let Some(slot) = slot
                && Instant::now() < deadline
                && enabled()
            {
                layout::placement(&windows[slot], &owned).await?;
            }
            launched.push(owned);
        }
    }
    for owned in launch::service_windows(
        requests,
        &windows,
        &mut events,
        deadline.min(Instant::now() + Duration::from_secs(10)),
    )
    .await?
    {
        if let Some(slot) = owned.slot
            && Instant::now() < deadline
            && enabled()
        {
            layout::placement(&windows[slot], &owned).await?;
        }
        launched.push(owned);
    }
    if activity.instance.is_none() {
        activity
            .send(
                "start",
                json!({"title":"Restoring windows", "kind":"task", "source":"Rice", "ttlMs":90000}),
            )
            .await;
    }
    activity
        .send(
            "update",
            json!({"revision":1,"subtitle":"Checking layout","progress":0.8}),
        )
        .await;
    layout::restore_layouts(
        &windows,
        &launched,
        &mut events,
        deadline,
        report,
        initial.is_empty() && launched.len() == windows.len(),
    )
    .await?;
    let live = clients().await?;
    if matches(&windows.iter().collect::<Vec<_>>(), &live).len() < windows.len() {
        report.record("partial")?;
        return Ok(false);
    }
    let monitors = query("monitors").await?;
    let monitors = monitors.as_array().ok_or(CaptureError::Invalid)?;
    for owned in &launched {
        let Some(slot) = owned.slot else { continue };
        let expected = identity(&owned.client)?;
        if !live.iter().any(|w| {
            identity(w).is_ok_and(|id| id == expected)
                && w["workspace"]["address"] == windows[slot].label()
                && monitors.iter().any(|m| {
                    monitor_on(m) && m["id"] == w["monitor"] && m["name"] == windows[slot].monitor
                })
        }) {
            report.record("wrong-destination")?;
            return Ok(false);
        }
    }
    if !destinations_match(&windows, monitors, &live)? {
        report.record("wrong-destination")?;
        return Ok(false);
    }
    Ok(true)
}

fn owned_identity((stable, address, pid): (&str, &str, i64)) -> (String, String, i64) {
    (stable.to_owned(), address.to_owned(), pid)
}

async fn restore_snapshot(state: &Path, runtime: &Path, signature: &str) -> Result<()> {
    let marker = runtime.join("rice-session-restore.lock");
    let guard = runtime.join("rice-session.incomplete");
    if marker.exists() && readiness_deadline(&guard)? <= monotonic() {
        return Ok(());
    }
    let _lock = snapshot_lock(state, false)?;
    let skip = state.join("skip-once");
    if skip.exists() {
        if read_text(&skip, 180)? != signature {
            let _ = File::from(open(
                &marker,
                OFlags::WRONLY
                    | OFlags::CREATE
                    | OFlags::CLOEXEC
                    | OFlags::NOFOLLOW
                    | OFlags::NONBLOCK,
                Mode::RUSR | Mode::WUSR,
            )?);
            remove_optional(&skip)?;
        }
        return Ok(());
    }
    let (monitors, windows) = load_snapshot(state, signature);
    if windows.is_empty() {
        return Ok(());
    }
    let resuming = readiness_deadline(&guard)? > monotonic();
    let mode = if resuming {
        OFlags::APPEND
    } else {
        OFlags::EXCL
    };
    let file = match open(
        &marker,
        mode | OFlags::WRONLY
            | OFlags::CREATE
            | OFlags::CLOEXEC
            | OFlags::NOFOLLOW
            | OFlags::NONBLOCK,
        Mode::RUSR | Mode::WUSR,
    ) {
        Ok(fd) => File::from(fd),
        Err(rustix::io::Errno::EXIST) => return Ok(()),
        Err(error) => return Err(error.into()),
    };
    if !file.metadata()?.is_file() {
        return Err(CaptureError::Invalid);
    }
    atomic_write(&guard, "")?;
    let mut report = Report {
        file,
        partial: false,
        retry: false,
    };
    report.record("started")?;
    let mut activity = Activity::default();
    activity
        .send(
            "start",
            json!({"title":"Restoring windows","kind":"task","source":"Rice",
        "subtitle":format!("{} saved",windows.len()),"ttlMs":100000}),
        )
        .await;
    let result = async {
        if restore_windows(windows, &monitors, runtime, &mut report, &mut activity).await? {
            remove_optional(&guard)
        } else if report.retry && !resuming {
            atomic_write(&guard, &format!("readiness {}", monotonic() + 45))
        } else {
            atomic_write(&guard, "pending")
        }
    }
    .await;
    if result.is_err() {
        report.record("aborted")?;
    }
    let failed = report.partial || guard.exists();
    activity
        .send(
            "end",
            json!({"revision":2,"status":if failed {"failed"} else {"completed"},
        "subtitle":if failed {"Some windows skipped"} else {"Login finished"}}),
        )
        .await;
    result
}

async fn checkpoint_snapshot(
    state: &Path,
    runtime: &Path,
    signature: &str,
    action: &str,
) -> Result<()> {
    let prepared = runtime.join("rice-session.prepared");
    let guard = runtime.join("rice-session.incomplete");
    let skip = state.join("skip-once");
    let automatic = matches!(action, "--capture" | "--checkpoint");
    let raw = (action == "--capture")
        .then(|| decode(read_bounded(io::stdin().lock(), LIMIT)?))
        .transpose()?;
    if action == "--checkpoint" && readiness_deadline(&guard)? > monotonic() && !prepared.exists() {
        return restore_snapshot(state, runtime, signature).await;
    }

    let _lock = snapshot_lock(state, true)?;
    if action == "--cancel" {
        if prepared.exists() {
            remove_optional(&skip)?;
            fs::remove_file(&prepared)?;
        }
        return Ok(());
    }
    let pending = automatic && guard.exists();
    if automatic && prepared.exists() {
        if action == "--capture" || preparation_active(&prepared)? {
            return Ok(());
        }
        fs::remove_file(&prepared)?;
        remove_optional(&skip)?;
    }
    if pending {
        if action != "--checkpoint" {
            return Ok(());
        }
        if readiness_deadline(&guard)? != 0 {
            atomic_write(&guard, "pending")?;
        }
        if read_text(&guard, 64)? != "pending" {
            return Ok(());
        }
    }
    let mut skip_next = action == "--skip";
    if !skip_next {
        let raw = match raw {
            Some(raw) => raw,
            None => {
                output(
                    &[
                        "hyprctl",
                        "repl",
                        "return require(\"config.rice-session-restore\").dump()",
                    ],
                    None,
                    LIMIT,
                    Duration::from_secs(2),
                )
                .await?
            }
        };
        let raw = captured(&raw, signature)?;
        if pending {
            let (_, monitors, windows) = saved_snapshot(&raw)?;
            let (saved_monitors, mut saved) = load_snapshot(state, signature);
            if saved.is_empty() || windows.is_empty() {
                return Ok(());
            }
            let displays = monitors
                .iter()
                .map(|m| {
                    json!({
                        "name":m.name,"disabled":false,"mirrorOf":"none","focused":m.focused,
                        "fingerprint":m.screen.map(|s|s.2)
                    })
                })
                .collect::<Vec<_>>();
            remap_monitors(&mut saved, &saved_monitors, &displays)?;
            let mut destinations = HashMap::new();
            for w in &windows {
                *destinations
                    .entry((&w.app, &w.workspace, &w.monitor))
                    .or_insert(0usize) += 1;
            }
            if !saved
                .iter()
                .all(|w| take_destination(&mut destinations, (&w.app, &w.workspace, &w.monitor)))
            {
                return Ok(());
            }
        }
        if !save_capture(state, &guard, &raw)? {
            if automatic {
                return Ok(());
            }
            skip_next = true;
        }
    }
    if !automatic {
        let owner = rustix::process::getppid()
            .ok_or(CaptureError::Environment)?
            .as_raw_pid();
        atomic_write(&prepared, &format!("{owner} {}", process_start(owner)?))?;
        let result = if skip_next {
            atomic_write(&skip, signature)
        } else {
            remove_optional(&skip)
        };
        if result.is_err() {
            remove_optional(&prepared)?;
        }
        result?;
    }
    Ok(())
}

pub(crate) async fn run(action: &str) -> ExitCode {
    if !matches!(
        action,
        "" | "--capture" | "--checkpoint" | "--prepare" | "--skip" | "--cancel"
    ) {
        return ExitCode::from(2);
    }
    let Ok(signature) = env::var("HYPRLAND_INSTANCE_SIGNATURE") else {
        return ExitCode::FAILURE;
    };
    if !valid_signature(&signature) {
        return ExitCode::FAILURE;
    }
    if action != "--cancel" && !enabled() {
        return if matches!(action, "--prepare" | "--skip") {
            ExitCode::FAILURE
        } else {
            ExitCode::SUCCESS
        };
    }
    let result = async {
        let (runtime, state) = directories(&signature)?;
        if action.is_empty() {
            if launch::executable_path("uwsm").is_some() {
                restore_snapshot(&state, &runtime, &signature).await?;
            }
            Ok(())
        } else {
            checkpoint_snapshot(&state, &runtime, &signature, action).await
        }
    }
    .await;
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Rice session skipped ({})", error.name());
            ExitCode::FAILURE
        }
    }
}
