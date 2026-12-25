mod preview;

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use toml::Value as TomlValue;

#[allow(dead_code)]
const ALPHAS: [f64; 5] = [0.72, 0.82, 0.90, 0.96, 1.0];
#[allow(dead_code)]
const MARGIN: f64 = 0.3;
#[allow(dead_code)]
const MINIMUMS: [(&str, f64); 5] = [
    ("text_primary", 4.8),
    ("text_secondary", 4.8),
    ("accent", 3.3),
    ("focus_ring", 3.3),
    ("danger", 3.3),
];

#[derive(Debug, Clone)]
struct TransactionMeta {
    rolled_back: bool,
    palette_revision: Option<String>,
}

#[derive(Debug)]
struct Error {
    message: String,
    transaction: Option<TransactionMeta>,
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}
impl std::error::Error for Error {}
type Result<T> = std::result::Result<T, Error>;

fn error(message: impl Into<String>) -> Error {
    Error {
        message: message.into(),
        transaction: None,
    }
}

fn transaction_error(
    message: impl Into<String>,
    rolled_back: bool,
    palette_revision: Option<String>,
) -> Error {
    Error {
        message: message.into(),
        transaction: Some(TransactionMeta {
            rolled_back,
            palette_revision,
        }),
    }
}

fn sha256_bytes(bytes: &[u8]) -> String {
    let mut hash = Sha256::new();
    hash.update(bytes);
    hash.finalize()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn sha256_file(path: &Path) -> Result<String> {
    Ok(sha256_bytes(
        &fs::read(path).map_err(|e| error(format!("{}: {e}", path.display())))?,
    ))
}

fn atomic_write(path: &Path, bytes: &[u8], mode: Option<u32>) -> Result<()> {
    let parent = path.parent().ok_or_else(|| error("path has no parent"))?;
    fs::create_dir_all(parent).map_err(|e| error(format!("{}: {e}", parent.display())))?;
    let name = format!(
        ".{}.rice-theme-{}",
        path.file_name()
            .and_then(|x| x.to_str())
            .unwrap_or("output"),
        std::process::id()
    );
    let staged = parent.join(name);
    {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode.unwrap_or(0o600))
            .open(&staged)
            .map_err(|e| error(format!("{}: {e}", staged.display())))?;
        file.write_all(bytes).map_err(|e| error(e.to_string()))?;
        file.sync_all().map_err(|e| error(e.to_string()))?;
        if let Some(mode) = mode {
            file.set_permissions(fs::Permissions::from_mode(mode))
                .map_err(|e| error(e.to_string()))?;
        }
    }
    fs::rename(&staged, path).map_err(|e| error(format!("{}: {e}", path.display())))?;
    Ok(())
}

fn atomic_symlink(path: &Path, target: &Path) -> Result<()> {
    let parent = path.parent().ok_or_else(|| error("path has no parent"))?;
    fs::create_dir_all(parent).map_err(|e| error(format!("{}: {e}", parent.display())))?;
    let staged = parent.join(format!(
        ".{}.rice-theme-link-{}",
        path.file_name().and_then(|x| x.to_str()).unwrap_or("link"),
        std::process::id()
    ));
    let _ = fs::remove_file(&staged);
    std::os::unix::fs::symlink(target, &staged)
        .map_err(|e| error(format!("{}: {e}", staged.display())))?;
    fs::rename(&staged, path).map_err(|e| error(format!("{}: {e}", path.display())))?;
    Ok(())
}

fn remove_path(path: &Path) -> Result<()> {
    if path.is_dir() && !path.is_symlink() {
        return Err(error(format!(
            "Expected a generated file: {}",
            path.display()
        )));
    }
    if path.exists() || path.is_symlink() {
        fs::remove_file(path).map_err(|e| error(format!("{}: {e}", path.display())))?;
    }
    Ok(())
}

fn read_appearance() -> BTreeMap<String, String> {
    let mut values = BTreeMap::new();
    for key in ["gtk-theme", "color-scheme", "icon-theme"] {
        let output = Command::new("gsettings")
            .args(["get", "org.gnome.desktop.interface", key])
            .output();
        if let Ok(output) = output
            && output.status.success()
            && let Ok(value) = String::from_utf8(output.stdout)
        {
            values.insert(key.to_owned(), value.trim().to_owned());
        }
    }
    values
}

fn restore_appearance(
    values: &BTreeMap<String, String>,
    writes: &BTreeMap<String, String>,
    failures: &mut Vec<String>,
) {
    if writes.is_empty() {
        return;
    }
    for (key, value) in values {
        if !writes.contains_key(key) {
            continue;
        }
        let result = Command::new("gsettings")
            .args(["set", "org.gnome.desktop.interface", key, value])
            .output();
        if let Err(error) = result {
            failures.push(format!("{key}: {error}"));
        } else if let Ok(output) = result
            && !output.status.success()
        {
            failures.push(format!("{key}: gsettings set failed"));
        }
    }
}

fn publish_appearance(desired: &BTreeMap<String, String>, snapshot: &mut Snapshot) -> Result<()> {
    for (key, value) in desired {
        let Some(previous_value) = snapshot.appearance.get(key) else {
            continue;
        };
        if previous_value.trim_matches('\'') == value {
            continue;
        }
        let current = Command::new("gsettings")
            .args(["get", "org.gnome.desktop.interface", key])
            .output()
            .map_err(|e| error(format!("gsettings get {key}: {e}")))?;
        if !current.status.success() {
            return Err(error(format!("gsettings get {key} failed")));
        }
        let current = String::from_utf8_lossy(&current.stdout).trim().to_owned();
        if current != *previous_value {
            return Err(error(format!(
                "Appearance setting changed during theme update: {key}"
            )));
        }
        snapshot
            .appearance_writes
            .insert(key.clone(), value.clone());
        snapshot.mark_pending()?;
        let result = Command::new("gsettings")
            .args(["set", "org.gnome.desktop.interface", key, value])
            .output()
            .map_err(|e| error(format!("gsettings set {key}: {e}")))?;
        if !result.status.success() {
            return Err(error(format!("gsettings set {key} failed")));
        }
    }
    Ok(())
}

fn command(argv: &[String], timeout: Duration) -> Result<String> {
    let mut child = Command::new(argv.first().ok_or_else(|| error("empty command"))?)
        .args(&argv[1..])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| error(format!("{}: {e}", argv.join(" "))))?;
    let started = Instant::now();
    loop {
        if let Some(status) = child.try_wait().map_err(|e| error(e.to_string()))? {
            let mut stdout = String::new();
            let mut stderr = String::new();
            if let Some(mut pipe) = child.stdout.take() {
                let _ = pipe.read_to_string(&mut stdout);
            }
            if let Some(mut pipe) = child.stderr.take() {
                let _ = pipe.read_to_string(&mut stderr);
            }
            if !status.success() {
                let detail = if stderr.trim().is_empty() {
                    stdout.trim()
                } else {
                    stderr.trim()
                };
                return Err(error(if detail.is_empty() {
                    format!(
                        "command failed with exit code {}",
                        status.code().unwrap_or(1)
                    )
                } else {
                    detail.to_owned()
                }));
            }
            let output = stdout.trim().to_owned();
            if output.to_ascii_lowercase().starts_with("error:") {
                return Err(error(output));
            }
            return Ok(output);
        }
        if started.elapsed() >= timeout {
            let _ = child.kill();
            let _ = child.wait();
            return Err(error(format!("command timed out: {}", argv.join(" "))));
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

fn lock_file(path: &Path) -> Result<File> {
    let file = OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(path)
        .map_err(|e| error(format!("{}: {e}", path.display())))?;
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
            return Ok(file);
        }
        if Instant::now() >= deadline {
            return Err(error("Another wallpaper transaction still owns the lock"));
        }
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[derive(Clone, Serialize, Deserialize)]
enum SavedPath {
    Missing,
    File { bytes: Vec<u8>, mode: u32 },
    Link(String),
}

struct Snapshot {
    directory: PathBuf,
    pending: PathBuf,
    entries: BTreeMap<PathBuf, SavedPath>,
    appearance: BTreeMap<String, String>,
    appearance_writes: BTreeMap<String, String>,
}

impl Snapshot {
    fn new(paths: &[PathBuf], state_dir: &Path) -> Result<Self> {
        let backups = state_dir.join("desktop-wallpaper/backups");
        fs::create_dir_all(&backups).map_err(|e| error(e.to_string()))?;
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let directory = backups.join(format!("{stamp}-{}", std::process::id()));
        fs::create_dir(&directory).map_err(|e| error(e.to_string()))?;
        let mut entries = BTreeMap::new();
        for path in paths {
            let saved = if path.is_symlink() {
                SavedPath::Link(
                    fs::read_link(path)
                        .map_err(|e| error(e.to_string()))?
                        .to_string_lossy()
                        .into_owned(),
                )
            } else if path.is_file() {
                SavedPath::File {
                    bytes: fs::read(path).map_err(|e| error(e.to_string()))?,
                    mode: path
                        .metadata()
                        .map_err(|e| error(e.to_string()))?
                        .permissions()
                        .mode()
                        & 0o777,
                }
            } else if path.exists() {
                return Err(error(format!(
                    "Expected file, found directory: {}",
                    path.display()
                )));
            } else {
                SavedPath::Missing
            };
            entries.insert(path.clone(), saved);
        }
        let manifest = entries
            .iter()
            .map(|(path, saved)| (path.to_string_lossy().into_owned(), saved))
            .collect::<BTreeMap<_, _>>();
        atomic_write(
            &directory.join("manifest.json"),
            &serde_json::to_vec(&manifest).map_err(|e| error(e.to_string()))?,
            Some(0o600),
        )?;
        Ok(Self {
            directory,
            pending: state_dir.join("desktop-wallpaper/pending.json"),
            entries,
            appearance: read_appearance(),
            appearance_writes: BTreeMap::new(),
        })
    }

    fn mark_pending(&self) -> Result<()> {
        let record = json!({
            "version":1,
            "snapshot":self.directory,
            "appearance":self.appearance,
            "appearance_writes":self.appearance_writes,
        });
        atomic_write(
            &self.pending,
            serde_json::to_vec(&record)
                .map_err(|e| error(e.to_string()))?
                .as_slice(),
            Some(0o600),
        )
    }

    fn restore(&self) -> Result<()> {
        let mut failures = Vec::new();
        for (path, saved) in &self.entries {
            let result = match saved {
                SavedPath::Missing => remove_path(path),
                SavedPath::Link(target) => {
                    let _ = remove_path(path);
                    atomic_symlink(path, Path::new(target))
                }
                SavedPath::File { bytes, mode } => atomic_write(path, bytes, Some(*mode)),
            };
            if let Err(e) = result {
                failures.push(format!("{}: {e}", path.display()));
            }
        }
        restore_appearance(&self.appearance, &self.appearance_writes, &mut failures);
        if failures.is_empty() {
            Ok(())
        } else {
            Err(error(failures.join("\n")))
        }
    }

    fn finish(&self) -> Result<()> {
        if self.pending.exists() {
            fs::remove_file(&self.pending).map_err(|e| error(e.to_string()))?;
        }
        Ok(())
    }

    fn recover(state_dir: &Path, config_dir: &Path) -> Result<()> {
        let pending = state_dir.join("desktop-wallpaper/pending.json");
        if !pending.is_file() {
            return Ok(());
        }
        let record: Value =
            serde_json::from_slice(&fs::read(&pending).map_err(|e| error(e.to_string()))?)
                .map_err(|e| error(format!("Invalid transaction marker: {e}")))?;
        let directory = record
            .get("snapshot")
            .and_then(Value::as_str)
            .map(PathBuf::from)
            .ok_or_else(|| error("Invalid transaction marker"))?;
        let backups = state_dir.join("desktop-wallpaper/backups");
        if record.get("version").and_then(Value::as_u64) != Some(1)
            || directory.parent() != Some(backups.as_path())
            || directory.is_symlink()
        {
            return Err(error("Unrecognized theme snapshot"));
        }
        let manifest: BTreeMap<String, SavedPath> = serde_json::from_slice(
            &fs::read(directory.join("manifest.json")).map_err(|e| error(e.to_string()))?,
        )
        .map_err(|e| error(format!("Invalid theme snapshot: {e}")))?;
        let entries: BTreeMap<PathBuf, SavedPath> = manifest
            .into_iter()
            .map(|(path, saved)| (PathBuf::from(path), saved))
            .collect();
        let allowed = managed_paths(config_dir, state_dir)?;
        if entries.keys().any(|path| !allowed.contains(path)) {
            return Err(error("Unmanaged theme path in snapshot"));
        }
        let appearance = record
            .get("appearance")
            .and_then(Value::as_object)
            .ok_or_else(|| error("Invalid appearance setting"))?;
        let appearance_writes = record
            .get("appearance_writes")
            .and_then(Value::as_object)
            .unwrap_or(&Map::new())
            .clone();
        let allowed_appearance = ["gtk-theme", "color-scheme", "icon-theme"];
        if appearance
            .keys()
            .chain(appearance_writes.keys())
            .any(|key| !allowed_appearance.contains(&key.as_str()))
        {
            return Err(error("Invalid appearance setting"));
        }
        let snapshot = Self {
            directory,
            pending,
            entries,
            appearance: appearance
                .iter()
                .filter_map(|(key, value)| {
                    value.as_str().map(|value| (key.clone(), value.to_owned()))
                })
                .collect(),
            appearance_writes: appearance_writes
                .iter()
                .filter_map(|(key, value)| {
                    value.as_str().map(|value| (key.clone(), value.to_owned()))
                })
                .collect(),
        };
        snapshot.restore()?;
        snapshot.finish()
    }
}

fn config_home() -> PathBuf {
    if let Some(root) = std::env::var_os("RICE_DOTFILES_ROOT") {
        return PathBuf::from(root).join("config");
    }
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_default()
                .join(".config")
        })
}

fn state_home() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_default()
                .join(".local/state")
        })
}

fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| state_home().join("desktop-wallpaper/runtime"))
}

fn current_wallpaper(config_dir: &Path) -> Result<PathBuf> {
    let path = config_dir.join("hypr/current_wallpaper");
    fs::canonicalize(&path).map_err(|e| error(format!("Wallpaper path is invalid: {e}")))
}

fn theme_mode(state_dir: &Path, explicit: Option<&str>) -> String {
    if matches!(explicit, Some("dark" | "light")) {
        return explicit.unwrap().to_owned();
    }
    let adaptive = state_dir.join("desktop-wallpaper/adaptive-theme.json");
    if let Ok(data) = fs::read_to_string(adaptive)
        && let Ok(value) = serde_json::from_str::<Value>(&data)
        && let Some(mode) = value
            .get("mode")
            .and_then(Value::as_str)
            .filter(|m| matches!(*m, "dark" | "light"))
    {
        return mode.to_owned();
    }
    if let Ok(scheme) = command(
        &[
            "gsettings".into(),
            "get".into(),
            "org.gnome.desktop.interface".into(),
            "color-scheme".into(),
        ],
        Duration::from_secs(2),
    ) {
        if scheme.contains("prefer-light") {
            return "light".into();
        }
        if scheme.contains("prefer-dark") {
            return "dark".into();
        }
    }
    "dark".into()
}

fn reduce_motion(config_dir: &Path) -> bool {
    let path = config_dir.join("rice-settings/preferences.json");
    fs::read_to_string(path)
        .ok()
        .and_then(|text| serde_json::from_str::<Value>(&text).ok())
        .and_then(|value| {
            value
                .get("ui")
                .and_then(|ui| ui.get("reduceMotion"))
                .and_then(Value::as_bool)
        })
        .unwrap_or(false)
}

fn transition_fps() -> u32 {
    let Ok(output) = command(
        &["hyprctl".into(), "monitors".into(), "-j".into()],
        Duration::from_secs(2),
    ) else {
        return 60;
    };
    let Ok(monitors) = serde_json::from_str::<Value>(&output) else {
        return 60;
    };
    let Some(monitors) = monitors.as_array() else {
        return 60;
    };
    let fps = monitors
        .iter()
        .filter_map(|monitor| {
            if monitor
                .get("disabled")
                .and_then(Value::as_bool)
                .unwrap_or(false)
                || monitor.get("dpmsStatus").and_then(Value::as_bool) == Some(false)
            {
                return None;
            }
            monitor
                .get("refreshRate")
                .and_then(Value::as_f64)
                .filter(|rate| rate.is_finite() && *rate > 0.0)
        })
        .fold(60.0, f64::max)
        .round();
    fps.clamp(1.0, 65535.0) as u32
}

fn managed_paths(config_dir: &Path, state_dir: &Path) -> Result<Vec<PathBuf>> {
    let names = [
        "hypr/current_wallpaper",
        "hypr/rice-theme.lua",
        "hypr/colors.conf",
        "hypr/hyprlock-colors.conf",
        "rice/theme/matugen.json",
        "micro/colorschemes/adaptive.micro",
        "alacritty/themes/rice.toml",
        "gtk-3.0/gtk.css",
        "gtk-4.0/gtk.css",
        "qt5ct/colors/rice.conf",
        "qt6ct/colors/rice.conf",
        "btop/themes/rice.theme",
        "gtk-3.0/settings.ini",
        "gtk-4.0/settings.ini",
        "qt5ct/qt5ct.conf",
        "qt6ct/qt6ct.conf",
    ];
    let mut paths = names
        .iter()
        .map(|name| config_dir.join(name))
        .collect::<Vec<_>>();
    for relative in configured_matugen_outputs(config_dir)? {
        let path = config_dir.join(relative);
        if !paths.contains(&path) {
            paths.push(path);
        }
    }
    paths.push(state_dir.join("desktop-wallpaper/adaptive-theme.json"));
    Ok(paths)
}

fn resolve_template_path(raw: &str, config_dir: &Path, source_dir: &Path) -> Result<PathBuf> {
    let raw = raw.trim().trim_matches(['\'', '"']);
    let home_config = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_default()
        .join(".config");
    let path = if let Some(rest) = raw.strip_prefix("~/.config/") {
        config_dir.join(rest)
    } else if raw == "~/.config" {
        config_dir.to_path_buf()
    } else {
        PathBuf::from(raw)
    };
    let path = if path.is_absolute() {
        if let Ok(relative) = path.strip_prefix(&home_config) {
            config_dir.join(relative)
        } else {
            path
        }
    } else {
        source_dir.join(path)
    };
    let mut normalized = PathBuf::new();
    for component in path.components() {
        match component {
            std::path::Component::CurDir => {}
            std::path::Component::ParentDir => {
                normalized.pop();
            }
            component => normalized.push(component.as_os_str()),
        }
    }
    Ok(normalized)
}

fn configured_matugen_outputs(config_dir: &Path) -> Result<Vec<String>> {
    let mut names = vec![
        "hypr/colors.conf".to_owned(),
        "rice/theme/matugen.json".to_owned(),
        "micro/colorschemes/adaptive.micro".to_owned(),
        "alacritty/themes/rice.toml".to_owned(),
        "gtk-3.0/gtk.css".to_owned(),
        "gtk-4.0/gtk.css".to_owned(),
        "qt5ct/colors/rice.conf".to_owned(),
        "qt6ct/colors/rice.conf".to_owned(),
        "btop/themes/rice.theme".to_owned(),
        "hypr/hyprlock-colors.conf".to_owned(),
    ];
    let source = config_dir.join("matugen/config.toml");
    if !source.is_file() {
        return Ok(names);
    }
    let text =
        fs::read_to_string(&source).map_err(|e| error(format!("{}: {e}", source.display())))?;
    let settings = TomlValue::Table(
        toml::from_str::<toml::Table>(&text)
            .map_err(|e| error(format!("Invalid Matugen config: {e}")))?,
    );
    let source_dir = source.parent().unwrap_or(config_dir);
    if let Some(templates) = settings.get("templates").and_then(TomlValue::as_table) {
        for template in templates.values() {
            let Some(raw) = template.get("output_path").and_then(TomlValue::as_str) else {
                continue;
            };
            let path = resolve_template_path(raw, config_dir, source_dir)?;
            let relative = path.strip_prefix(config_dir).map_err(|_| {
                error("Matugen outputs must stay inside the managed config directory")
            })?;
            let relative = relative.to_string_lossy().replace('\\', "/");
            if !names.contains(&relative) {
                names.push(relative);
            }
        }
    }
    Ok(names)
}

fn rice_import(config_dir: &Path) -> Result<Value> {
    let mut output = Map::new();
    for mode in ["dark", "light"] {
        let scheme = load_scheme(config_dir, mode)?;
        let mut roles = Map::new();
        for group in ["neutral", "semantic", "terminal"] {
            if let Some(values) = scheme.get(group).and_then(Value::as_object) {
                for (role, value) in values {
                    let color = value
                        .as_str()
                        .ok_or_else(|| error("invalid neutral color"))?;
                    hex_to_srgb(color)?;
                    roles.insert(role.clone(), json!({"color":color}));
                }
            }
        }
        output.insert(mode.into(), Value::Object(roles));
    }
    let default = output.get("dark").cloned().unwrap_or(Value::Null);
    output.insert("default".into(), default);
    Ok(json!({"rice":output}))
}

fn render_matugen(
    wallpaper: &Path,
    config_dir: &Path,
    mode: &str,
) -> Result<BTreeMap<String, Vec<u8>>> {
    let source = config_dir.join("matugen/config.toml");
    let source_text =
        fs::read_to_string(&source).map_err(|e| error(format!("{}: {e}", source.display())))?;
    let mut settings = TomlValue::Table(
        toml::from_str::<toml::Table>(&source_text)
            .map_err(|e| error(format!("Invalid Matugen config: {e}")))?,
    );
    let wallpaper_set = settings
        .get("config")
        .and_then(|config| config.get("wallpaper"))
        .and_then(|wallpaper| wallpaper.get("set"))
        .and_then(TomlValue::as_bool)
        .unwrap_or(true);
    if wallpaper_set {
        return Err(error(
            "Matugen wallpaper changes bypass the transaction; set config.wallpaper.set=false",
        ));
    }
    let source_dir = source.parent().unwrap_or(config_dir);
    let templates = settings
        .get_mut("templates")
        .and_then(TomlValue::as_table_mut)
        .ok_or_else(|| error("Matugen config has no templates table"))?;
    let scratch = std::env::temp_dir().join(format!("rice-theme-matugen-{}", std::process::id()));
    let _ = fs::remove_dir_all(&scratch);
    fs::create_dir_all(&scratch).map_err(|e| error(e.to_string()))?;
    let mut outputs = Vec::new();
    for (_, template) in templates.iter_mut() {
        let table = template
            .as_table_mut()
            .ok_or_else(|| error("Matugen template must be a table"))?;
        for hook in ["pre_hook", "post_hook"] {
            let hook_active = table.get(hook).is_some_and(|value| match value {
                TomlValue::Boolean(value) => *value,
                TomlValue::String(value) => !value.is_empty(),
                _ => true,
            });
            if hook_active {
                return Err(error(
                    "Matugen template hooks need backup paths before transactional theme generation",
                ));
            }
        }
        let raw_output = table
            .get("output_path")
            .and_then(TomlValue::as_str)
            .ok_or_else(|| error("Matugen template is missing output_path"))?;
        let output = resolve_template_path(raw_output, config_dir, source_dir)?;
        let relative = output
            .strip_prefix(config_dir)
            .map_err(|_| error("Matugen outputs must stay inside the managed config directory"))?;
        let relative = relative.to_string_lossy().replace('\\', "/");
        outputs.push(relative.clone());
        let output_path = scratch.join(&relative);
        if let Some(parent) = output_path.parent() {
            fs::create_dir_all(parent).map_err(|e| error(e.to_string()))?;
        }
        table.insert(
            "output_path".into(),
            TomlValue::String(output_path.display().to_string()),
        );

        if let Some(raw_input) = table.get("input_path").and_then(TomlValue::as_str) {
            let input = resolve_template_path(raw_input, config_dir, source_dir)?;
            let input =
                fs::canonicalize(&input).map_err(|e| error(format!("{}: {e}", input.display())))?;
            table.insert(
                "input_path".into(),
                TomlValue::String(input.display().to_string()),
            );
        }
    }

    let config = scratch.join("config.toml");
    fs::write(
        &config,
        toml::to_string(&settings).map_err(|e| error(e.to_string()))?,
    )
    .map_err(|e| error(e.to_string()))?;
    let command_args = vec![
        "matugen".into(),
        "image".into(),
        wallpaper.to_string_lossy().into_owned(),
        "--config".into(),
        config.to_string_lossy().into_owned(),
        "--import-json-string".into(),
        serde_json::to_string(&rice_import(config_dir)?).map_err(|e| error(e.to_string()))?,
        "--mode".into(),
        mode.into(),
        "--prefer".into(),
        "less-saturation".into(),
        "--source-color-index".into(),
        "0".into(),
        "--quiet".into(),
    ];
    let result = (|| {
        let _ = command(&command_args, Duration::from_secs(90))?;
        let mut rendered = BTreeMap::new();
        for relative in &outputs {
            let path = scratch.join(relative);
            rendered.insert(
                relative.clone(),
                fs::read(&path).map_err(|e| error(format!("{}: {e}", path.display())))?,
            );
        }
        Ok(rendered)
    })();
    let _ = fs::remove_dir_all(&scratch);
    result
}

fn generate_hyprland_lua(config_dir: &Path, palette: &Value, mode: &str) -> Result<Vec<u8>> {
    let scheme = load_scheme(config_dir, mode)?;
    let group = |name: &str, role: &str| -> Result<String> { role_string(&scheme, name, role) };
    let rgb = |value: String| format!("rgb({})", value.trim_start_matches('#'));
    let primary = rgb(group("neutral", "accent")?);
    let surface = rgb(group("neutral", "surface")?);
    let on_surface = rgb(group("neutral", "text_primary")?);
    let secondary = rgb(group("neutral", "surface_high")?);
    let error = rgb(group("semantic", "danger")?);
    let on_error = rgb(group("semantic", "on_danger")?);
    let active = rgb(group("neutral", "outline_strong")?);
    let inactive = rgb(group("neutral", "outline")?);
    let mut colors = BTreeMap::new();
    for role in [
        "background",
        "surface_low",
        "surface",
        "surface_high",
        "text_primary",
        "text_secondary",
        "outline",
        "outline_strong",
        "accent",
        "on_accent",
        "shadow",
    ] {
        colors.insert(role.into(), group("neutral", role)?);
    }
    for role in ["danger", "on_danger", "warning", "success", "info"] {
        colors.insert(role.into(), group("semantic", role)?);
    }
    let candidate = palette
        .get(mode)
        .and_then(|v| v.get("mDynamicAccent"))
        .and_then(Value::as_str);
    let focus = rgb(wallpaper_accent(candidate, &colors)?);
    Ok(format!(r#"-- Generated by Rice's Dark/Light theme transaction.

local primary = "{primary}"
local surface = "{surface}"
local on_surface = "{on_surface}"
local secondary = "{secondary}"
local on_secondary = on_surface
local error = "{error}"
local on_error = "{on_error}"

local function apply_theme()
    hl.config({{
        general = {{ col = {{ active_border = "{active}", inactive_border = "{inactive}" }} }},
        group = {{
            col = {{ border_active = "{active}", border_inactive = "{inactive}",
                border_locked_active = error, border_locked_inactive = surface }},
            groupbar = {{
                col = {{ active = secondary, inactive = surface, locked_active = error, locked_inactive = surface }},
                text_color = on_secondary, text_color_inactive = on_surface,
                text_color_locked_active = on_error, text_color_locked_inactive = on_surface,
            }},
        }},
    }})
    hl.window_rule({{ name = "rice-maximized-accent",
        match = {{ fullscreen_state_internal = 1, focus = true }}, border_color = "{focus}" }})
end

return {{ colors = {{ primary = primary, surface = surface, on_surface = on_surface,
    secondary = secondary, on_secondary = on_secondary, error = error, on_error = on_error }},
    apply_theme = apply_theme }}
"#).into_bytes())
}

fn set_ini(path: &Path, section: &str, values: &[(&str, String)]) -> Result<()> {
    let target = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let mut lines = fs::read_to_string(&target)
        .unwrap_or_default()
        .lines()
        .map(str::to_owned)
        .collect::<Vec<_>>();
    let header = format!("[{section}]");
    let start = lines.iter().position(|line| line.trim() == header);
    let start = match start {
        Some(start) => start,
        None => {
            lines.push(header);
            lines.len() - 1
        }
    };
    let mut end = lines
        .iter()
        .enumerate()
        .skip(start + 1)
        .find_map(|(index, line)| line.trim().starts_with('[').then_some(index))
        .unwrap_or(lines.len());
    for (key, value) in values {
        let replacement = format!("{key}={value}");
        if let Some(index) = (start + 1..end).find(|index| {
            lines[*index]
                .split_once('=')
                .map(|(left, _)| left.trim() == *key)
                .unwrap_or(false)
        }) {
            lines[index] = replacement;
        } else {
            let insert_at = end.min(lines.len());
            lines.insert(insert_at, replacement);
            if insert_at <= end {
                end += 1;
            }
        }
    }
    let output = format!("{}\n", lines.join("\n"));
    let mode = target
        .metadata()
        .map(|meta| meta.permissions().mode() & 0o777)
        .unwrap_or(0o600);
    atomic_write(&target, output.as_bytes(), Some(mode))
}

fn sync_toolkit_settings(config_dir: &Path, mode: &str) -> Result<BTreeMap<String, String>> {
    let icons = if mode == "dark" {
        "Papirus-Dark"
    } else {
        "Papirus"
    };
    let gtk_theme = if mode == "dark" {
        "adw-gtk3-dark"
    } else {
        "adw-gtk3"
    };
    let data_home = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_default()
                .join(".local/share")
        });
    let icon_available = [
        PathBuf::from("/usr/share/icons"),
        data_home.join("icons"),
        std::env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_default()
            .join(".icons"),
    ]
    .iter()
    .any(|directory| directory.join(icons).is_dir());
    for app in ["gtk-3.0", "gtk-4.0", "qt5ct", "qt6ct"] {
        let path = if app.starts_with("gtk") {
            config_dir.join(app).join("settings.ini")
        } else {
            config_dir.join(app).join(format!("{app}.conf"))
        };
        if !path.parent().is_some_and(Path::is_dir) || (app.starts_with("qt") && !path.is_file()) {
            continue;
        }
        let mut values = Vec::new();
        if app.starts_with("gtk") {
            values.push(("gtk-theme-name", gtk_theme.to_owned()));
            values.push((
                "gtk-application-prefer-dark-theme",
                if mode == "dark" { "1" } else { "0" }.to_owned(),
            ));
        } else {
            values.push(("custom_palette", "true".into()));
            values.push((
                "color_scheme_path",
                config_dir
                    .join(app)
                    .join("colors/rice.conf")
                    .display()
                    .to_string(),
            ));
        }
        if icon_available {
            values.push((
                if app.starts_with("gtk") {
                    "gtk-icon-theme-name"
                } else {
                    "icon_theme"
                },
                icons.into(),
            ));
        }
        set_ini(
            &path,
            if app.starts_with("gtk") {
                "Settings"
            } else {
                "Appearance"
            },
            &values,
        )?;
    }
    let mut appearance = BTreeMap::from([
        ("gtk-theme".to_owned(), gtk_theme.to_owned()),
        ("color-scheme".to_owned(), format!("prefer-{mode}")),
    ]);
    if icon_available {
        appearance.insert("icon-theme".to_owned(), icons.to_owned());
    }
    Ok(appearance)
}

fn reload_compositor() -> Result<()> {
    if std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some()
        || Command::new("sh")
            .arg("-c")
            .arg("command -v hyprctl")
            .status()
            .is_ok_and(|status| status.success())
    {
        let _ = command(
            &["hyprctl".into(), "reload".into(), "config-only".into()],
            Duration::from_secs(5),
        )?;
        let errors = command(
            &["hyprctl".into(), "configerrors".into()],
            Duration::from_secs(5),
        )?;
        if !errors.is_empty() {
            return Err(error(errors));
        }
    }
    Ok(())
}

fn write_generated(config_dir: &Path, rendered: BTreeMap<String, Vec<u8>>) -> Result<()> {
    for (relative, bytes) in rendered {
        let path = config_dir.join(relative);
        let target = fs::canonicalize(&path).unwrap_or(path);
        atomic_write(&target, &bytes, None)?;
    }
    Ok(())
}

fn write_adaptive(
    state_dir: &Path,
    config_dir: &Path,
    palette: &Value,
    wallpaper: &Path,
    palette_sha: &str,
    mode: &str,
) -> Result<()> {
    let tokens = derive_neutral_tokens(
        config_dir,
        palette,
        &sha256_file(wallpaper)?,
        palette_sha,
        mode,
    )?;
    if !tokens["contrast"]["satisfied"].as_bool().unwrap_or(false) {
        return Err(error(format!(
            "Insufficient Rice palette contrast: {}",
            tokens["contrast"]["unsatisfied_roles"]
        )));
    }
    let bytes = serde_json::to_vec(&tokens).map_err(|e| error(e.to_string()))?;
    atomic_write(
        &state_dir.join("desktop-wallpaper/adaptive-theme.json"),
        &bytes,
        Some(0o600),
    )
}

fn apply_transaction(
    config_dir: &Path,
    state_dir: &Path,
    runtime: &Path,
    wallpaper: &Path,
    mode: Option<&str>,
    apply_wallpaper: bool,
    animate: bool,
) -> Result<String> {
    let lock = lock_file(&runtime.join("rice-wallpaper-apply.lock"))?;
    let _lock = lock;
    Snapshot::recover(state_dir, config_dir)?;
    let old_wallpaper = config_dir
        .join("hypr/current_wallpaper")
        .canonicalize()
        .ok();
    let paths = managed_paths(config_dir, state_dir)?;
    let mut snapshot = Snapshot::new(&paths, state_dir)?;
    snapshot.mark_pending()?;
    let previous_revision = config_dir
        .join("rice/theme/matugen.json")
        .is_file()
        .then(|| sha256_file(&config_dir.join("rice/theme/matugen.json")).ok())
        .flatten();
    let mut changed_backend = false;
    let result = (|| {
        let target_mode = theme_mode(state_dir, mode);
        if apply_wallpaper {
            let image_args = if animate {
                vec![
                    "swww".into(),
                    "img".into(),
                    wallpaper.display().to_string(),
                    "--transition-type".into(),
                    "grow".into(),
                    "--transition-pos".into(),
                    "center".into(),
                    "--transition-fps".into(),
                    transition_fps().to_string(),
                    "--transition-duration".into(),
                    "1.8".into(),
                    "--transition-bezier".into(),
                    ".54,0,.34,.99".into(),
                ]
            } else {
                vec![
                    "swww".into(),
                    "img".into(),
                    wallpaper.display().to_string(),
                    "--transition-type".into(),
                    "none".into(),
                ]
            };
            let _ = command(&image_args, Duration::from_secs(10))?;
            changed_backend = true;
        }
        let rendered = render_matugen(wallpaper, config_dir, &target_mode)?;
        let palette_bytes = rendered
            .get("rice/theme/matugen.json")
            .ok_or_else(|| error("Matugen palette was not rendered"))?;
        let palette: Value = serde_json::from_slice(palette_bytes)
            .map_err(|e| error(format!("Matugen palette is invalid: {e}")))?;
        for current_mode in ["dark", "light"] {
            if palette
                .get(current_mode)
                .and_then(|v| v.get("mDynamicAccent"))
                .and_then(Value::as_str)
                .is_none()
            {
                return Err(error(format!(
                    "Matugen palette is missing a valid {current_mode} accent"
                )));
            }
        }
        let palette_sha = sha256_bytes(palette_bytes);
        let lua = generate_hyprland_lua(config_dir, &palette, &target_mode)?;
        write_generated(config_dir, rendered)?;
        let lua_path = config_dir.join("hypr/rice-theme.lua");
        let lua_target = fs::canonicalize(&lua_path).unwrap_or(lua_path);
        atomic_write(&lua_target, &lua, None)?;
        let appearance = sync_toolkit_settings(config_dir, &target_mode)?;
        reload_compositor()?;
        publish_appearance(&appearance, &mut snapshot)?;
        if apply_wallpaper {
            atomic_symlink(&config_dir.join("hypr/current_wallpaper"), wallpaper)?;
        }
        write_adaptive(
            state_dir,
            config_dir,
            &palette,
            wallpaper,
            &palette_sha,
            &target_mode,
        )?;
        snapshot.finish()?;
        Ok(palette_sha)
    })();
    if let Err(cause) = result {
        let restored = snapshot.restore().is_ok();
        if restored {
            if changed_backend && let Some(old) = old_wallpaper {
                let _ = command(
                    &[
                        "swww".into(),
                        "img".into(),
                        old.display().to_string(),
                        "--transition-type".into(),
                        "none".into(),
                    ],
                    Duration::from_secs(10),
                );
            }
            let _ = reload_compositor();
            let _ = snapshot.finish();
        }
        return Err(transaction_error(
            if restored {
                format!("{} (rolled back)", cause.message)
            } else {
                format!(
                    "{} (rollback incomplete; snapshot retained at {})",
                    cause.message,
                    snapshot.directory.display()
                )
            },
            restored,
            previous_revision,
        ));
    }
    result
}

fn number(value: &Value, lower: f64, upper: f64, name: &str) -> Result<f64> {
    let Some(value) = value.as_f64() else {
        return Err(error(format!(
            "{name} must be finite and in [{lower}, {upper}]"
        )));
    };
    if !value.is_finite() || !(lower..=upper).contains(&value) {
        return Err(error(format!(
            "{name} must be finite and in [{lower}, {upper}]"
        )));
    }
    Ok(value)
}

fn hex_to_srgb(color: &str) -> Result<[f64; 3]> {
    if color.len() != 7
        || !color.starts_with('#')
        || !color[1..].bytes().all(|b| b.is_ascii_hexdigit())
    {
        return Err(error("color must be strict #RRGGBB"));
    }
    Ok([
        u8::from_str_radix(&color[1..3], 16).unwrap() as f64 / 255.0,
        u8::from_str_radix(&color[3..5], 16).unwrap() as f64 / 255.0,
        u8::from_str_radix(&color[5..7], 16).unwrap() as f64 / 255.0,
    ])
}

fn luminance(color: &str) -> Result<f64> {
    let rgb = hex_to_srgb(color)?;
    Ok(rgb
        .into_iter()
        .zip([0.2126, 0.7152, 0.0722])
        .map(|(c, weight)| {
            let linear = if c <= 0.04045 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            };
            linear * weight
        })
        .sum())
}

fn contrast_ratio(foreground: &str, background: &str) -> Result<f64> {
    let (a, b) = (luminance(foreground)?, luminance(background)?);
    Ok((a.max(b) + 0.05) / (a.min(b) + 0.05))
}

fn composite_rgb(foreground: &str, background: &str, alpha: f64) -> Result<String> {
    let front = hex_to_srgb(foreground)?;
    let back = hex_to_srgb(background)?;
    let alpha = number(&Value::from(alpha), 0.0, 1.0, "alpha")?;
    let channels = front
        .into_iter()
        .zip(back)
        .map(|(f, b)| ((f * alpha + b * (1.0 - alpha)) * 255.0 + 0.5).floor() as u8)
        .collect::<Vec<_>>();
    Ok(format!(
        "#{:02X}{:02X}{:02X}",
        channels[0], channels[1], channels[2]
    ))
}

fn check_hex_values(value: &Value) -> Result<()> {
    let Some(value) = value.as_object() else {
        return Err(error("palette group must be an object"));
    };
    for color in value.values() {
        let Some(color) = color.as_str() else {
            return Err(error("palette color must be a string"));
        };
        hex_to_srgb(color)?;
    }
    Ok(())
}

fn load_scheme(config_dir: &Path, mode: &str) -> Result<Value> {
    let path = config_dir.join("rice/theme/neutral.json");
    let data = fs::read_to_string(&path).map_err(|e| error(format!("{}: {e}", path.display())))?;
    let value: Value =
        serde_json::from_str(&data).map_err(|e| error(format!("{}: {e}", path.display())))?;
    value
        .get(mode)
        .cloned()
        .ok_or_else(|| error(format!("Missing {mode} color scheme")))
}

fn role_string(scheme: &Value, group: &str, role: &str) -> Result<String> {
    scheme
        .get(group)
        .and_then(|v| v.get(role))
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or_else(|| error(format!("Missing color role {group}.{role}")))
}

fn wallpaper_accent(candidate: Option<&str>, colors: &BTreeMap<String, String>) -> Result<String> {
    let Some(candidate) = candidate else {
        return Ok(colors["accent"].clone());
    };
    let accent = colors["accent"].clone();
    let blended = composite_rgb(candidate, &accent, 0.76)?;
    for role in ["background", "surface_low", "surface", "surface_high"] {
        if contrast_ratio(&blended, &colors[role])? < 3.3 {
            return Ok(accent);
        }
    }
    Ok(blended)
}

fn contrast_check(ratio: f64, minimum: f64) -> Value {
    json!({"ratio":ratio,"minimum":minimum,"satisfied":ratio >= minimum})
}

#[allow(dead_code)]
fn derive_tokens(
    palette: &Value,
    wallpaper_sha: &str,
    palette_sha: &str,
    mode: &str,
    samples: &[String],
) -> Result<Value> {
    if !matches!(mode, "dark" | "light") {
        return Err(error("mode must be dark or light"));
    }
    for (name, value) in [
        ("wallpaper_sha", wallpaper_sha),
        ("palette_sha", palette_sha),
    ] {
        if value.len() != 64 || !value.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(error(format!("{name} must be a full 64-hex SHA-256")));
        }
    }
    for sample in samples {
        hex_to_srgb(sample)?;
    }
    let selected = palette
        .get(mode)
        .ok_or_else(|| error(format!("requested palette mode is missing: {mode}")))?;
    let mut colors = BTreeMap::new();
    let roles = [
        ("mSurface", "background"),
        ("mSurfaceVariant", "surface_low"),
        ("mSurfaceVariant", "surface"),
        ("mHover", "surface_high"),
        ("mOnSurface", "text_primary"),
        ("mOnSurfaceVariant", "text_secondary"),
        ("mPrimary", "accent"),
        ("mOnPrimary", "on_accent"),
        ("mOutline", "outline"),
        ("mPrimary", "focus_ring"),
        ("mError", "danger"),
    ];
    let native = selected
        .as_object()
        .ok_or_else(|| error("palette mode must be an object"))?;
    for (source, target) in roles {
        let value = native.get(source).and_then(Value::as_str).or_else(|| {
            native
                .get(match source {
                    "mSurface" => "surface",
                    "mSurfaceVariant" => "surface_variant",
                    "mOnSurface" => "on_surface",
                    "mOnSurfaceVariant" => "on_surface_variant",
                    "mPrimary" => "primary",
                    "mOnPrimary" => "on_primary",
                    "mOutline" => "outline",
                    "mError" => "error",
                    _ => "hover",
                })
                .and_then(Value::as_str)
        });
        let Some(value) = value else {
            return Err(error(format!("missing palette role {source}")));
        };
        hex_to_srgb(value)?;
        colors.insert(target.to_string(), value.to_uppercase());
    }
    let mut checks = Map::new();
    checks.insert(
        "on_accent".into(),
        contrast_check(
            contrast_ratio(&colors["on_accent"], &colors["accent"])?,
            4.8,
        ),
    );
    let mut materials = Map::new();
    for (material, surface) in [
        ("bar", "surface_low"),
        ("panel", "surface"),
        ("notification", "surface_high"),
    ] {
        let alpha = ALPHAS[..4]
            .iter()
            .copied()
            .find(|alpha| {
                MINIMUMS.iter().all(|(role, minimum)| {
                    let ratio = if *alpha == 1.0 {
                        contrast_ratio(&colors[*role], &colors[surface]).unwrap_or(0.0)
                    } else {
                        samples
                            .iter()
                            .map(|sample| {
                                composite_rgb(&colors[surface], sample, *alpha)
                                    .ok()
                                    .and_then(|s| contrast_ratio(&colors[*role], &s).ok())
                                    .unwrap_or(0.0)
                            })
                            .fold(21.0, f64::min)
                    };
                    ratio >= *minimum
                })
            })
            .unwrap_or(1.0);
        materials.insert(
            material.into(),
            json!({"opacity":alpha,"style":if alpha == 1.0 {"solid"} else {"balanced"}}),
        );
        for (role, minimum) in MINIMUMS {
            let ratio = if alpha == 1.0 || samples.is_empty() {
                contrast_ratio(&colors[role], &colors[surface])?
            } else {
                samples
                    .iter()
                    .map(|sample| {
                        composite_rgb(&colors[surface], sample, alpha)
                            .and_then(|s| contrast_ratio(&colors[role], &s))
                            .unwrap_or(0.0)
                    })
                    .fold(21.0, f64::min)
            };
            checks.insert(format!("{material}.{role}"), contrast_check(ratio, minimum));
        }
    }
    let unsatisfied = checks
        .iter()
        .filter_map(|(k, v)| (!v["satisfied"].as_bool().unwrap_or(false)).then_some(k.clone()))
        .collect::<Vec<_>>();
    Ok(json!({
        "schema_version":1,"source_palette_sha256":palette_sha.to_lowercase(),"wallpaper_sha256":wallpaper_sha.to_lowercase(),"mode":mode,
        "colors":colors,"materials":materials,"motion":{"hover_ms":120,"popup_ms":190,"overlay_ms":240},"quality":"balanced",
        "contrast":{"basis":if samples.is_empty(){"opaque"}else{"samples"},"sample_count":samples.len(),"safety_margin":MARGIN,"renderer_model":"srgb_channel_blend","renderer_verified":false,"satisfied":unsatisfied.is_empty(),"unsatisfied_roles":unsatisfied,"checks":checks}
    }))
}

fn derive_neutral_tokens(
    config_dir: &Path,
    palette: &Value,
    wallpaper_sha: &str,
    palette_sha: &str,
    mode: &str,
) -> Result<Value> {
    let scheme = load_scheme(config_dir, mode)?;
    let mut colors = BTreeMap::new();
    for group in ["neutral", "semantic"] {
        check_hex_values(
            scheme
                .get(group)
                .ok_or_else(|| error(format!("Missing {mode} {group} colors")))?,
        )?;
        if let Some(object) = scheme[group].as_object() {
            for (key, value) in object {
                colors.insert(key.clone(), value.as_str().unwrap().to_uppercase());
            }
        }
    }
    colors.insert("focus_ring".into(), colors["accent"].clone());
    if let Some(value) = scheme
        .get("neutral")
        .and_then(|v| v.get("accent_focus"))
        .and_then(Value::as_str)
    {
        colors.insert("accent_focus".into(), value.to_uppercase());
    } else {
        let candidate = palette
            .get(mode)
            .and_then(|v| v.get("mDynamicAccent"))
            .and_then(Value::as_str);
        colors.insert("accent_focus".into(), wallpaper_accent(candidate, &colors)?);
    }
    let checks = json!({
        "on_accent": contrast_check(contrast_ratio(&colors["on_accent"], &colors["accent"] )?, 4.8),
        "on_danger": contrast_check(contrast_ratio(&colors["on_danger"], &colors["danger"] )?, 4.8),
    });
    let mut all_checks = checks.as_object().unwrap().clone();
    for (material, surface_role) in [
        ("bar", "surface_low"),
        ("panel", "surface"),
        ("notification", "surface_high"),
    ] {
        let alpha = scheme
            .get("materials")
            .and_then(|v| v.get(material))
            .and_then(Value::as_f64)
            .ok_or_else(|| error("missing material opacity"))?;
        for (role, minimum) in [
            ("text_primary", 4.8),
            ("text_secondary", 4.8),
            ("accent", 3.3),
            ("focus_ring", 3.3),
            ("danger", 4.8),
            ("warning", 4.8),
            ("success", 4.8),
            ("info", 4.8),
        ] {
            let ratio = if alpha == 1.0 {
                contrast_ratio(&colors[role], &colors[surface_role])?
            } else {
                ["#000000", "#FFFFFF"]
                    .into_iter()
                    .map(|sample| {
                        composite_rgb(&colors[surface_role], sample, alpha)
                            .and_then(|surface| contrast_ratio(&colors[role], &surface))
                            .unwrap_or(0.0)
                    })
                    .fold(21.0, f64::min)
            };
            all_checks.insert(format!("{material}.{role}"), contrast_check(ratio, minimum));
        }
    }
    let unsatisfied = all_checks
        .iter()
        .filter_map(|(k, v)| (!v["satisfied"].as_bool().unwrap_or(false)).then_some(k.clone()))
        .collect::<Vec<_>>();
    let materials = ["bar", "panel", "notification"]
        .into_iter()
        .map(|name| {
            (
                name.to_string(),
                json!({"opacity":scheme["materials"][name],"style":"balanced"}),
            )
        })
        .collect::<Map<_, _>>();
    Ok(
        json!({"schema_version":1,"source_palette_sha256":palette_sha.to_lowercase(),"wallpaper_sha256":wallpaper_sha.to_lowercase(),"mode":mode,"colors":colors,"materials":materials,"motion":{"hover_ms":120,"popup_ms":190,"overlay_ms":240},"quality":"balanced","contrast":{"basis":"extremes","satisfied":unsatisfied.is_empty(),"unsatisfied_roles":unsatisfied,"checks":all_checks}}),
    )
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if let Err(error) = run() {
        if args.iter().any(|arg| arg == "--json") && error.transaction.is_none() {
            emit_failure_json(&args, &error);
        }
        eprintln!("rice-theme: {error}");
        std::process::exit(1);
    }
}

fn emit_failure_json(args: &[String], failure: &Error) {
    let mut request_id = None;
    let mut wallpaper = None;
    let mut index = 0;
    while index < args.len() {
        match args[index].as_str() {
            "--request-id" => {
                request_id = args.get(index + 1).cloned();
                index += 1;
            }
            "--mode" | "--backend" | "--config-dir" | "--wallpaper-sha" | "--palette-sha" => {
                index += 1;
            }
            value if !value.starts_with('-') && wallpaper.is_none() => {
                wallpaper = Some(value.to_owned());
            }
            _ => {}
        }
        index += 1;
    }
    let request_id = request_id.unwrap_or_else(|| {
        format!(
            "{:x}",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_nanos()
        )
    });
    let wallpaper = wallpaper.unwrap_or_else(|| {
        config_home()
            .join("hypr/current_wallpaper")
            .display()
            .to_string()
    });
    let error_code = if failure.message.contains("Wallpaper") {
        "invalid_wallpaper"
    } else {
        "invalid_request"
    };
    let record = json!({
        "schema_version":1,
        "request_id":request_id,
        "status":"failed",
        "wallpaper":wallpaper,
        "palette_revision":Value::Null,
        "error_code":error_code
    });
    if let Ok(output) = serde_json::to_string(&record) {
        println!("{output}");
    }
}

fn run() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) == Some("preview") {
        let mut mode = None;
        let mut request_id = None;
        let mut wallpaper = None;
        let mut index = 1;
        while index < args.len() {
            match args[index].as_str() {
                "--mode" | "--request-id" => {
                    let value = args
                        .get(index + 1)
                        .ok_or_else(|| error("missing option value"))?
                        .clone();
                    if args[index] == "--mode" {
                        mode = Some(value);
                    } else {
                        request_id = Some(value);
                    }
                    index += 1;
                }
                value if !value.starts_with('-') && wallpaper.is_none() => {
                    wallpaper = Some(value.to_owned())
                }
                value => return Err(error(format!("unknown preview argument {value}"))),
            }
            index += 1;
        }
        let mode = mode.ok_or_else(|| error("--mode is required"))?;
        let request_id = request_id.ok_or_else(|| error("--request-id is required"))?;
        let wallpaper = wallpaper.ok_or_else(|| error("wallpaper is required"))?;
        let output = preview::preview(&config_home(), &wallpaper, &mode, &request_id)?;
        println!(
            "{}",
            serde_json::to_string(&output).map_err(|e| error(e.to_string()))?
        );
        return Ok(());
    }
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        println!(
            "usage: rice-theme preview --request-id ID --mode dark|light WALLPAPER\n       rice-theme [--apply-wallpaper|--wallpaper-changed|--theme-mode-changed] [--mode dark|light] [--json] [wallpaper]"
        );
        return Ok(());
    }
    if args.first().map(String::as_str) == Some("--derive-neutral") {
        let mut config_dir = None;
        let mut mode = None;
        let mut wallpaper_sha = None;
        let mut palette_sha = None;
        let mut index = 1;
        while index < args.len() {
            let value = args
                .get(index + 1)
                .ok_or_else(|| error("missing option value"))?;
            match args[index].as_str() {
                "--config-dir" => config_dir = Some(PathBuf::from(value)),
                "--mode" => mode = Some(value.clone()),
                "--wallpaper-sha" => wallpaper_sha = Some(value.clone()),
                "--palette-sha" => palette_sha = Some(value.clone()),
                option => return Err(error(format!("unknown option {option}"))),
            }
            index += 2;
        }
        let config_dir = config_dir.ok_or_else(|| error("--config-dir is required"))?;
        let mode = mode.ok_or_else(|| error("--mode is required"))?;
        let wallpaper_sha = wallpaper_sha.ok_or_else(|| error("--wallpaper-sha is required"))?;
        let palette_sha = palette_sha.ok_or_else(|| error("--palette-sha is required"))?;
        let mut input = String::new();
        std::io::stdin()
            .read_to_string(&mut input)
            .map_err(|e| error(e.to_string()))?;
        let palette: Value = serde_json::from_str(&input).map_err(|e| error(e.to_string()))?;
        let output =
            derive_neutral_tokens(&config_dir, &palette, &wallpaper_sha, &palette_sha, &mode)?;
        println!(
            "{}",
            serde_json::to_string(&output).map_err(|e| error(e.to_string()))?
        );
        return Ok(());
    }
    let mut apply = false;
    let mut wallpaper_changed = false;
    let mut mode_changed = false;
    let mut wallpaper = None;
    let mut request_id = None;
    let mut json_output = false;
    let mut mode = None;
    let mut index = 0;
    while index < args.len() {
        match args[index].as_str() {
            "--apply-wallpaper" => apply = true,
            "--wallpaper-changed" => wallpaper_changed = true,
            "--theme-mode-changed" => mode_changed = true,
            "--json" => json_output = true,
            "--request-id" | "--mode" => {
                let value = args
                    .get(index + 1)
                    .ok_or_else(|| error("missing option value"))?
                    .clone();
                if args[index] == "--request-id" {
                    request_id = Some(value);
                } else {
                    mode = Some(value);
                }
                index += 1;
            }
            "--backend" => index += 1,
            value if !value.starts_with('-') && wallpaper.is_none() => {
                wallpaper = Some(value.to_owned())
            }
            value => return Err(error(format!("unknown argument {value}"))),
        }
        index += 1;
    }
    if [apply, wallpaper_changed, mode_changed]
        .iter()
        .filter(|value| **value)
        .count()
        > 1
    {
        return Err(error("actions are mutually exclusive"));
    }
    if (json_output || request_id.is_some()) && !apply {
        return Err(error("request acknowledgment requires --apply-wallpaper"));
    }
    if let Some(id) = &request_id
        && (id.is_empty()
            || id.len() > 80
            || !id
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || byte == b'_' || byte == b'-'))
    {
        return Err(error(
            "Request identifier must contain 1–80 letters, digits, underscores or hyphens",
        ));
    }
    if let Some(mode) = &mode
        && !matches!(mode.as_str(), "dark" | "light")
    {
        return Err(error("mode must be dark or light"));
    }
    let config_dir = config_home();
    let state_dir = state_home();
    let runtime = runtime_dir();
    fs::create_dir_all(&runtime).map_err(|e| error(e.to_string()))?;
    let selected = if let Some(path) = wallpaper {
        let path = PathBuf::from(path)
            .canonicalize()
            .map_err(|e| error(format!("Wallpaper must be a regular image file: {e}")))?;
        if !path.is_file() {
            return Err(error("Wallpaper must be a regular image file"));
        }
        path
    } else {
        current_wallpaper(&config_dir)?
    };
    let revision = apply_transaction(
        &config_dir,
        &state_dir,
        &runtime,
        &selected,
        mode.as_deref(),
        apply,
        apply && !reduce_motion(&config_dir),
    );
    match revision {
        Ok(revision) => {
            if json_output {
                let record = json!({
                    "schema_version":1,
                    "request_id":request_id.unwrap_or_else(|| format!("{:x}", SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos())),
                    "status":"applied",
                    "wallpaper":selected,
                    "palette_revision":revision,
                    "error_code":Value::Null
                });
                println!(
                    "{}",
                    serde_json::to_string(&record).map_err(|e| error(e.to_string()))?
                );
            }
            Ok(())
        }
        Err(failure) => {
            if json_output {
                let (status, error_code, revision) = match &failure.transaction {
                    Some(meta) if meta.rolled_back => {
                        ("rolled_back", "apply_failed", meta.palette_revision.clone())
                    }
                    Some(meta) => (
                        "failed",
                        "rollback_incomplete",
                        meta.palette_revision.clone(),
                    ),
                    None => ("failed", "apply_failed", None),
                };
                let record = json!({
                    "schema_version":1,
                    "request_id":request_id.unwrap_or_else(|| format!("{:x}", SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos())),
                    "status":status,
                    "wallpaper":selected,
                    "palette_revision":revision,
                    "error_code":error_code
                });
                println!(
                    "{}",
                    serde_json::to_string(&record).map_err(|e| error(e.to_string()))?
                );
            }
            Err(failure)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn srgb_blend_uses_half_up_rounding() {
        assert_eq!(composite_rgb("#FFFFFF", "#000000", 0.5).unwrap(), "#808080");
    }

    #[test]
    fn snapshot_restores_changed_file() {
        let root = std::env::temp_dir().join(format!("rice-theme-test-{}", std::process::id()));
        let state = root.join("state");
        let file = root.join("theme.conf");
        fs::create_dir_all(&root).unwrap();
        fs::write(&file, b"before").unwrap();
        let snapshot = Snapshot::new(std::slice::from_ref(&file), &state).unwrap();
        snapshot.mark_pending().unwrap();
        fs::write(&file, b"after").unwrap();
        snapshot.restore().unwrap();
        assert_eq!(fs::read(&file).unwrap(), b"before");
        snapshot.finish().unwrap();
        let _ = fs::remove_dir_all(root);
    }
}
