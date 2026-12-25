//! Application discovery and ownership checks for login restoration.

use super::*;
use caseless::default_case_fold_str as fold;
use gio::prelude::*;
use regex::Regex;
use std::sync::LazyLock;

pub(super) fn is_terminal(name: &str) -> bool {
    matches!(name, "alacritty" | "foot")
}

const CHROMIUM: &[&str] = &[
    "brave",
    "brave-browser",
    "brave-origin",
    "chromium",
    "google-chrome",
    "vivaldi",
];
#[derive(Clone, Debug)]
pub(super) struct Owned {
    pub client: Value,
    pub slot: Option<usize>,
    pub siblings: Vec<String>,
}

#[derive(Clone, Debug)]
pub(super) struct Request {
    pub unit: String,
    pub name: String,
    pub slots: Vec<Option<usize>>,
    pub before: Vec<Value>,
}

pub(super) fn app_class(client: &Value) -> String {
    fold(
        client["initialClass"]
            .as_str()
            .filter(|s| !s.is_empty())
            .or_else(|| client["class"].as_str())
            .unwrap_or_default(),
    )
}

pub(super) fn identity(client: &Value) -> Result<(&str, &str, i64)> {
    let stable = client["stableId"].as_str().ok_or(CaptureError::Invalid)?;
    let address = client["address"].as_str().ok_or(CaptureError::Invalid)?;
    let pid = client["pid"].as_i64().ok_or(CaptureError::Invalid)?;
    let hex = |s: &str| {
        s.bytes()
            .all(|b| b.is_ascii_digit() || matches!(b, b'a'..=b'f'))
    };
    if pid <= 0
        || !hex(stable)
        || stable.trim_start_matches('0').is_empty()
        || !address
            .strip_prefix("0x")
            .is_some_and(|s| !s.is_empty() && !s.starts_with('0') && hex(s))
    {
        return Err(CaptureError::Invalid);
    }
    Ok((stable, address, pid))
}

pub(super) async fn clients() -> Result<Vec<Value>> {
    let rows = query("clients").await?;
    let rows = rows.as_array().ok_or(CaptureError::Invalid)?;
    let mut result = Vec::with_capacity(rows.len());
    let mut addresses = HashSet::new();
    let mut stable_ids = HashSet::new();
    for row in rows {
        if row["mapped"] == false {
            continue;
        }
        if row["mapped"] != true
            || row["initialClass"].as_str().is_none()
            || row["class"].as_str().is_none()
            || row["initialTitle"].as_str().is_none()
        {
            return Err(CaptureError::Invalid);
        }
        if row["pid"].as_i64().is_none_or(|pid| pid <= 0) {
            return Err(CaptureError::Invalid);
        }
        if app_class(row).is_empty() {
            continue;
        }
        let (stable, address, _) = identity(row)?;
        if !addresses.insert(address) || !stable_ids.insert(stable) {
            return Err(CaptureError::Invalid);
        }
        result.push(row.clone());
    }
    Ok(result)
}

pub(super) fn matches(windows: &[&SavedWindow], live: &[Value]) -> HashMap<usize, usize> {
    let mut available = (0..live.len()).collect::<HashSet<_>>();
    let mut found = HashMap::new();
    for exact in [true, false] {
        for (index, saved) in windows.iter().enumerate() {
            if found.contains_key(&index) {
                continue;
            }
            let candidates = available
                .iter()
                .copied()
                .filter(|candidate| {
                    let client = &live[*candidate];
                    app_class(client) == saved.app
                        && (!exact
                            || client["initialTitle"]
                                .as_str()
                                .is_some_and(|title| title_hash(title) == saved.title_hash))
                })
                .min_by_key(|&idx| {
                    (
                        live[idx]["workspace"]["address"].as_str()
                            != Some(
                                saved
                                    .workspace
                                    .strip_prefix("name:")
                                    .unwrap_or(&saved.workspace),
                            ),
                        live[idx]["address"].as_str(),
                    )
                });
            if let Some(candidate) = candidates {
                found.insert(index, candidate);
                available.remove(&candidate);
            }
        }
    }
    found
}

fn aliases(app: &gio::DesktopAppInfo) -> HashSet<String> {
    [
        fold(
            app.filename()
                .as_deref()
                .and_then(Path::file_stem)
                .and_then(|name| name.to_str())
                .unwrap_or_default(),
        ),
        fold(app.startup_wm_class().as_deref().unwrap_or_default()),
        fold(
            app.executable()
                .file_name()
                .and_then(|name| name.to_str())
                .unwrap_or_default(),
        ),
    ]
    .into_iter()
    .filter(|s| !s.is_empty())
    .collect()
}

pub(super) fn desktop_apps(needed: &HashSet<&str>) -> HashMap<String, gio::DesktopAppInfo> {
    let mut choices: HashMap<String, Vec<Option<gio::DesktopAppInfo>>> = HashMap::new();
    for info in gio::AppInfo::all() {
        let Ok(app) = info.downcast::<gio::DesktopAppInfo>() else {
            continue;
        };
        if app.is_hidden() {
            continue;
        }
        let mut keys = aliases(&app);
        keys.retain(|name| needed.contains(name.as_str()));
        let unique = keys.len() == 1;
        for key in keys {
            choices
                .entry(key)
                .or_default()
                .push(unique.then(|| app.clone()));
        }
    }
    choices
        .into_iter()
        .filter_map(|(key, apps)| {
            let mut valid = apps.into_iter().collect::<Option<Vec<_>>>()?;
            if valid.len() > 1 && key.matches('.').count() >= 2 {
                valid.retain(|app| {
                    app.id()
                        .is_some_and(|id| fold(&id) == format!("{key}.desktop"))
                });
            }
            if valid.len() != 1 {
                return None;
            }
            Some((key, valid.pop()?))
        })
        .collect()
}

pub(super) async fn autostart() -> Result<Option<HashSet<String>>> {
    let raw = command(&[
        "systemctl",
        "--user",
        "show",
        "xdg-desktop-autostart.target",
        "app-*@autostart.service",
        "-p",
        "Id",
        "-p",
        "ActiveState",
        "-p",
        "SourcePath",
        "-p",
        "Job",
    ])
    .await?;
    let mut automatic = HashSet::new();
    let mut ready = false;
    for service in raw.trim().split("\n\n") {
        let props = service
            .lines()
            .map(|line| line.split_once('=').ok_or(CaptureError::Invalid))
            .collect::<Result<HashMap<_, _>>>()?;
        let property = |key| {
            props
                .get(key)
                .copied()
                .ok_or(CaptureError::Command("KeyError"))
        };
        let state = property("ActiveState")?;
        if property("Id")? == "xdg-desktop-autostart.target" {
            ready = state == "active";
        } else if matches!(state, "active" | "activating") || !property("Job")?.is_empty() {
            let path = property("SourcePath")?;
            if path.contains('\0') {
                return Err(CaptureError::Invalid);
            }
            automatic.extend(aliases(
                &gio::DesktopAppInfo::from_filename(path).ok_or(CaptureError::Invalid)?,
            ));
        }
    }
    Ok(ready.then_some(automatic))
}

pub(super) fn executable_path(value: &str) -> Option<PathBuf> {
    if value.is_empty() || value.contains('\0') {
        return None;
    }
    gio::glib::find_program_in_path(value)
}

fn safe_directory(value: &str) -> bool {
    let path = Path::new(value);
    path.is_absolute()
        && value.chars().count() <= 1024
        && !value.contains(['$', '%'])
        && printable(value)
        && home().is_ok_and(|base| path.starts_with(base))
        && path.canonicalize().is_ok_and(|canonical| canonical == path)
        && path
            .metadata()
            .is_ok_and(|meta| meta.is_dir() && meta.uid() == getuid().as_raw())
}

pub(super) fn launch_plan(
    name: &str,
    app: &gio::DesktopAppInfo,
    cwd: &str,
    automatic: &HashSet<String>,
    existing: &HashSet<String>,
) -> Option<Vec<String>> {
    static DESKTOP: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^[a-zA-Z0-9_][a-zA-Z0-9.+_-]*\.desktop$").unwrap());
    static ASSIGNMENT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[A-Za-z_]\w*=").unwrap());
    static BLOCKED: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^(?:(?:ba|da|z|k|t?c|fi|a)?sh|nu|elvish|pwsh|python[\d.]*|node|perl|ruby|sudo|pkexec|systemctl|hyprctl|uwsm|env|xargs|nohup|systemd-run|xdg-open|tmux|busybox|lua[\d.]*)$").unwrap()
    });
    let id = app.id()?;
    let mut names = aliases(app);
    names.insert(name.into());
    if !names.is_disjoint(automatic) || !DESKTOP.is_match(&id) || app.boolean("Terminal") {
        return None;
    }
    let exe = app.executable();
    let exe = exe.to_str()?;
    let executable = executable_path(exe)?;
    let tokens = gio::glib::shell_parse_argv(app.commandline()?).ok()?;
    let tokens = tokens
        .iter()
        .map(|token| token.to_str())
        .collect::<Option<Vec<_>>>()?;
    let (&mut_program, args) = tokens.split_first()?;
    let mut program = mut_program;
    if Path::new(program).file_name()? == "env" {
        program = args.iter().copied().find(|arg| !ASSIGNMENT.is_match(arg))?;
        if program.is_empty() || program.starts_with('-') {
            return None;
        }
    }
    if BLOCKED.is_match(Path::new(program).file_name()?.to_str()?)
        || args.iter().any(|arg| {
            matches!(
                *arg,
                "-c" | "-e" | "--command" | "--execute" | "--eval" | "--command-line"
            )
        })
    {
        return None;
    }
    let terminal = is_terminal(name);
    if names.iter().any(|alias| is_terminal(alias)) {
        let absolute = format!("/usr/bin/{name}");
        if !terminal
            || names.len() != 1
            || fold(&id) != format!("{name}.desktop")
            || (exe != name && exe != absolute)
            || executable.to_str()? != absolute
            || tokens != [exe]
            || app.boolean("DBusActivatable")
        {
            return None;
        }
    } else if !names.is_disjoint(existing) {
        return None;
    }
    let mut argv = ["uwsm", "app", "-t", "service", "--"]
        .map(String::from)
        .to_vec();
    if CHROMIUM.contains(&Path::new(exe).file_name()?.to_str()?)
        && (tokens == [exe] || tokens == [exe, "%U"] || tokens == [exe, "%u"])
    {
        argv.extend([exe.into(), "--restore-last-session".into()]);
    } else {
        argv.push(if terminal {
            executable.to_str()?.into()
        } else {
            id.to_string()
        });
    }
    if terminal && safe_directory(cwd) {
        argv.extend(["--working-directory".into(), cwd.into()]);
    }
    Some(argv)
}

pub(super) async fn start_service(argv: &[String]) -> Result<String> {
    let mut random = [0u8; 12];
    File::open("/dev/urandom")?.read_exact(&mut random)?;
    let suffix = random
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect::<String>();
    let unit = format!("app-rice-restore@{suffix}.service");
    let mut args = argv.iter().map(String::as_str).collect::<Vec<_>>();
    args.splice(4..4, ["-u", &unit]);
    command(&args).await?;
    Ok(unit)
}

fn browser_child(client: &Value, parent: i64) -> bool {
    client["xwayland"] == false
        && client["pid"].as_i64().is_some_and(|pid| {
            read_text(Path::new(&format!("/proc/{pid}/stat")), 4096).is_ok_and(|line| {
                line.rsplit_once(") ")
                    .and_then(|(_, tail)| tail.split_whitespace().nth(1)?.parse::<i64>().ok())
                    == Some(parent)
            })
        })
}

pub(super) async fn service_windows(
    requests: Vec<Request>,
    windows: &[SavedWindow],
    events: &mut Events,
    deadline: Instant,
) -> Result<Vec<Owned>> {
    let mut pending = requests
        .into_iter()
        .map(|request| (request, None))
        .collect::<Vec<_>>();
    let mut result = Vec::new();
    let started = Instant::now();
    while !pending.is_empty() && Instant::now() < deadline && enabled() {
        let live = clients().await?;
        if events.wait(Instant::now(), false).await? {
            continue;
        }
        let mut retry = false;
        let mut index = 0;
        while index < pending.len() && Instant::now() < deadline {
            let (request, pinned_pid) = &mut pending[index];
            let response = command(&[
                "systemctl",
                "--user",
                "show",
                &request.unit,
                "-p",
                "MainPID",
                "--value",
            ])
            .await;
            let pid = match response {
                Ok(raw) => raw
                    .trim()
                    .parse::<i64>()
                    .map_err(|_| CaptureError::Invalid)?,
                Err(CaptureError::Command("CalledProcessError")) => {
                    pending.remove(index);
                    continue;
                }
                Err(error) => return Err(error),
            };
            if pid == 0 && pinned_pid.is_none() && started.elapsed() < Duration::from_secs(2) {
                retry = true;
                index += 1;
                continue;
            }
            if pid <= 0
                || pid != *pinned_pid.get_or_insert(pid)
                || request
                    .before
                    .iter()
                    .any(|w| w["pid"].as_i64() == Some(pid))
            {
                pending.remove(index);
                continue;
            }
            let mut created = live
                .iter()
                .filter(|w| {
                    w["pid"].as_i64() == Some(pid)
                        || (CHROMIUM.contains(&request.name.as_str())
                            && app_class(w) == request.name
                            && browser_child(w, pid))
                })
                .collect::<Vec<_>>();
            if created.len() < request.slots.len() {
                index += 1;
                continue;
            }
            let (request, _) = pending.remove(index);
            if created.len() != request.slots.len()
                || created.iter().any(|w| {
                    w["pid"] != created[0]["pid"]
                        || w["xwayland"].as_bool().is_none()
                        || fold(w["initialClass"].as_str().unwrap_or_default()) != request.name
                        || fold(w["class"].as_str().unwrap_or_default()) != request.name
                        || w["monitor"].as_i64().is_none()
                        || w["workspace"]["address"].as_str().is_none_or(str::is_empty)
                        || request.before.iter().any(|old| {
                            old["address"] == w["address"] || old["stableId"] == w["stableId"]
                        })
                })
            {
                continue;
            }
            if created.iter().any(|w| w["xwayland"] == true) {
                if is_terminal(&request.name) || query("version").await?["version"] != "0.57.2" {
                    continue;
                }
                let cgroup = read_text(Path::new(&format!("/proc/{pid}/cgroup")), 4096)?;
                let suffix = format!("/{}", request.unit);
                if !cgroup
                    .lines()
                    .any(|line| line.starts_with("0::/") && line.ends_with(&suffix))
                {
                    continue;
                }
            }
            if request.slots.len() > 1 {
                let titles: HashMap<_, _> = created
                    .iter()
                    .copied()
                    .map(|w| {
                        (
                            title_hash(w["initialTitle"].as_str().unwrap_or_default()),
                            w,
                        )
                    })
                    .collect();
                if titles.len() != request.slots.len() {
                    continue;
                }
                let Some(ordered) = request
                    .slots
                    .iter()
                    .map(|slot| {
                        let w = windows.get((*slot)?)?;
                        titles.get(&w.title_hash).copied()
                    })
                    .collect::<Option<Vec<_>>>()
                else {
                    continue;
                };
                created = ordered;
            }
            let siblings = if created.len() > 1 {
                created
                    .iter()
                    .map(|w| Ok(identity(w)?.0.to_owned()))
                    .collect::<Result<Vec<_>>>()?
            } else {
                Vec::new()
            };
            result.extend(
                created
                    .into_iter()
                    .zip(request.slots)
                    .map(|(w, slot)| Owned {
                        client: w.clone(),
                        slot,
                        siblings: siblings.clone(),
                    }),
            );
        }
        if !pending.is_empty() {
            let until = if retry {
                deadline.min(Instant::now() + Duration::from_millis(250))
            } else {
                deadline
            };
            if !events.wait(until, false).await? && !retry {
                break;
            }
        }
    }
    Ok(result)
}
