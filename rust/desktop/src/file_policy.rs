use regex::Regex;
use serde_json::Value;
use std::os::unix::fs::MetadataExt;
use std::path::{Component, Path, PathBuf};
use std::sync::LazyLock;
use std::{fs, io};

static HIDDEN: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
    r"(?i)(?:^|/)\.|(?:^|[/_.\- ])(?:credentials?|secrets?|passwords?|passkeys?|tokens?|private[-_ ]?keys?|api[-_ ]?keys?|id[-_]?(?:rsa|ed25519|ecdsa|dsa)|keyrings?)(?:$|[/_.\- ])|\.(?:pem|p12|pfx|kdbx|key|jks|keystore|gpg|age)(?:$|/)"
).expect("valid privacy regex")
});

pub fn home() -> PathBuf {
    std::env::home_dir().unwrap_or_default()
}

fn normalized(path: &Path) -> PathBuf {
    let mut result = PathBuf::from("/");
    for part in path.components() {
        match part {
            Component::ParentDir => {
                result.pop();
            }
            Component::Normal(part) => result.push(part),
            _ => {}
        }
    }
    result
}

pub fn exclusions(values: Option<&Value>) -> Option<Vec<PathBuf>> {
    let mut output = Vec::new();
    let Some(values) = values else {
        return Some(output);
    };
    for value in values.as_array()?.iter().take(64).filter_map(Value::as_str) {
        if value.chars().count() >= 1024 {
            continue;
        }
        let path = if value.starts_with('/') {
            PathBuf::from(value)
        } else if let Some(tail) = value.strip_prefix("~/") {
            home().join(tail.trim_start_matches('/'))
        } else {
            continue;
        };
        let path = normalized(&path);
        let mut prefix = path.as_path();
        while let Some(parent) = prefix.parent() {
            if let Ok(real) = prefix.canonicalize() {
                output.push(real.join(path.strip_prefix(prefix).ok()?));
                break;
            }
            prefix = parent;
        }
        output.push(path);
    }
    Some(output)
}

pub fn identity(m: &fs::Metadata) -> String {
    format!("{}:{}", m.dev(), m.ino())
}

pub fn version(m: &fs::Metadata) -> String {
    let ns = |seconds: i64, nanos: i64| i128::from(seconds) * 1_000_000_000 + i128::from(nanos);
    format!(
        "{}:{}:{}:{}",
        identity(m),
        m.len(),
        ns(m.mtime(), m.mtime_nsec()),
        ns(m.ctime(), m.ctime_nsec())
    )
}

pub fn valid_identity(value: &str, max: usize) -> bool {
    let part = |s: &str| !s.is_empty() && s.len() <= max && s.bytes().all(|b| b.is_ascii_digit());
    value
        .split_once(':')
        .is_some_and(|(device, inode)| part(device) && part(inode))
}

pub fn allowed(path: &Path, exclusions: &[PathBuf]) -> Option<PathBuf> {
    if !path.is_absolute() || path.to_str()?.bytes().any(|b| b < 0x20) {
        return None;
    }
    let path = normalized(path);
    if HIDDEN.is_match(path.to_str()?) {
        return None;
    }
    let real = path.canonicalize().ok()?;
    let home = home().canonicalize().ok();
    let media = home
        .as_deref()
        .and_then(Path::file_name)
        .map(|name| Path::new("/run/media").join(name));
    if HIDDEN.is_match(real.to_str()?)
        || !(home.as_ref().is_some_and(|h| real.starts_with(h))
            || real.starts_with("/mnt")
            || real.starts_with("/media")
            || media.is_some_and(|m| real.starts_with(m)))
        || exclusions
            .iter()
            .any(|e| real.starts_with(e) || path.starts_with(e))
    {
        return None;
    }
    Some(real)
}

pub fn target(
    path: &Path,
    expected: &str,
    exclusions: &[PathBuf],
) -> io::Result<(PathBuf, fs::Metadata)> {
    let unavailable = || io::Error::from(io::ErrorKind::NotFound);
    let real = allowed(path, exclusions).ok_or_else(unavailable)?;
    let m = fs::symlink_metadata(&real)?;
    if identity(&m) != expected || !(m.is_file() || m.is_dir()) {
        return Err(unavailable());
    }
    Ok((real, m))
}
