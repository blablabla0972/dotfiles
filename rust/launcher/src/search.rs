use super::*;
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;

fn row(p: &Path, kind: &str, ex: &[PathBuf]) -> Option<Value> {
    let path = allowed(p, ex, true)?;
    let m = path.metadata().ok()?;
    let folder = m.is_dir();
    if (!folder && !m.is_file())
        || (kind == "folders" && !folder)
        || (matches!(kind, "recent" | "files") && folder)
    {
        return None;
    }
    let label = if folder {
        "folders"
    } else if kind == "recent" {
        "recent"
    } else {
        "files"
    };
    let checked = path.metadata().ok()?;
    if identity(&checked) != identity(&m) {
        return None;
    }
    Some(json!({
        "kind":label,"path":path.to_str()?,"originPath":(path!=p).then_some(p.to_str()?),
        "identity":identity(&m),"name":p.file_name().unwrap_or(OsStr::new("/")).to_str()?,
        "comment":p.parent().unwrap_or(p).to_str()?,"directory":folder,
        "editor":editor(p,&m),"fileVersion":version(&checked)
    }))
}

fn roots(ex: &[PathBuf]) -> Vec<PathBuf> {
    let mut dirs: Vec<_> = [
        "Documents",
        "Download",
        "Downloads",
        "Desktop",
        "Projects",
        "Pictures",
        "Music",
        "Videos",
        "Public",
        "Templates",
    ]
    .iter()
    .map(|d| HOME.join(d))
    .collect();
    let config = env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| HOME.join(".config"))
        .join("user-dirs.dirs");
    if let Ok(text) = fs::read_to_string(config) {
        static DIR: LazyLock<Regex> = LazyLock::new(|| {
            Regex::new(r#"(?m)^XDG_\w+_DIR="([^"\n]+)"$"#).expect("XDG directory")
        });
        for m in DIR.captures_iter(&text.chars().take(16384).collect::<String>()) {
            dirs.push(m[1].replace("$HOME", &HOME.to_string_lossy()).into());
        }
    }
    let mut found = vec![];
    for dir in dirs {
        if let Some(p) = allowed(&dir, ex, true)
            && p != *HOME
            && p.is_dir()
            && !found.contains(&p)
        {
            found.push(p)
        }
    }
    found
}

fn paths(
    cmd: &mut Command,
    ms: u64,
    kind: &str,
    ex: &[PathBuf],
    eligible: impl Fn(&Path) -> bool,
) -> io::Result<Vec<Value>> {
    let mut rest = Vec::new();
    let mut rows = Vec::<Value>::new();
    let mut count = 0;
    let status = worker::pump(cmd, ms, |chunk| {
        for raw in chunk.split_inclusive(|b| *b == 0) {
            rest.extend_from_slice(raw);
            if !rest.ends_with(&[0]) {
                return rest.len() <= 65536;
            }
            rest.pop();
            let p = Path::new(OsStr::from_bytes(&rest));
            if !rest.is_empty()
                && eligible(p)
                && let Some(r) = row(p, kind, ex)
            {
                if let Some(old) = rows.iter_mut().find(|old| old["path"] == r["path"]) {
                    *old = r
                } else {
                    rows.push(r)
                }
                count += 1;
                if count == 100 {
                    return false;
                }
            }
            rest.clear();
        }
        true
    });
    if let Err(e) = status
        && !matches!(
            e.kind(),
            io::ErrorKind::TimedOut | io::ErrorKind::FileTooLarge
        )
    {
        return Err(e);
    }
    Ok(rows)
}

fn files(
    q: &str,
    terms: &[&str],
    kind: &str,
    ex: &[PathBuf],
    explicit: bool,
) -> io::Result<Vec<Value>> {
    let mut rows = vec![];
    let len = q.chars().count();
    if terms.is_empty() || len > 160 {
        return Ok(rows);
    }
    let dirs = roots(ex);
    if terms.iter().all(|x| x.chars().count() >= 3)
        && glib::find_program_in_path("plocate").is_some()
    {
        let mut cmd = Command::new("plocate");
        cmd.args(["-i", "-0", "--"]);
        let prefix = HOME
            .ancestors()
            .find(|p| dirs.iter().all(|d| d.starts_with(p)))
            .unwrap_or(Path::new("/"));
        if prefix != Path::new("/") && !prefix.to_string_lossy().contains(['*', '?', '[', '\\']) {
            cmd.arg(prefix.join("*"));
        }
        rows = paths(cmd.args(terms), 250, kind, ex, |p| {
            p.parent() == Some(&*HOME) || dirs.iter().any(|d| p.starts_with(d))
        })?;
    }
    if (explicit || len >= 3) && glib::find_program_in_path("fd").is_some() {
        let anchor = terms
            .iter()
            .rev()
            .max_by_key(|s| s.chars().count())
            .copied()
            .unwrap_or_default();
        let pattern = text::fd_pattern(anchor);
        let home_match = fs::read_dir(&*HOME)
            .map(|list| {
                list.enumerate().any(|(i, ent)| {
                    i == 256
                        || ent
                            .map(|e| {
                                !e.file_name().as_bytes().starts_with(b".")
                                    && norm(&e.path().to_string_lossy()).contains(anchor)
                            })
                            .unwrap_or(true)
                })
            })
            .unwrap_or(true);
        for (scope, depth) in [
            (&dirs[..], if explicit { "7" } else { "4" }),
            (std::slice::from_ref(&*HOME), "1"),
        ] {
            if scope.is_empty() || (depth == "1" && !home_match) {
                continue;
            }
            let mut cmd = Command::new("fd");
            cmd.args([
                "-i",
                "-0",
                "-j",
                "4",
                "--exclude",
                "node_modules",
                "--exclude",
                "vendor",
                "--exclude",
                "target",
            ]);
            if kind != "documents" {
                cmd.args(["-t", if kind == "folders" { "d" } else { "f" }]);
            }
            if q.contains(['/', ' ']) {
                cmd.arg("--full-path");
            }
            let mut live = paths(
                cmd.args(["--max-depth", depth, "--", &pattern]).args(scope),
                450,
                kind,
                ex,
                |p| {
                    let n = norm(&p.to_string_lossy());
                    terms.iter().all(|t| n.contains(t))
                },
            )?;
            for old in rows {
                if let Some(new) = live.iter_mut().find(|new| new["path"] == old["path"]) {
                    *new = old
                } else {
                    live.push(old)
                }
            }
            rows = live;
        }
    }
    rows.truncate(100);
    Ok(rows)
}

fn navigate(q: &str, ex: &[PathBuf]) -> Vec<Value> {
    let p = HOME.join(expand(q));
    if allowed(&p, ex, false).is_none() {
        return vec![];
    }
    let mut rows: Vec<_> = row(&p, "path", ex).into_iter().collect();
    let skip = rows.first().map(|v| v["path"].clone());
    let dir = if q.ends_with('/') {
        &p
    } else {
        p.parent().unwrap_or(&p)
    };
    let needle = if q.ends_with('/') {
        String::new()
    } else {
        norm(&p.file_name().unwrap_or_default().to_string_lossy())
    };
    if let Some(dir) = allowed(dir, ex, true)
        && let Ok(entries) = fs::read_dir(dir)
    {
        for child in entries.take(3000).flatten() {
            if norm(&child.file_name().to_string_lossy()).starts_with(&needle)
                && let Some(v) = row(&child.path(), "path", ex)
                && skip.as_ref() != Some(&v["path"])
            {
                rows.push(v);
                if rows.len() == 72 {
                    break;
                }
            }
        }
    }
    rows
}

fn recent(terms: &[&str], ex: &[PathBuf]) -> io::Result<Vec<Value>> {
    let path = env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| HOME.join(".local/share"))
        .join("recently-used.xbel");
    let mut rows = vec![];
    let f = match OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(&path)
    {
        Ok(f) => f,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(rows),
        Err(e) => return Err(e),
    };
    let m = f.metadata()?;
    if !m.is_file() || m.len() > 2_000_000 {
        return Ok(rows);
    }
    let mut xml = String::new();
    f.take(2_000_001).read_to_string(&mut xml)?;
    if xml.len() > 2_000_000 {
        return Ok(rows);
    }
    let doc = roxmltree::Document::parse(&xml).map_err(io::Error::other)?;
    let mut bookmarks: Vec<_> = doc
        .root_element()
        .children()
        .filter(|n| n.has_tag_name("bookmark"))
        .collect();
    bookmarks.sort_by_key(|n| {
        std::cmp::Reverse(
            n.attribute("visited")
                .or_else(|| n.attribute("modified"))
                .unwrap_or(""),
        )
    });
    for node in bookmarks {
        if node.descendants().any(|n| {
            n.has_tag_name((
                "http://www.freedesktop.org/standards/desktop-bookmarks",
                "private",
            ))
        }) {
            continue;
        }
        let uri = node
            .attribute("href")
            .unwrap_or_default()
            .split(['?', '#'])
            .next()
            .unwrap_or_default();
        if let Ok((path, host)) = glib::filename_from_uri(uri)
            && host
                .as_deref()
                .is_none_or(|s| s == "localhost" || s.is_empty())
        {
            let name = norm(&path.to_string_lossy());
            if terms.iter().all(|t| name.contains(t))
                && let Some(item) = row(&path, "recent", ex)
                && !rows.iter().any(|r: &Value| r["path"] == item["path"])
            {
                rows.push(item);
                if rows.len() == 90 {
                    break;
                }
            }
        }
    }
    Ok(rows)
}

fn listed(kind: &str, term: &str) -> io::Result<Vec<Value>> {
    let process = kind == "process";
    let mut cmd = Command::new(if process { "ps" } else { "pacman" });
    if process {
        // SAFETY: getuid takes no arguments and has no error result.
        // SAFETY: getuid has no pointer arguments and cannot violate memory safety.
        let uid = unsafe { libc::getuid() };
        cmd.args(["-u", &uid.to_string(), "-o", "pid=,comm="]);
    } else {
        cmd.arg("-Q");
    }
    let (data, _) = worker::capture(&mut cmd, 700, usize::MAX)?;
    Ok(String::from_utf8_lossy(&data).lines().filter_map(|line|{
        let (key,detail)=if process {let (pid,name)=line.trim().split_once(char::is_whitespace)?;(pid,name.trim_start())}else{line.split_once(' ')?};
        let name=if process{detail}else{key};
        if key.is_empty()||detail.is_empty()||!(norm(name).contains(term)||(process&&key.contains(term))){return None}
        Some(json!({"kind":kind,"key":key,"name":name,"comment":if process{format!("PID {key}")}else{detail.into()}}))
    }).take(80).collect())
}

pub fn search(r: &Value, ex: &[PathBuf]) -> Value {
    let query = match r.get("query") {
        None => String::new(),
        Some(Value::String(s)) => s.chars().take(256).collect(),
        _ => return unavailable(),
    };
    let term = norm(&query);
    let terms: Vec<_> = term.split_whitespace().collect();
    let mut rows = vec![];
    let mut errors = vec![];
    if r.get("sources")
        .is_some_and(|v| !v.is_array() && !v.is_string() && !v.is_object())
    {
        return unavailable();
    }
    for kind in r["sources"].as_array().into_iter().flatten() {
        if worker::cancelled() {
            break;
        }
        if kind.is_object() || kind.is_array() {
            return unavailable();
        }
        let Some(k) = kind.as_str() else { continue };
        let result = match k {
            "files" | "folders" | "documents" => {
                files(&query, &terms, k, ex, truth(&r["explicit"]))
            }
            "path" => Ok(navigate(&query, ex)),
            "recent" => recent(&terms, ex),
            "process" | "packages" => listed(k, &term),
            _ => continue,
        };
        match result {
            Ok(items) => rows.extend(items),
            Err(_) => errors.push(k),
        }
    }
    json!({"rows":rows,"errors":errors})
}
