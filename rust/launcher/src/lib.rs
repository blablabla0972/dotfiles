use gio::{glib, prelude::*};
use regex::Regex;
use serde_json::{Value, json};
use std::{
    env,
    fs::{self, File, Metadata, OpenOptions},
    io::{self, Read, Seek},
    os::unix::{
        fs::{MetadataExt, OpenOptionsExt},
        process::CommandExt,
    },
    path::{Component, Path, PathBuf},
    process::{Command, Stdio},
    sync::LazyLock,
};

mod preview;
mod search;
mod text;
mod worker;
use text::norm;
pub use worker::run;
const LIMIT: usize = 16384;
static HIDDEN: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
    r"(?i)(?:^|/)\.|(?:^|[/_.\- ])(?:credentials?|secrets?|passwords?|passkeys?|tokens?|private[-_ ]?keys?|",
    r"api[-_ ]?keys?|id[-_]?(?:rsa|ed25519|ecdsa|dsa)|keyrings?)(?:$|[/_.\- ])",
    r"|\.(?:pem|p12|pfx|kdbx|key|jks|keystore|gpg|age)(?:$|/)"
)).expect("hidden paths")
});
static SECRET: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
    r"(?i)-----BEGIN [^-\n]{0,40}PRIVATE KEY-----|\b(?:gh[pousr]_\w{12,}|github_pat_\w{12,}|",
    r"AKIA[A-Z0-9]{16}|sk-[\w-]{16,}|xox[baprs]-[\w-]{10,}|eyJ[\w-]+\.eyJ[\w-]+\.[\w-]+)\b",
    r"|\b(?:password|passwd|client[_ -]?secret|api[_ -]?key|access[_ -]?token|authorization)\s*[:=]",
    r"|\bBearer\s+[\w.\-]{8,}"
)).expect("secret text")
});
static HOME: LazyLock<PathBuf> = LazyLock::new(|| {
    let dir = env::home_dir().unwrap_or_else(|| PathBuf::from("/nonexistent"));
    dir.canonicalize().unwrap_or(dir)
});
static EDITOR: LazyLock<Option<PathBuf>> =
    LazyLock::new(|| glib::find_program_in_path("gnome-text-editor"));
fn unavailable() -> Value {
    json!({"error":"Source unavailable"})
}
fn truth(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}
fn lexical(p: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for c in p.components() {
        match c {
            Component::ParentDir => {
                out.pop();
            }
            Component::CurDir => {}
            _ => out.push(c),
        }
    }
    out
}
fn expand(s: &str) -> PathBuf {
    if s == "~" {
        return HOME.clone();
    }
    if let Some(t) = s.strip_prefix("~/") {
        return HOME.join(t.trim_start_matches('/'));
    }
    PathBuf::from(s)
}
fn exclusions(r: &Value) -> Vec<PathBuf> {
    // Python iterates the first 64 characters of a string as individual paths.
    if let Some(s) = r["exclusions"].as_str()
        && s.chars().take(64).any(|c| c == '/')
    {
        return vec![PathBuf::from("/")];
    }
    let mut paths = vec![];
    for s in r["exclusions"]
        .as_array()
        .into_iter()
        .flatten()
        .take(64)
        .filter_map(Value::as_str)
    {
        if s.chars().count() >= 1024 || !(s.starts_with('/') || s.starts_with("~/")) {
            continue;
        }
        let p = lexical(&expand(s));
        if let Ok(real) = p.canonicalize()
            && real != p
        {
            paths.push(real)
        }
        paths.push(p)
    }
    paths
}
fn allowed(path: &Path, ex: &[PathBuf], strict: bool) -> Option<PathBuf> {
    if !path.is_absolute() || path.as_os_str().as_encoded_bytes().iter().any(|b| *b < 32) {
        return None;
    }
    let p = lexical(path);
    let blocked =
        |s: &Path| HIDDEN.is_match(&s.to_string_lossy()) || ex.iter().any(|x| s.starts_with(x));
    if blocked(&p) {
        return None;
    }
    let real = match p.canonicalize() {
        Ok(path) => path,
        Err(_) if !strict && !p.is_symlink() => {
            p.parent()?.canonicalize().ok()?.join(p.file_name()?)
        }
        _ => return None,
    };
    if !real.starts_with(&*HOME)
        && !real.starts_with("/mnt")
        && !real.starts_with("/media")
        && !real.starts_with(Path::new("/run/media").join(HOME.file_name()?))
    {
        return None;
    }
    if real != p && blocked(&real) {
        return None;
    }
    Some(real)
}
fn identity(m: &Metadata) -> String {
    format!("{}:{}", m.dev(), m.ino())
}
fn version(m: &Metadata) -> String {
    format!(
        "{}:{}:{}:{}",
        identity(m),
        m.len(),
        i128::from(m.mtime()) * 1_000_000_000 + i128::from(m.mtime_nsec()),
        i128::from(m.ctime()) * 1_000_000_000 + i128::from(m.ctime_nsec())
    )
}
fn target(r: &Value, ex: &[PathBuf]) -> Option<(PathBuf, Metadata)> {
    let path = Path::new(r["path"].as_str()?);
    let origin = r["originPath"].as_str().filter(|s| !s.is_empty());
    if truth(&r["originPath"]) && origin.is_none() {
        return None;
    }
    let p = allowed(origin.map_or(path, Path::new), ex, true)?;
    if origin.is_some() && p != path {
        return None;
    }
    let m = p.metadata().ok()?;
    if (!m.is_file() && !m.is_dir()) || (truth(&r["identity"]) && r["identity"] != identity(&m)) {
        return None;
    }
    Some((p, m))
}
fn text_file(path: &Path) -> bool {
    matches!(
        path.extension()
            .unwrap_or_default()
            .to_string_lossy()
            .to_ascii_lowercase()
            .as_str(),
        "txt"
            | "md"
            | "log"
            | "json"
            | "js"
            | "ts"
            | "qml"
            | "py"
            | "sh"
            | "c"
            | "h"
            | "cpp"
            | "rs"
            | "lua"
            | "toml"
            | "yaml"
            | "yml"
            | "xml"
            | "html"
            | "css"
            | "csv"
    )
}
fn editor(p: &Path, m: &Metadata) -> Option<&'static Path> {
    if m.is_file() && text_file(p) {
        EDITOR.as_deref()
    } else {
        None
    }
}
fn open_source(p: &Path, m: &Metadata) -> io::Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(p)?;
    let opened = file.metadata()?;
    if !opened.is_file() || version(&opened) != version(m) {
        return Err(io::ErrorKind::NotFound.into());
    }
    Ok(file)
}
fn safe_text(p: &Path, m: &Metadata) -> Option<Vec<u8>> {
    if !m.is_file() || !text_file(p) || m.len() > LIMIT as u64 {
        return None;
    }
    let mut bytes = vec![];
    open_source(p, m)
        .ok()?
        .take(LIMIT as u64 + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    if bytes.is_empty()
        || bytes.len() > LIMIT
        || bytes.iter().any(|b| matches!(*b,0..=8|11|12|14..=31|127))
        || SECRET.is_match(std::str::from_utf8(&bytes).ok()?)
    {
        return None;
    }
    Some(bytes)
}
fn terminal(p: &Path) -> Option<Command> {
    let name = env::var("TERMINAL").unwrap_or_default();
    let bin = glib::find_program_in_path(if name.trim().is_empty() {
        "alacritty"
    } else {
        name.trim()
    })?;
    let mut cmd = Command::new(&bin);
    match bin.file_name()?.to_str()? {
        "kitty" => cmd.arg("--directory").arg(p),
        "foot" | "alacritty" => cmd.arg("--working-directory").arg(p),
        "ghostty" => cmd.arg(format!("--working-directory={}", p.display())),
        "wezterm" => cmd.args(["start", "--cwd"]).arg(p),
        _ => return None,
    };
    Some(cmd)
}
fn uri_path(path: &Path) -> String {
    glib::uri_escape_string(path.to_string_lossy().as_ref(), Some("/"), false).to_string()
}
fn action(r: &Value, ex: &[PathBuf]) -> io::Result<Value> {
    let (p, m) = target(r, ex).ok_or(io::ErrorKind::NotFound)?;
    let op = r["fileAction"].as_str().unwrap_or_default();
    let folder = m.is_dir();
    let parent = if folder {
        None
    } else {
        p.parent().and_then(|dir| allowed(dir, ex, true))
    };
    let term = if folder {
        terminal(&p)
    } else {
        parent.as_deref().and_then(terminal)
    };
    let opener = glib::find_program_in_path("xdg-open");
    let copier = env::var_os("WAYLAND_DISPLAY")
        .filter(|s| !s.is_empty())
        .and_then(|_| glib::find_program_in_path("wl-copy"));
    let edit = editor(&p, &m);
    let ok = json!({"ok":true});
    let nope = json!({"error":"This file action is unavailable"});
    match op {
        "probe" | "open-with" => {
            let apps = if folder {
                vec![]
            } else {
                let (mime, _) = gio::content_type_guess(p.file_name().map(Path::new), None);
                gio::AppInfo::recommended_for_type(&mime)
                    .into_iter()
                    .take(16)
                    .filter(|a| a.should_show())
                    .filter_map(|a| Some((a.id()?, a)))
                    .collect()
            };
            if op == "open-with" {
                if let Some((_, app)) = apps
                    .iter()
                    .find(|(id, _)| Some(id.as_str()) == r["application"].as_str())
                    && app
                        .launch(&[gio::File::for_path(&p)], None::<&gio::AppLaunchContext>)
                        .is_ok()
                {
                    return Ok(ok);
                }
                return Ok(nope);
            }
            let mut actions = vec!["preview"];
            if folder {
                actions.push("browse")
            }
            if opener.is_some() {
                actions.push("open");
                if parent.is_some() {
                    actions.push("open-parent")
                }
            }
            if term.is_some() {
                actions.push("terminal")
            }
            if edit.is_some() {
                actions.push("edit-text")
            }
            if copier.is_some() {
                actions.extend(["copy-path", "copy-name", "copy-uri"]);
                if safe_text(&p, &m).is_some() {
                    actions.push("copy-contents")
                }
            }
            let apps=apps.into_iter().map(|(id,a)|json!({"id":id.as_str(),"name":a.display_name().chars().take(120).collect::<String>()})).collect::<Vec<_>>();
            Ok(json!({"actions":actions,"applications":apps}))
        }
        "save-link" | "add-to-tray" => {
            if op == "add-to-tray" && !r["fileVersion"].is_null() && r["fileVersion"] != version(&m)
            {
                return Err(io::ErrorKind::NotFound.into());
            }
            Ok(ok)
        }
        "find" | "browse" if op == "find" || folder => {
            let name = p.to_string_lossy();
            Ok(
                json!({"ok":true,"browse":if folder{format!("{}/",name.trim_end_matches('/'))}else{name.to_string()}}),
            )
        }
        op if op.starts_with("copy-") => {
            let Some(bin) = copier else { return Ok(nope) };
            let data = match op {
                "copy-path" => p.as_os_str().as_encoded_bytes().to_vec(),
                "copy-name" => r["originPath"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .map_or(&*p, Path::new)
                    .file_name()
                    .map_or(b"/".as_slice(), |n| n.as_encoded_bytes())
                    .to_vec(),
                "copy-uri" => format!("file://{}\r\n", uri_path(&p)).into_bytes(),
                "copy-contents" => safe_text(&p, &m).unwrap_or_default(),
                _ => vec![],
            };
            let mime = if op == "copy-uri" {
                "text/uri-list"
            } else {
                "text/plain;charset=utf-8"
            };
            if !data.is_empty()
                && rice_io::run(
                    Command::new(bin)
                        .args(["--type", mime])
                        .stdout(Stdio::null())
                        .stderr(Stdio::null()),
                    Some(&data),
                    1000,
                )?
                .status
                .success()
            {
                return Ok(json!({"ok":true,"copied":true}));
            }
            Ok(nope)
        }
        _ => {
            let cmd = match op {
                "open" => opener.map(|bin| {
                    let mut cmd = Command::new(bin);
                    cmd.arg(&p);
                    cmd
                }),
                "open-parent" => opener.zip(parent).map(|(bin, path)| {
                    let mut cmd = Command::new(bin);
                    cmd.arg(path);
                    cmd
                }),
                "edit-text" => edit.map(|bin| {
                    let mut cmd = Command::new(bin);
                    cmd.arg(&p);
                    cmd
                }),
                "terminal" => term,
                _ => None,
            };
            let Some(mut cmd) = cmd else { return Ok(nope) };
            // SAFETY: setsid is async-signal-safe and does not access shared Rust state.
            // SAFETY: pre_exec runs in the child before exec and sets only its session.
            unsafe {
                cmd.pre_exec(|| {
                    if libc::setsid() < 0 {
                        Err(io::Error::last_os_error())
                    } else {
                        Ok(())
                    }
                });
            }
            let mut child = cmd
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()?;
            std::thread::spawn(move || child.wait());
            Ok(ok)
        }
    }
}
fn lock() -> Value {
    let Ok((data, 0)) = worker::capture(Command::new("hyprctl").args(["-j", "locked"]), 900, 4096)
    else {
        return Value::Null;
    };
    let v = serde_json::from_slice::<Value>(&data).unwrap_or_default();
    json!(v.as_bool().or_else(|| v["locked"].as_bool()))
}

fn calculate(input: &Value) -> Value {
    static INVALID: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?i)[\x00-\x1f\x7f"'\x60;]|\b(?:command|plot|load|export|function)\b"#)
            .expect("calculator filter")
    });
    let Some(s) = input
        .as_str()
        .filter(|s| s.chars().count() <= 512 && !INVALID.is_match(s))
    else {
        return json!({"error":"Unsupported expression"});
    };
    let run = || -> io::Result<(Vec<u8>, i32)> {
        let mut out = tempfile::tempfile()?;
        let mut cmd = Command::new("qalc");
        cmd.args([
            "-defaults",
            "-set",
            "upxrates 0",
            "+u8",
            "-terse",
            "-time",
            "350",
            "--",
            s,
        ])
        .env("XDG_DATA_HOME", "/dev/null")
        .env("XDG_CONFIG_HOME", "/dev/null")
        .env("XDG_CACHE_HOME", "/dev/null")
        .stdin(Stdio::null())
        .stdout(out.try_clone()?)
        .stderr(Stdio::null());
        // SAFETY: setrlimit is applied to the child only, with an initialized limit.
        // SAFETY: pre_exec runs in the child and passes an initialized rlimit to setrlimit.
        unsafe {
            cmd.pre_exec(|| {
                let limit = libc::rlimit {
                    rlim_cur: 8193,
                    rlim_max: 8193,
                };
                if libc::setrlimit(libc::RLIMIT_FSIZE, &limit) < 0 {
                    Err(io::Error::last_os_error())
                } else {
                    Ok(())
                }
            });
        }
        let result = rice_io::run(&mut cmd, None, 1200)?;
        out.rewind()?;
        let mut data = Vec::new();
        out.take(8193).read_to_end(&mut data)?;
        Ok((data, result.status.code().unwrap_or(-1)))
    };
    let (data, code) = match run() {
        Ok(v) => v,
        Err(e)
            if matches!(
                e.kind(),
                io::ErrorKind::NotFound | io::ErrorKind::PermissionDenied
            ) =>
        {
            return json!({"fallback":true});
        }
        Err(e) if e.kind() == io::ErrorKind::TimedOut => {
            return json!({"error":"Calculation timed out"});
        }
        Err(_) => return unavailable(),
    };
    if data.len() == 8193 {
        return json!({"error":"Result is too long"});
    }
    if code < 0 || code == 9 {
        return json!({"error":"Calculation timed out"});
    }
    let raw = String::from_utf8_lossy(&data);
    let v = raw.trim();
    static INVALID_RESULT: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)^(?:aborted|timed out|undefined|[+-]?(?:nan|inf(?:inity)?|∞))$")
            .expect("calculator output")
    });
    if code != 0 || v.is_empty() || INVALID_RESULT.is_match(v) {
        return json!({"error":"Could not evaluate expression"});
    }
    json!({"value":v,"display":v.replace('\n'," ")})
}
fn handle(r: Value, quick: bool, lease: &mut Option<preview::Lease>) -> Value {
    if !r.is_object() {
        return unavailable();
    }
    if !quick && let Some(expr) = r.get("calculate") {
        return calculate(expr);
    }
    if r.get("exclusions")
        .is_some_and(|v| !v.is_array() && !v.is_string())
    {
        return unavailable();
    }
    let ex = exclusions(&r);
    if !quick && r.get("fileAction").is_some() {
        if !r["path"].is_string() || !r["fileAction"].is_string() {
            return unavailable();
        }
        return action(&r, &ex).unwrap_or_else(|_| json!({"error":"File unavailable or excluded"}));
    }
    if quick || truth(&r["preview"]) {
        return preview::show(&r, &ex, quick, lease);
    }
    search::search(&r, &ex)
}

fn mime_type(p: &Path) -> String {
    // Match the Python 3.14 standard extensions plus the host's MIME overrides.
    static TYPES: LazyLock<std::collections::HashMap<String, String>> = LazyLock::new(|| {
        let mut types = std::collections::HashMap::new();
        let mut load = |table: &str| {
            for line in table.lines() {
                let mut fields = line
                    .split('#')
                    .next()
                    .unwrap_or_default()
                    .split_whitespace();
                if let Some(mime) = fields.next() {
                    for ext in fields {
                        types.insert(ext.to_string(), mime.to_string());
                    }
                }
            }
        };
        load(include_str!("mime.types"));
        for name in [
            "/etc/mime.types",
            "/etc/httpd/mime.types",
            "/etc/httpd/conf/mime.types",
            "/etc/apache/mime.types",
            "/etc/apache2/mime.types",
            "/usr/local/etc/httpd/conf/mime.types",
            "/usr/local/lib/netscape/mime.types",
            "/usr/local/etc/mime.types",
        ] {
            if let Ok(table) = fs::read_to_string(name) {
                load(&table)
            }
        }
        types
    });
    let mut path = p;
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or_default();
    if matches!(ext, "gz" | "Z" | "bz2" | "xz" | "br" | "zst") {
        path = Path::new(path.file_stem().unwrap_or_default());
    }
    let suffix = path
        .extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_ascii_lowercase();
    let key = match suffix.as_str() {
        "tgz" | "taz" | "tz" | "tbz2" | "txz" => "tar",
        "svgz" => "svg",
        other => other,
    };
    TYPES
        .get(key)
        .cloned()
        .unwrap_or_else(|| "Unknown type".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn vietnamese_normalization() {
        assert_eq!(norm("Đặng Hà"), "dang ha");
        assert_eq!(norm("Ꭰ\0ꭰ"), "Ꭰ\0Ꭰ");
        assert_eq!(norm("Đặng Straße Σς 👨‍👩"), "dang strasse σσ 👨‍👩");
    }
    #[test]
    fn rejects_hidden() {
        assert!(allowed(Path::new("/tmp/.secret"), &[], true).is_none());
        for p in [
            "/tmp/credentials.json",
            "/home/user/id_rsa",
            "/mnt/APP.PEM",
            "/media/passkey.dat",
        ] {
            assert!(HIDDEN.is_match(p))
        }
        assert!(!HIDDEN.is_match("/media/monkey.txt"));
        assert!(SECRET.is_match("client_secret=example"));
    }
    #[test]
    fn string_exclusions_match_python_iteration() {
        assert_eq!(
            exclusions(&json!({"exclusions": "/home/private"})),
            [PathBuf::from("/")]
        );
        assert!(exclusions(&json!({"exclusions": "private"})).is_empty());
        assert!(exclusions(&json!({"exclusions": format!("{}/", "đ".repeat(64))})).is_empty());
    }
}
