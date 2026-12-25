use super::{Result, error, hex_to_srgb, load_scheme, sha256_bytes, wallpaper_accent};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::env;
use std::fs::{self, File};
use std::io::{BufReader, Read, Write};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};
use tempfile::{Builder, NamedTempFile};

const CONFIG: &str = "[config.wallpaper]\nset = false\ncommand = \"\"\n\n[templates]\n";
const JSON_FLAGS: [&str; 3] = ["--dry-run", "--json", "hex"];
const FIXED_FLAGS: [&str; 5] = [
    "--prefer",
    "less-saturation",
    "--source-color-index",
    "0",
    "--quiet",
];
const CACHE_LIMIT: u64 = 4096;

#[derive(Serialize, Deserialize)]
struct CacheRecord {
    schema_version: u8,
    swatches: [String; 5],
}

fn expand_home(path: &str) -> PathBuf {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    if path == "~" {
        home
    } else if let Some(path) = path.strip_prefix("~/") {
        home.join(path.trim_start_matches('/'))
    } else {
        PathBuf::from(path)
    }
}

fn absolute_path(path: &str) -> std::io::Result<PathBuf> {
    let path = std::path::absolute(expand_home(path))?;
    let mut normalized = PathBuf::new();
    for component in path.components() {
        match component {
            Component::CurDir => {}
            Component::ParentDir => {
                normalized.pop();
            }
            _ => normalized.push(component),
        }
    }
    Ok(normalized)
}

fn image_digest(path: &Path) -> std::io::Result<String> {
    let mut file = BufReader::new(File::open(path)?);
    let mut hasher = Sha256::new();
    let mut buffer = [0; 64 * 1024];
    loop {
        let count = file.read(&mut buffer)?;
        if count == 0 {
            return Ok(hasher
                .finalize()
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect());
        }
        hasher.update(&buffer[..count]);
    }
}

fn matugen_binary() -> Option<PathBuf> {
    if let Some(path) = env::var_os("RICE_MATUGEN_BINARY") {
        let path = expand_home(&path.to_string_lossy());
        return path
            .metadata()
            .ok()
            .filter(|metadata| metadata.is_file() && metadata.mode() & 0o111 != 0)
            .and_then(|_| path.canonicalize().ok());
    }
    env::split_paths(&env::var_os("PATH")?)
        .map(|dir| dir.join("matugen"))
        .find(|path| {
            path.metadata()
                .is_ok_and(|metadata| metadata.is_file() && metadata.mode() & 0o111 != 0)
        })?
        .canonicalize()
        .ok()
}

fn binary_identity(path: &Path) -> std::io::Result<[i128; 5]> {
    let stat = fs::metadata(path)?;
    let nanos = |secs: i64, subsec: i64| i128::from(secs) * 1_000_000_000 + i128::from(subsec);
    Ok([
        stat.dev().into(),
        stat.ino().into(),
        stat.len().into(),
        nanos(stat.mtime(), stat.mtime_nsec()),
        nanos(stat.ctime(), stat.ctime_nsec()),
    ])
}

fn cache_path(key: &str) -> PathBuf {
    env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|value| !value.is_empty())
        .map(|value| expand_home(&value))
        .unwrap_or_else(|| expand_home("~/.cache"))
        .join("wallpaper-switcher/previews-v1")
        .join(format!("{key}.json"))
}

fn read_cache(path: &Path) -> Option<[String; 5]> {
    let file = File::open(path).ok()?;
    let mut bytes = Vec::new();
    file.take(CACHE_LIMIT + 1).read_to_end(&mut bytes).ok()?;
    if bytes.len() as u64 > CACHE_LIMIT {
        return None;
    }
    let record: CacheRecord = serde_json::from_slice(&bytes).ok()?;
    (record.schema_version == 1
        && record
            .swatches
            .iter()
            .all(|color| hex_to_srgb(color).is_ok()))
    .then_some(record.swatches)
}

fn write_cache(path: &Path, swatches: [String; 5]) -> std::io::Result<()> {
    let parent = path.parent().expect("cache path has a directory");
    fs::create_dir_all(parent)?;
    let mut temporary = NamedTempFile::new_in(parent)?;
    serde_json::to_writer(
        &mut temporary,
        &CacheRecord {
            schema_version: 1,
            swatches,
        },
    )?;
    temporary.flush()?;
    temporary.as_file().sync_all()?;
    temporary.persist(path)?;

    let mut records = fs::read_dir(parent)?
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            let key = path.file_stem()?.to_str()?;
            if path.extension()? != "json"
                || key.len() != 64
                || !key
                    .bytes()
                    .all(|b| b.is_ascii_digit() || matches!(b, b'a'..=b'f'))
                || !entry.file_type().ok()?.is_file()
            {
                return None;
            }
            Some((entry.metadata().ok()?.modified().ok()?, path))
        })
        .collect::<Vec<_>>();
    records.sort_unstable();
    let excess = records.len().saturating_sub(256);
    for (_, path) in records.into_iter().take(excess) {
        let _ = fs::remove_file(path);
    }
    Ok(())
}

fn render(binary: &Path, snapshot: &Path, scratch: &Path, mode: &str) -> Result<String> {
    let config = scratch.join("config.toml");
    fs::write(&config, CONFIG).map_err(|e| error(e.to_string()))?;
    let stdout = scratch.join("stdout");
    let mut command = Command::new(binary);
    command
        .arg("image")
        .arg(snapshot)
        .arg("--config")
        .arg(config)
        .args(JSON_FLAGS)
        .args(["--mode", mode])
        .args(FIXED_FLAGS)
        .current_dir(scratch)
        .env("XDG_CONFIG_HOME", scratch)
        .env("XDG_CACHE_HOME", scratch)
        .env("XDG_STATE_HOME", scratch)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .stdout(File::create(&stdout).map_err(|e| error(e.to_string()))?);
    let mut child = command
        .spawn()
        .map_err(|e| error(format!("matugen: {e}")))?;
    let started = Instant::now();
    loop {
        match child.try_wait().map_err(|e| error(e.to_string()))? {
            Some(status) if status.success() => break,
            Some(status) => return Err(error(format!("matugen: {status}"))),
            None if started.elapsed() >= Duration::from_secs(8) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(error("matugen timed out"));
            }
            None => std::thread::sleep(Duration::from_millis(20)),
        }
    }
    // ponytail: Matugen emits a small, fixed set of color roles. Raise this limit if the schema expands.
    let output = File::open(stdout)
        .map_err(|e| error(e.to_string()))?
        .take(1024 * 1024);
    let palette: Value =
        serde_json::from_reader(output).map_err(|e| error(format!("invalid Matugen JSON: {e}")))?;
    let primary = palette["colors"]["primary"][mode]["color"]
        .as_str()
        .ok_or_else(|| error("Matugen JSON has no primary color"))?;
    hex_to_srgb(primary)?;
    Ok(primary.to_owned())
}

fn swatches(neutral: &Value, primary: &str) -> Result<[String; 5]> {
    let colors: BTreeMap<String, String> = serde_json::from_value(neutral.clone())
        .map_err(|e| error(format!("invalid neutral colors: {e}")))?;
    for role in [
        "accent",
        "background",
        "surface_low",
        "surface",
        "surface_high",
        "text_primary",
    ] {
        hex_to_srgb(
            colors
                .get(role)
                .ok_or_else(|| error(format!("missing neutral color {role}")))?,
        )?;
    }
    let focus = match colors.get("accent_focus") {
        Some(color) => {
            hex_to_srgb(color)?;
            color.clone()
        }
        None => wallpaper_accent(Some(primary), &colors)?,
    };
    Ok([
        focus,
        colors["accent"].clone(),
        colors["surface_low"].clone(),
        colors["surface"].clone(),
        colors["text_primary"].clone(),
    ])
}

pub(super) fn preview(
    config_home: &Path,
    wallpaper: &str,
    mode: &str,
    request_id: &str,
) -> Result<Value> {
    let wallpaper = absolute_path(wallpaper).map_err(|e| error(e.to_string()))?;
    if request_id.is_empty() || !matches!(mode, "dark" | "light") || !wallpaper.is_file() {
        return Err(error("invalid preview request"));
    }
    let scheme = load_scheme(config_home, mode)?;
    let neutral = scheme
        .get("neutral")
        .ok_or_else(|| error("missing neutral color scheme"))?;
    let binary = matugen_binary().ok_or_else(|| error("matugen is unavailable"))?;
    let identity = binary_identity(&binary).ok();
    let image_hash = image_digest(&wallpaper).ok();
    let cache = identity.zip(image_hash.as_ref()).map(|(identity, digest)| {
        let key = json!([
            "rice-theme",
            1,
            &binary,
            identity,
            CONFIG,
            JSON_FLAGS,
            FIXED_FLAGS,
            mode,
            digest,
            neutral
        ]);
        cache_path(&sha256_bytes(key.to_string().as_bytes()))
    });
    let response = |swatches| json!({"schema_version":1,"request_id":request_id,"wallpaper":wallpaper,"mode":mode,"swatches":swatches});
    if let Some(colors) = cache.as_deref().and_then(read_cache) {
        return Ok(response(colors));
    }
    let scratch = Builder::new()
        .prefix("wallpaper-preview-")
        .tempdir()
        .map_err(|e| error(e.to_string()))?;
    let mut snapshot = scratch.path().join("source");
    if let Some(extension) = wallpaper.extension() {
        snapshot.set_extension(extension);
    }
    fs::copy(&wallpaper, &snapshot)
        .and_then(|_| fs::set_permissions(&snapshot, fs::Permissions::from_mode(0o400)))
        .map_err(|e| error(e.to_string()))?;
    let primary = render(&binary, &snapshot, scratch.path(), mode)?;
    let colors = swatches(neutral, &primary)?;
    if let Some(cache) = cache
        && image_digest(&snapshot).ok() == image_hash
        && image_digest(&wallpaper).ok() == image_hash
        && binary_identity(&binary).ok() == identity
    {
        let _ = write_cache(&cache, colors.clone());
    }
    Ok(response(colors))
}
