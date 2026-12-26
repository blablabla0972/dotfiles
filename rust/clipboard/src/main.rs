use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    env,
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::{
            ffi::OsStrExt,
            fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
            net::{UnixListener, UnixStream},
        },
    },
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::atomic::{AtomicI32, Ordering},
    time::Duration,
};
const MAX_BYTES: usize = 5_000_000;
const FAIL: &str = "Không thể thực hiện thao tác clipboard.";
static WAKE: AtomicI32 = AtomicI32::new(-1);
static SIGNAL: AtomicI32 = AtomicI32::new(0);
const ACTIONS: [&str; 12] = [
    "list",
    "preview",
    "thumbnail",
    "copy",
    "paste",
    "delete",
    "wipe",
    "capture-status",
    "capture-pause",
    "capture-resume",
    "capture-store",
    "capture-watch",
];

extern "C" fn stop(sig: i32) {
    SIGNAL.store(sig, Ordering::Relaxed);
    let fd = WAKE.load(Ordering::Relaxed);
    if fd >= 0 {
        let one = 1u64;
        // SAFETY: write is async-signal-safe and the eventfd remains open until cleanup.
        unsafe { libc::write(fd, (&one as *const u64).cast(), 8) };
    }
}

fn install_signals() -> io::Result<()> {
    // SAFETY: eventfd returns an owned descriptor used only by the signal handler and poll.
    let fd = unsafe { libc::eventfd(0, libc::EFD_CLOEXEC | libc::EFD_NONBLOCK) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    WAKE.store(fd, Ordering::Relaxed);
    // SAFETY: stop has the POSIX signal-handler ABI and remains valid until process exit.
    unsafe {
        libc::signal(libc::SIGTERM, stop as *const () as usize);
        libc::signal(libc::SIGINT, stop as *const () as usize);
    }
    Ok(())
}

fn lock(state: &Path) -> io::Result<File> {
    let f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(state.join("capture.lock"))?;
    f.lock()?;
    Ok(f)
}

pub fn wayland_socket(runtime: &[u8], display: Option<&[u8]>) -> Vec<u8> {
    let name = display.unwrap_or(b"wayland-0");
    if name.starts_with(b"/") || runtime.is_empty() {
        return name.to_vec();
    }
    let mut path = runtime.to_vec();
    if !path.ends_with(b"/") {
        path.push(b'/')
    }
    path.extend_from_slice(name);
    path
}

fn legacy(runtime: &Path) -> io::Result<bool> {
    let socket = wayland_socket(
        runtime.as_os_str().as_bytes(),
        env::var_os("WAYLAND_DISPLAY")
            .as_deref()
            .map(OsStrExt::as_bytes),
    );
    // SAFETY: getuid has no pointer arguments and cannot violate memory safety.
    let uid = unsafe { libc::getuid() };
    for proc in fs::read_dir("/proc")? {
        let proc = proc?;
        if !proc.file_name().as_bytes().iter().all(u8::is_ascii_digit)
            || proc.metadata().map_or(true, |m| m.uid() != uid)
        {
            continue;
        }
        let Ok(cmd) = fs::read(proc.path().join("cmdline")) else {
            continue;
        };
        let mut fields = cmd.split(|c| *c == 0);
        if fields.next().and_then(|s| s.rsplit(|c| *c == b'/').next())
            != Some(b"wl-paste".as_slice())
            || fields.ne([b"--watch".as_slice(), b"cliphist", b"store", b""])
        {
            continue;
        }
        let Ok(vars) = fs::read(proc.path().join("environ")) else {
            continue;
        };
        let var = |key: &[u8]| vars.split(|c| *c == 0).find_map(|s| s.strip_prefix(key));
        if wayland_socket(
            var(b"XDG_RUNTIME_DIR=").unwrap_or_default(),
            var(b"WAYLAND_DISPLAY="),
        ) == socket
        {
            return Ok(true);
        }
    }
    Ok(false)
}

// The resume handshake consists of two separate packets, even when both are ready.
fn packet(path: &Path, server: bool) -> io::Result<OwnedFd> {
    let bytes = path.as_os_str().as_bytes();
    // SAFETY: sockaddr_un permits zero initialization and the checked path leaves a NUL.
    let mut address: libc::sockaddr_un = unsafe { std::mem::zeroed() };
    if bytes.len() >= address.sun_path.len() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    address.sun_family = libc::AF_UNIX as _;
    for (slot, byte) in address.sun_path.iter_mut().zip(bytes) {
        *slot = *byte as _;
    }
    // SAFETY: socket creates a new descriptor without dereferencing pointers.
    let fd = unsafe { libc::socket(libc::AF_UNIX, libc::SOCK_SEQPACKET | libc::SOCK_CLOEXEC, 0) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: fresh fd belongs to us, address outlives the following syscalls.
    let fd = unsafe { OwnedFd::from_raw_fd(fd) };
    let addr = (&address as *const libc::sockaddr_un).cast();
    let size = std::mem::size_of_val(&address) as _;
    let rc = if server {
        // SAFETY: fd and addr refer to live owned storage for the duration of bind.
        unsafe { libc::bind(fd.as_raw_fd(), addr, size) }
    } else {
        let timeout = libc::timeval {
            tv_sec: 5,
            tv_usec: 0,
        };
        // SAFETY: the timeout pointer and descriptor remain valid for this call.
        if unsafe {
            libc::setsockopt(
                fd.as_raw_fd(),
                libc::SOL_SOCKET,
                libc::SO_SNDTIMEO,
                (&timeout as *const libc::timeval).cast(),
                std::mem::size_of_val(&timeout) as _,
            )
        } < 0
        {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: fd and addr refer to live owned storage for the duration of connect.
        unsafe { libc::connect(fd.as_raw_fd(), addr, size) }
    };
    // SAFETY: fd is the live socket just created above.
    if rc < 0 || (server && unsafe { libc::listen(fd.as_raw_fd(), 4) } < 0) {
        return Err(io::Error::last_os_error());
    }
    Ok(fd)
}

struct Subscription {
    owner: UnixStream,
    child: Child,
}
impl Drop for Subscription {
    fn drop(&mut self) {
        let _ = self.owner.shutdown(std::net::Shutdown::Both);
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
fn subscribe() -> io::Result<Subscription> {
    let (mut owner, callback) = UnixStream::pair()?;
    owner.write_all(b"0")?;
    owner.set_read_timeout(Some(Duration::from_secs(4)))?;
    let child = Command::new("setpriv")
        .args([
            "--pdeathsig",
            "TERM",
            "wl-paste",
            "--watch",
            "timeout",
            "--signal=KILL",
            "12s",
        ])
        .arg(env::current_exe()?)
        .args(["capture-store", "watch"])
        .stdout(OwnedFd::from(callback))
        .spawn()?;
    let mut sub = Subscription { owner, child };
    let mut ack = [0; 1];
    sub.owner.read_exact(&mut ack)?;
    if ack[0] != b'1' {
        return Err(io::Error::other("clipboard watcher unavailable"));
    }
    Ok(sub)
}
fn unlink(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        other => other,
    }
}

fn watch(state: &Path, addr: &Path) -> io::Result<Value> {
    unlink(addr)?;
    let server = UnixListener::from(packet(addr, true)?);
    let paused = state.join("paused");
    let serve = || -> io::Result<Value> {
        let mut sub = if paused.exists() {
            None
        } else {
            Some(subscribe()?)
        };
        loop {
            let input = |fd| libc::pollfd {
                fd,
                events: libc::POLLIN,
                revents: 0,
            };
            let mut fds = [
                input(server.as_raw_fd()),
                input(sub.as_ref().map_or(-1, |s| s.owner.as_raw_fd())),
                input(WAKE.load(Ordering::Relaxed)),
            ];
            // SAFETY: all descriptors remain owned for the duration of this poll.
            if unsafe { libc::poll(fds.as_mut_ptr(), 3, -1) } < 0 {
                return Err(io::Error::last_os_error());
            }
            if SIGNAL.load(Ordering::Relaxed) != 0 {
                return Err(io::ErrorKind::Interrupted.into());
            }
            if fds[1].revents != 0 {
                return Err(io::Error::other("clipboard watcher stopped"));
            }
            let (mut conn, _) = server.accept()?;
            conn.set_read_timeout(Some(Duration::from_secs(1)))?;
            conn.set_write_timeout(Some(Duration::from_secs(1)))?;
            let mut buf = [0u8; 32];
            let Ok(n) = conn.read(&mut buf) else { continue };
            match &buf[..n] {
                b"capture-pause" if sub.is_some() => {
                    let _guard = lock(state)?;
                    OpenOptions::new()
                        .create(true)
                        .append(true)
                        .mode(0o600)
                        .open(&paused)?;
                    sub = None;
                }
                b"capture-resume" if sub.is_none() => {
                    let Ok(channel) = subscribe() else { continue };
                    let Ok(_guard) = lock(state) else { continue };
                    if conn.write_all(b"ready").is_err() || unlink(&paused).is_err() {
                        continue;
                    }
                    sub = Some(channel);
                }
                _ => (),
            }
            let _ = conn.write_all(if sub.is_some() { b"active" } else { b"paused" });
        }
    };
    let result = serve();
    unlink(addr)?;
    result
}

fn should_store() -> io::Result<bool> {
    let mut byte = 0u8;
    // SAFETY: callback stdout is a socket inherited from wl-paste. Only read one byte.
    let n = unsafe { libc::recv(1, (&mut byte as *mut u8).cast(), 1, libc::MSG_DONTWAIT) };
    if n < 0 {
        let err = io::Error::last_os_error();
        return if err.kind() == io::ErrorKind::WouldBlock {
            Ok(true)
        } else {
            Err(err)
        };
    }
    if n == 1 && byte == b'0' {
        io::stdout().lock().write_all(b"1")?;
        io::stdout().flush()?;
    }
    Ok(false)
}

fn query(action: &str, addr: &Path) -> io::Result<Value> {
    let mut c = UnixStream::from(packet(addr, false)?);
    c.set_read_timeout(Some(Duration::from_secs(5)))?;
    c.write_all(action.as_bytes())?;
    let mut buf = [0; 32];
    let mut n = c.read(&mut buf)?;
    if action == "capture-resume" && &buf[..n] == b"ready" {
        n = c.read(&mut buf)?
    }
    Ok(json!({"capture":match &buf[..n]{b"active"=>"active",b"paused"=>"paused",_=>"unavailable"}}))
}

fn capture(action: &str, source: &str) -> io::Result<Value> {
    let state = env::var_os("XDG_STATE_HOME")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".local/state"))
        .join("rice-clipboard");
    let runtime = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap_or_default());
    if !state.is_absolute() || !runtime.is_absolute() {
        return invalid("Đường dẫn trạng thái clipboard không hợp lệ.");
    }
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&state)?;
    let addr = runtime.join("rice-clipboard.sock");
    if action == "capture-watch" {
        let slot = OpenOptions::new()
            .create(true)
            .append(true)
            .open(runtime.join("rice-clipboard-watcher.lock"))?;
        {
            let _guard = lock(&state)?;
            match slot.try_lock() {
                Err(fs::TryLockError::WouldBlock) => return Ok(json!({"ok":true})),
                Err(fs::TryLockError::Error(e)) => return Err(e),
                Ok(()) => (),
            }
            if legacy(&runtime)? {
                return Ok(json!({"ok":true}));
            }
        }
        return watch(&state, &addr);
    }
    if action == "capture-store" {
        let _guard = lock(&state)?;
        let callback = source == "watch";
        if (callback && !should_store()?)
            || state.join("paused").exists()
            || env::var_os("CLIPBOARD_STATE").is_some_and(|v| v != "data")
        {
            return Ok(json!({"ok":true}));
        }
        let mut data = vec![];
        io::stdin()
            .lock()
            .take(MAX_BYTES as u64 + 1)
            .read_to_end(&mut data)?;
        if (!callback || should_store()?) && data.len() <= MAX_BYTES {
            checked(
                Command::new("cliphist").args(["-max-items", "750", "store"]),
                Some(&data),
                10000,
            )?;
        }
        return Ok(json!({"ok":true}));
    }
    if !legacy(&runtime)? {
        match query(action, &addr) {
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::NotFound
                        | io::ErrorKind::ConnectionRefused
                        | io::ErrorKind::ConnectionAborted
                        | io::ErrorKind::ConnectionReset
                        | io::ErrorKind::TimedOut
                        | io::ErrorKind::WouldBlock
                        | io::ErrorKind::BrokenPipe
                ) => {}
            res => return res,
        }
    }
    Ok(json!({"capture":"unavailable"}))
}

fn invalid(text: &'static str) -> io::Result<Value> {
    Err(io::Error::new(io::ErrorKind::InvalidData, text))
}
fn checked(c: &mut Command, input: Option<&[u8]>, ms: u64) -> io::Result<Vec<u8>> {
    let out = rice_io::run(c, input, ms)?;
    if !out.status.success() {
        return Err(io::Error::other(FAIL));
    }
    Ok(out.stdout)
}
fn history(action: &str, entry: &str) -> io::Result<Vec<u8>> {
    let input = (!entry.is_empty()).then(|| format!("{entry}\t\n").into_bytes());
    let out = rice_io::run(
        Command::new("cliphist")
            .arg(action)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped()),
        input.as_deref(),
        10000,
    )?;
    if action == "list" && out.stderr.trim_ascii() == b"opening db: please store something first" {
        return Ok(vec![]);
    }
    if !out.status.success() {
        return Err(io::Error::other(FAIL));
    }
    Ok(out.stdout)
}
fn paste(argument: &str) -> io::Result<Value> {
    let (address, expected) = argument.split_once('|').unwrap_or((argument, ""));
    let raw = expected
        .strip_prefix("raw:")
        .filter(|text| !text.is_empty());
    if raw.is_none() && !valid_id(expected) {
        return invalid("Nội dung clipboard không xác định.");
    }
    if !address
        .strip_prefix("0x")
        .is_some_and(|s| !s.is_empty() && s.bytes().all(|c| c.is_ascii_hexdigit()))
    {
        return invalid("Không tìm thấy cửa sổ để dán. Nội dung đã được sao chép.");
    }
    let data = checked(
        Command::new("hyprctl")
            .args(["activewindow", "-j"])
            .stdout(Stdio::piped()),
        None,
        2000,
    )?;
    let active: Value = serde_json::from_slice(&data).map_err(|_| io::Error::other(FAIL))?;
    if active["address"] != address {
        return invalid("Cửa sổ đích đã mất focus. Nội dung đã được sao chép.");
    }
    let wanted = if let Some(raw) = raw {
        raw.as_bytes().to_vec()
    } else {
        history("decode", expected)?
    };
    let current = checked(
        Command::new("wl-paste")
            .arg("--no-newline")
            .stdout(Stdio::piped()),
        None,
        2000,
    )?;
    if current != wanted {
        return invalid("Nội dung clipboard đã thay đổi.");
    }
    let name = active["initialClass"]
        .as_str()
        .ok_or_else(|| io::Error::other(FAIL))?;
    let terminal = matches!(
        name.to_ascii_lowercase().as_str(),
        "kitty" | "alacritty" | "foot" | "ghostty" | "org.wezfurlong.wezterm"
    );
    let mut cmd = Command::new("wtype");
    cmd.args(["-M", "ctrl"]);
    if terminal {
        cmd.args(["-M", "shift"]);
    }
    cmd.args(["-k", "v"]);
    if terminal {
        cmd.args(["-m", "shift"]);
    }
    checked(cmd.args(["-m", "ctrl"]), None, 2000)?;
    Ok(json!({"ok":true}))
}
fn perform(action: &str, entry: &str) -> io::Result<Value> {
    if action.starts_with("capture-") {
        return capture(action, entry);
    }
    if action == "paste" {
        return paste(entry);
    }
    if action == "list" {
        let data = history("list", "")?;
        let text = String::from_utf8_lossy(&data);
        let rows: Vec<_> = text
            .split([
                '\n', '\r', '\u{b}', '\u{c}', '\u{1c}', '\u{1d}', '\u{1e}', '\u{85}', '\u{2028}',
                '\u{2029}',
            ])
            .filter_map(|row| {
                let (id, text) = row.split_once('\t')?;
                valid_id(id).then(|| json!({"id":id,"preview":text}))
            })
            .collect();
        return Ok(json!({"entries":rows}));
    }
    if action != "wipe" && !valid_id(entry) {
        return invalid("ID clipboard không hợp lệ.");
    }
    if matches!(action, "delete" | "wipe") {
        history(action, if action == "wipe" { "" } else { entry })?;
        return Ok(json!({"ok":true}));
    }
    let data = history("decode", entry)?;
    let mime = checked(
        Command::new("file")
            .args(["--mime-type", "--brief", "-"])
            .stdout(Stdio::piped())
            .stderr(Stdio::null()),
        Some(&data),
        10000,
    )?;
    let mime = std::str::from_utf8(&mime).map_err(io::Error::other)?.trim();
    if action == "thumbnail" {
        let fmt = mime.strip_prefix("image/").unwrap_or(mime);
        if !matches!(fmt, "png" | "jpeg" | "webp" | "gif" | "bmp" | "tiff") {
            return Ok(json!({}));
        }
        let png = checked(
            Command::new("magick")
                .args([
                    "-limit",
                    "thread",
                    "1",
                    "-limit",
                    "memory",
                    "64MiB",
                    "-limit",
                    "map",
                    "64MiB",
                    "-limit",
                    "disk",
                    "0",
                    &format!("{fmt}:-[0]"),
                    "-auto-orient",
                    "-thumbnail",
                    "256x256",
                    "-strip",
                    "png:-",
                ])
                .stdout(Stdio::piped())
                .stderr(Stdio::null()),
            Some(&data),
            3000,
        )?;
        return Ok(json!({"source":format!("data:image/png;base64,{}",STANDARD.encode(png))}));
    }
    if action == "copy" {
        let ty = if mime.starts_with("text/") || mime == "application/json" {
            "text/plain;charset=utf-8"
        } else {
            mime
        };
        checked(
            Command::new("wl-copy")
                .args(["--type", ty])
                .stdout(Stdio::null())
                .stderr(Stdio::null()),
            Some(&data),
            10000,
        )?;
        return Ok(json!({"ok":true}));
    }
    if mime.starts_with("image/") {
        return Ok(
            json!({"id":entry,"mime":mime,"kind":"image","source":format!("data:{mime};base64,{}",STANDARD.encode(data))}),
        );
    }
    if let Ok(text) = std::str::from_utf8(&data)
        && !text.contains('\0')
    {
        let end = text
            .char_indices()
            .nth(20000)
            .map_or(text.len(), |(i, _)| i);
        return Ok(
            json!({"id":entry,"mime":mime,"kind":"text","text":&text[..end],"truncated":text.len()>end}),
        );
    }
    Ok(
        json!({"id":entry,"mime":mime,"kind":"binary","text":format!("{} byte · {mime}",data.len())}),
    )
}
fn valid_id(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|x| x.is_ascii_digit())
}

fn repr(s: &str) -> String {
    let q = if s.contains('\'') && !s.contains('"') {
        '"'
    } else {
        '\''
    };
    let mut text = q.to_string();
    for c in s.chars() {
        match c {
            '\n' => text.push_str("\\n"),
            '\t' => text.push_str("\\t"),
            '\r' => text.push_str("\\r"),
            c if c == q || c == '\\' => {
                text.push('\\');
                text.push(c)
            }
            c if c.is_control() => text.push_str(&format!("\\x{:02x}", c as u32)),
            _ => text.push(c),
        }
    }
    text.push(q);
    text
}

fn main() {
    if let Err(error) = install_signals() {
        eprintln!("clipboard: signal setup failed: {error}");
        std::process::exit(1);
    }
    let actions = format!("{{{}}}", ACTIONS.join(","));
    let usage = format!(
        "usage: clipboard.py [-h]\n                    {actions}\n                    [entry]"
    );
    let fail = |reason: String| -> ! {
        eprintln!("{usage}\nclipboard.py: error: {reason}");
        std::process::exit(2)
    };
    let mut args = vec![];
    let mut extra = vec![];
    let mut options = true;
    let argv = env::args().skip(1).collect::<Vec<_>>();
    for a in &argv {
        if options && a == "--" {
            options = false;
            continue;
        }
        if options && (a == "-h" || (a.len() > 2 && "--help".starts_with(a))) {
            println!(
                "{usage}\n\npositional arguments:\n  {actions}\n  entry\n\noptions:\n  -h, --help            show this help message and exit"
            );
            return;
        }
        if args.len() >= 2
            || (options && a.starts_with('-') && a != "-" && a.parse::<f64>().is_err())
        {
            extra.push(a.as_str())
        } else {
            args.push(a.as_str())
        }
    }
    let Some(&action) = args.first() else {
        fail("the following arguments are required: action".into())
    };
    if !ACTIONS.contains(&action) {
        fail(format!(
            "argument action: invalid choice: {} (choose from '{}')",
            repr(action),
            ACTIONS.join("', '")
        ))
    }
    if !extra.is_empty() {
        fail(format!("unrecognized arguments: {}", extra.join(" ")))
    }
    let result = perform(action, args.get(1).copied().unwrap_or(""));
    let first = argv.first().map(String::as_str);
    let failed = result.is_err();
    match result {
        Ok(v) => {
            if !matches!(first, Some("capture-store" | "capture-watch")) {
                println!("{}", rice_io::encode(&v, false, false))
            }
        }
        Err(e) => {
            if first != Some("capture-store") {
                let msg = if e.kind() == io::ErrorKind::InvalidData {
                    e.to_string()
                } else {
                    FAIL.into()
                };
                println!("{}", rice_io::encode(&json!({"error":msg}), false, false));
            }
        }
    }
    match SIGNAL.load(Ordering::Relaxed) {
        libc::SIGINT => {
            // SAFETY: restore default delivery after watcher cleanup, then preserve SIGINT status.
            unsafe {
                libc::signal(libc::SIGINT, libc::SIG_DFL);
                libc::raise(libc::SIGINT);
            }
        }
        libc::SIGTERM => std::process::exit(143),
        _ if failed => std::process::exit(1),
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn addresses_and_ids() {
        assert!(!valid_id("") && !valid_id("١") && valid_id("001"));
        assert_eq!(
            wayland_socket(b"/run/", Some(b"wayland-2")),
            b"/run/wayland-2"
        );
        assert_eq!(
            wayland_socket(b"/run", Some(b"/tmp/wayland")),
            b"/tmp/wayland"
        );
    }
}
