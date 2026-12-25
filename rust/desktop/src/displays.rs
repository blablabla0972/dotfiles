use crate::settings_store as store;
use serde_json::{Value, json};
use std::ffi::OsStr;
use std::fs::File;
use std::io::{self, BufRead, Read};
use std::process::Stdio;
use std::sync::LazyLock;
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio::process::Command;
use tokio::time::{Instant, sleep, timeout};

const OVERRIDES: &str = "hypr-overrides.lua";
const PENDING: &str = "display-preview.json";
const PREVIEW_SECONDS: f64 = 15.0;
const LIMIT: usize = store::LIMIT;
const SCALES: [f64; 9] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5, 3.0];

#[derive(Clone, Copy, Debug)]
enum Error {
    Invalid(&'static str),
    Conflict,
}
type Result<T> = std::result::Result<T, Error>;
impl From<store::Issue> for Error {
    fn from(e: store::Issue) -> Self {
        match e {
            store::Issue::Conflict => Self::Conflict,
            store::Issue::Invalid(s) => Self::Invalid(s),
        }
    }
}

#[derive(Clone, Debug)]
struct Rule {
    name: String,
    mode: String,
    x: i64,
    y: i64,
    scale: f64,
    transform: i64,
}

fn invalid<T>(s: &'static str) -> Result<T> {
    Err(Error::Invalid(s))
}
fn strv(v: Option<&Value>) -> Option<&str> {
    v.and_then(Value::as_str)
}
fn number(v: Option<&Value>) -> Option<f64> {
    v.and_then(Value::as_f64)
}
fn clock() -> f64 {
    let time = rustix::time::clock_gettime(rustix::time::ClockId::Boottime);
    time.tv_sec as f64 + time.tv_nsec as f64 / 1_000_000_000.0
}

fn valid_name(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 64
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}
fn valid_session(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 160
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}
const MODE: &str = r"[0-9]{2,5}x[0-9]{2,5}@[0-9]{1,4}(?:\.[0-9]{1,6})?Hz";

fn parse_mode(mode: &str) -> Option<(i64, i64, f64)> {
    static PATTERN: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(&format!(r"\A{MODE}\z")).expect("valid mode pattern"));
    if !PATTERN.is_match(mode) {
        return None;
    }
    let (size, rate) = mode.strip_suffix("Hz")?.split_once('@')?;
    let (width, height) = size.split_once('x')?;
    Some((
        width.parse().ok()?,
        height.parse().ok()?,
        rate.parse().ok()?,
    ))
}

fn rule(v: &Value) -> Result<Rule> {
    let r = Rule {
        name: strv(v.get("name"))
            .ok_or(Error::Invalid("invalid_rule"))?
            .to_owned(),
        mode: strv(v.get("mode"))
            .ok_or(Error::Invalid("invalid_rule"))?
            .to_owned(),
        x: v.get("x")
            .and_then(Value::as_i64)
            .ok_or(Error::Invalid("invalid_rule"))?,
        y: v.get("y")
            .and_then(Value::as_i64)
            .ok_or(Error::Invalid("invalid_rule"))?,
        scale: number(v.get("scale")).ok_or(Error::Invalid("invalid_rule"))?,
        transform: v
            .get("transform")
            .and_then(Value::as_i64)
            .ok_or(Error::Invalid("invalid_rule"))?,
    };
    if !valid_name(&r.name)
        || parse_mode(&r.mode).is_none()
        || !r.scale.is_finite()
        || !(0.25..=5.0).contains(&r.scale)
        || r.x.unsigned_abs() > 999_999
        || r.y.unsigned_abs() > 999_999
        || !(0..=7).contains(&r.transform)
    {
        return invalid("invalid_rule");
    }
    Ok(r)
}

fn lua_rule(v: &Value) -> Result<String> {
    let r = rule(v)?;
    Ok(format!(
        "hl.monitor({{output=\"{}\",mode=\"{}\",position=\"{}x{}\",scale={:.6},transform={}}})",
        r.name, r.mode, r.x, r.y, r.scale, r.transform
    ))
}

async fn command(args: &[&str]) -> Result<String> {
    let unavailable = Error::Invalid("compositor_unavailable");
    let mut child = Command::new(args[0])
        .args(&args[1..])
        .kill_on_drop(true)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| unavailable)?;
    timeout(Duration::from_secs(3), async {
        let mut output = Vec::new();
        child
            .stdout
            .take()
            .ok_or(unavailable)?
            .take(LIMIT as u64 + 1)
            .read_to_end(&mut output)
            .await
            .map_err(|_| unavailable)?;
        if output.len() > LIMIT {
            return invalid("invalid_inventory");
        }
        if !child.wait().await.map_err(|_| unavailable)?.success() {
            return Err(unavailable);
        }
        String::from_utf8(output)
            .map(|s| s.trim().to_owned())
            .map_err(|_| unavailable)
    })
    .await
    .map_err(|_| unavailable)?
}

async fn inventory() -> Result<Vec<Value>> {
    let data = store::parse(command(&["hyprctl", "-j", "monitors"]).await?.as_bytes())?;
    let a = data.as_array().ok_or(Error::Invalid("invalid_inventory"))?;
    let mut names = std::collections::HashSet::new();
    for x in a {
        let n = strv(x.get("name")).ok_or(Error::Invalid("invalid_inventory"))?;
        if !valid_name(n) || !names.insert(n.to_owned()) {
            return invalid("invalid_inventory");
        }
    }
    Ok(a.clone())
}
async fn config_errors() -> Result<String> {
    command(&["hyprctl", "configerrors"]).await
}
fn session() -> Result<String> {
    let s = std::env::var("HYPRLAND_INSTANCE_SIGNATURE")
        .map_err(|_| Error::Invalid("session_unavailable"))?;
    if !valid_session(&s) {
        invalid("session_unavailable")
    } else {
        Ok(s)
    }
}
async fn hook_exists() -> bool {
    command(&[
        "hyprctl",
        "eval",
        "assert(package.loaded[\"config.rice-settings-outputs\"], \"missing display hook\")",
    ])
    .await
    .is_ok_and(|reply| reply == "ok")
        && command(&["systemctl", "--version"]).await.is_ok()
        && command(&["systemd-run", "--version"]).await.is_ok()
}
async fn reload_config() -> Result<()> {
    if command(&["hyprctl", "-r", "reload"]).await? != "ok" {
        invalid("recovery_unconfirmed")
    } else {
        Ok(())
    }
}

fn identity(v: &Value) -> Value {
    Value::Array(
        ["name", "make", "model", "serial"]
            .iter()
            .map(|k| v.get(*k).cloned().unwrap_or(Value::Null))
            .collect(),
    )
}
fn topology(outputs: &[Value]) -> Vec<Value> {
    let mut a = outputs.to_vec();
    a.sort_by_key(|v| strv(v.get("name")).unwrap_or("").to_owned());
    a.iter().map(identity).collect()
}
fn output_for<'a>(outputs: &'a [Value], name: &str) -> Option<&'a Value> {
    outputs.iter().find(|x| strv(x.get("name")) == Some(name))
}
fn matches_mode(output: &Value, r: &Rule) -> bool {
    let Some((w, h, rate)) = parse_mode(&r.mode) else {
        return false;
    };
    output.get("width").and_then(Value::as_i64) == Some(w)
        && output.get("height").and_then(Value::as_i64) == Some(h)
        && output
            .get("refreshRate")
            .and_then(Value::as_f64)
            .is_some_and(|x| (x - rate).abs() < 0.08)
        && output
            .get("scale")
            .and_then(Value::as_f64)
            .is_some_and(|x| (x - r.scale).abs() < 0.006)
}
fn matches(output: &Value, r: &Rule) -> bool {
    matches_mode(output, r)
        && output.get("x").and_then(Value::as_i64) == Some(r.x)
        && output.get("y").and_then(Value::as_i64) == Some(r.y)
        && output.get("transform").and_then(Value::as_i64) == Some(r.transform)
}
fn compatible(o: &Value) -> bool {
    !o.get("disabled").and_then(Value::as_bool).unwrap_or(false)
        && o.get("dpmsStatus").and_then(Value::as_bool) == Some(true)
        && strv(o.get("mirrorOf")).unwrap_or("none") == "none"
        && !o.get("vrr").and_then(Value::as_bool).unwrap_or(false)
        && strv(o.get("currentFormat")).unwrap_or("XRGB8888") == "XRGB8888"
        && strv(o.get("colorManagementPreset")).unwrap_or("srgb") == "srgb"
        && number(o.get("sdrBrightness")).unwrap_or(1.0) == 1.0
        && number(o.get("sdrSaturation")).unwrap_or(1.0) == 1.0
}
fn rules_for(o: &Value, request: &Value) -> Result<(Value, Value)> {
    if !compatible(o) {
        return invalid("output_profile_unsupported");
    }
    let modes = o
        .get("availableModes")
        .and_then(Value::as_array)
        .ok_or(Error::Invalid("invalid_inventory"))?;
    let mode = strv(request.get("mode")).ok_or(Error::Invalid("invalid_mode"))?;
    let scale = number(request.get("scale")).ok_or(Error::Invalid("invalid_mode"))?;
    let (width, height, _) = parse_mode(mode).ok_or(Error::Invalid("invalid_mode"))?;
    if !modes.iter().any(|item| item.as_str() == Some(mode))
        || !SCALES.contains(&scale)
        || [width, height].iter().any(|axis| {
            let logical = *axis as f64 / scale;
            (logical - logical.round()).abs() >= 0.001
        })
    {
        return invalid("invalid_mode");
    }
    let base = |m: String| json!({"name":o.get("name"),"mode":m,"x":o.get("x"),"y":o.get("y"),"scale":o.get("scale"),"transform":o.get("transform")});
    let old = modes
        .iter()
        .filter_map(Value::as_str)
        .find_map(|m| {
            let v = base(m.to_owned());
            rule(&v).ok().filter(|r| matches(o, r)).map(|_| v)
        })
        .ok_or(Error::Invalid("current_mode_unverified"))?;
    let new = json!({"name":o.get("name"),"mode":mode,"x":o.get("x"),"y":o.get("y"),"scale":scale,"transform":o.get("transform")});
    rule(&new)?;
    if matches(o, &rule(&new)?) {
        return invalid("already_active");
    };
    Ok((old, new))
}
fn revision(m: &store::Member) -> String {
    m.revision()
}
fn bytes_for(map: &std::collections::BTreeMap<String, Value>) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    for v in map.values() {
        out.extend_from_slice(lua_rule(v)?.as_bytes());
        out.push(b'\n');
    }
    Ok(out)
}
fn parse_rules(raw: &store::Member) -> Result<std::collections::BTreeMap<String, Value>> {
    let Some(bytes) = raw.bytes()? else {
        return Ok(Default::default());
    };
    let s = std::str::from_utf8(bytes).map_err(|_| Error::Invalid("invalid_overrides"))?;
    let mut out = std::collections::BTreeMap::new();
    for line in s.lines() {
        let v = parse_lua_rule(line).ok_or(Error::Invalid("invalid_overrides"))?;
        let n = strv(v.get("name")).unwrap().to_owned();
        if out.insert(n, v).is_some() {
            return invalid("invalid_overrides");
        }
    }
    Ok(out)
}
fn parse_lua_rule(line: &str) -> Option<Value> {
    static PATTERN: LazyLock<regex::Regex> = LazyLock::new(|| {
        regex::Regex::new(&format!(
            r#"\Ahl\.monitor\(\{{output="([A-Za-z0-9_-]{{1,64}})",mode="({MODE})",position="(-?[0-9]{{1,6}})x(-?[0-9]{{1,6}})",scale=([0-9](?:\.[0-9]{{1,6}})?),transform=([0-7])\}}\)\z"#
        )).expect("valid display rule pattern")
    });
    let row = PATTERN.captures(line)?;
    let value = json!({
        "name": &row[1], "mode": &row[2], "x": row[3].parse::<i64>().ok()?,
        "y": row[4].parse::<i64>().ok()?, "scale": row[5].parse::<f64>().ok()?,
        "transform": row[6].parse::<i64>().ok()?,
    });
    rule(&value).ok()?;
    Some(value)
}

async fn apply_rule(v: &Value) -> Result<()> {
    if command(&["hyprctl", "-r", "eval", &lua_rule(v)?]).await? != "ok" {
        invalid("mode_rejected")
    } else {
        Ok(())
    }
}
async fn verify_rule(v: &Value, id: &Value, require_position: bool) -> Result<bool> {
    let until = Instant::now() + Duration::from_millis(2800);
    let r = rule(v)?;
    while Instant::now() < until {
        let outputs = inventory().await?;
        if let Some(output) = output_for(&outputs, &r.name)
            && identity(output) == *id
            && (if require_position {
                matches(output, &r)
            } else {
                matches_mode(output, &r)
            })
            && config_errors().await?.is_empty()
        {
            return Ok(true);
        }
        sleep(Duration::from_millis(130)).await
    }
    Ok(false)
}
fn pending_status(data: &Value) -> Value {
    json!({"status":"preview","token":data["token"],"name":data["new"]["name"],"seconds":(number(data.get("until")).unwrap_or(0.0)-clock()).max(0.0).ceil() as i64})
}
fn read_pending(dir: &File) -> Result<Option<(Vec<u8>, Value)>> {
    let m = store::read(Some(dir), OsStr::new(PENDING), true, false)?;
    let Some(bytes) = m.bytes()?.map(ToOwned::to_owned) else {
        return Ok(None);
    };
    let d = store::parse(&bytes)?;
    let valid = strv(d.get("token")).is_some_and(|token| hex_token(token, 24))
        && strv(d.get("session")).is_some_and(valid_session)
        && d.get("topology").is_some_and(Value::is_array)
        && d.get("targetIdentity").is_some_and(Value::is_array)
        && number(d.get("until")).is_some_and(f64::is_finite)
        && lua_rule(&d["old"]).is_ok()
        && lua_rule(&d["new"]).is_ok()
        && ["originalRevision", "committedRevision"]
            .iter()
            .all(|k| strv(d.get(*k)).is_some_and(|s| s == "missing" || hex_token(s, 64)));
    if !valid {
        return invalid("invalid_journal");
    }
    Ok(Some((bytes, d)))
}
fn hex_token(value: &str, length: usize) -> bool {
    value.len() == length
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || matches!(byte, b'a'..=b'f'))
}

fn clear_pending(dir: &File, raw: &[u8]) -> Result<()> {
    let m = store::read(Some(dir), OsStr::new(PENDING), true, false)?;
    if m.bytes()?.map(|x| x != raw).unwrap_or(true) {
        return Err(Error::Conflict);
    }
    rustix::fs::unlinkat(dir, PENDING, rustix::fs::AtFlags::empty())
        .map_err(|_| Error::Invalid("unsafe_file"))?;
    dir.sync_all().map_err(|_| Error::Invalid("unsafe_file"))?;
    Ok(())
}
async fn arm_guard(token: &str) -> Result<()> {
    let unavailable = Error::Invalid("guard_unavailable");
    let executable = std::env::current_exe().map_err(|_| unavailable)?;
    let signature = session()?;
    let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_default();
    let base = crate::config().map_err(|_| unavailable)?;
    let mut command = Command::new("systemd-run");
    command
        .args([
            "--user",
            "--quiet",
            "--collect",
            &format!("--unit=rice-display-{token}"),
            "--on-active=1s",
            "--timer-property=AccuracySec=100ms",
            "--property=RuntimeMaxSec=45s",
        ])
        .arg(format!("--setenv=XDG_CONFIG_HOME={}", base.display()))
        .arg(format!("--setenv=HYPRLAND_INSTANCE_SIGNATURE={signature}"))
        .arg(format!("--setenv=XDG_RUNTIME_DIR={runtime}"))
        .arg(executable)
        .args(["displays", "watch", token])
        .env(
            "XDG_RUNTIME_DIR",
            format!("/run/user/{}", rustix::process::getuid().as_raw()),
        )
        .kill_on_drop(true)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let status = timeout(Duration::from_secs(3), command.status())
        .await
        .map_err(|_| unavailable)?
        .map_err(|_| unavailable)?;
    status.success().then_some(()).ok_or(unavailable)
}

async fn begin(dir: &File, request: &Value, outputs: &[Value]) -> Result<Value> {
    if !hook_exists().await || !config_errors().await?.is_empty() {
        return invalid("display_hook_unavailable");
    }
    let name = request["name"]
        .as_str()
        .ok_or(Error::Invalid("output_unavailable"))?;
    let output = output_for(outputs, name).ok_or(Error::Invalid("output_unavailable"))?;
    let (old, new) = rules_for(output, request)?;
    let original = store::read(Some(dir), OsStr::new(OVERRIDES), true, false)?;
    let mut rules = parse_rules(&original)?;
    rules.insert(name.to_owned(), new.clone());
    let committed = sha256(&bytes_for(&rules)?);
    if original.revision() == committed {
        return invalid("already_saved");
    }
    let mut bytes = [0; 12];
    File::open("/dev/urandom")
        .and_then(|mut file| file.read_exact(&mut bytes))
        .map_err(|_| Error::Invalid("display_state_unavailable"))?;
    let token: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
    let data = json!({
        "token": &token, "session": session()?, "until": clock() + PREVIEW_SECONDS,
        "topology": topology(outputs), "targetIdentity": identity(output), "old": old, "new": new,
        "originalRevision": original.revision(), "committedRevision": committed,
    });
    let raw = store::encode(&data);
    store::write(
        dir,
        OsStr::new(PENDING),
        &raw,
        &store::Member::Missing,
        true,
    )?;
    if let Err(error) = arm_guard(&token).await {
        clear_pending(dir, &raw)?;
        return Err(error);
    }
    let applied = async {
        apply_rule(&data["new"]).await?;
        if !verify_rule(&data["new"], &data["targetIdentity"], true).await? {
            return invalid("mode_unconfirmed");
        }
        Ok(())
    }
    .await;
    if let Err(error) = applied {
        revert(dir, &raw, &data, &inventory().await?, true).await?;
        return Err(error);
    }
    Ok(pending_status(&data))
}

fn sha256(data: &[u8]) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(data)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
async fn revert(
    dir: &File,
    raw: &[u8],
    data: &Value,
    outputs: &[Value],
    force: bool,
) -> Result<Value> {
    let committed = store::read(Some(dir), OsStr::new(OVERRIDES), true, false)?;
    if committed.revision() == data["committedRevision"] {
        clear_pending(dir, raw)?;
        return Ok(json!({"status": "kept"}));
    }
    if session()? != data["session"] {
        clear_pending(dir, raw)?;
        return Ok(json!({"status": "reverted"}));
    }
    let old = rule(&data["old"])?;
    let same = Value::Array(topology(outputs)) == data["topology"];
    let refreshed = if same {
        None
    } else {
        reload_config().await?;
        if !config_errors().await?.is_empty() {
            return invalid("recovery_unconfirmed");
        }
        Some(inventory().await?)
    };
    let predicate = if same { matches } else { matches_mode };
    if let Some(output) = output_for(refreshed.as_deref().unwrap_or(outputs), &old.name)
        && identity(output) == data["targetIdentity"]
    {
        if force || predicate(output, &rule(&data["new"])?) || (same && matches(output, &old)) {
            let mut restored = data["old"].clone();
            if !same {
                for key in ["x", "y", "transform"] {
                    restored[key] = output[key].clone();
                }
            }
            apply_rule(&restored).await?;
            if !verify_rule(&restored, &data["targetIdentity"], same).await? {
                return invalid("recovery_unconfirmed");
            }
        } else if !predicate(output, &old) {
            return invalid("external_display_change");
        }
    }
    clear_pending(dir, raw)?;
    Ok(json!({"status": "reverted"}))
}

async fn execute(action: &str, request: &Value) -> Result<Value> {
    if !matches!(
        action,
        "available" | "status" | "preview" | "keep" | "revert" | "recover"
    ) || !request.is_object()
    {
        return invalid("invalid_request");
    }
    if action == "available" {
        return Ok(if hook_exists().await {
            json!({"status":"available","scales":SCALES})
        } else {
            json!({"status":"unavailable"})
        });
    }
    let Some(dir) = store::open_store(action == "preview")? else {
        return Ok(json!({"status": "idle"}));
    };
    let _guard = store::lock(&dir, ".display.lock")?;
    let pending = read_pending(&dir)?;
    let Some((raw, data)) = pending else {
        if action == "preview" {
            return begin(&dir, request, &inventory().await?).await;
        }
        return Ok(json!({"status":"idle"}));
    };
    if action == "preview" {
        return invalid("preview_in_progress");
    }
    if matches!(action, "keep" | "revert") && strv(request.get("token")) != strv(data.get("token"))
    {
        return invalid("invalid_token");
    }
    if action == "status"
        && !request["token"].is_null()
        && strv(request.get("token")) != strv(data.get("token"))
    {
        return Ok(json!({"status":"idle"}));
    }
    let outputs = inventory().await?;
    let expired = clock() >= number(data.get("until")).unwrap_or(0.0)
        || Value::Array(topology(&outputs)) != data["topology"]
        || session()? != strv(data.get("session")).unwrap_or("");
    if matches!(action, "revert" | "recover") || expired {
        return revert(&dir, &raw, &data, &outputs, action == "recover").await;
    }
    let target = output_for(&outputs, strv(data["new"].get("name")).unwrap_or(""));
    let new_rule = rule(&data["new"])?;
    if action == "status" {
        if target.is_none_or(|o| !matches(o, &new_rule)) {
            return revert(&dir, &raw, &data, &outputs, false).await;
        }
        return Ok(pending_status(&data));
    }
    if target.is_none_or(|o| !matches(o, &new_rule)) || !config_errors().await?.is_empty() {
        return revert(&dir, &raw, &data, &outputs, false).await;
    }
    let original = store::read(Some(&dir), OsStr::new(OVERRIDES), true, false)?;
    if revision(&original) != strv(data.get("originalRevision")).unwrap_or("") {
        revert(&dir, &raw, &data, &outputs, false).await?;
        return Err(Error::Conflict);
    }
    let mut rules = parse_rules(&original)?;
    rules.insert(
        strv(data["new"].get("name")).unwrap().to_owned(),
        data["new"].clone(),
    );
    let bytes = bytes_for(&rules)?;
    store::write(
        &dir,
        OsStr::new(OVERRIDES),
        &bytes,
        &original,
        matches!(original, store::Member::Missing),
    )?;
    clear_pending(&dir, &raw)?;
    Ok(json!({"status":"kept"}))
}

fn status_line(error: Error) -> Value {
    let reason = match error {
        Error::Conflict => "overrides_changed",
        Error::Invalid("unsafe_file") => "display_state_unavailable",
        Error::Invalid(reason) => reason,
    };
    json!({"status": "error", "reason": reason})
}

async fn watch(token: &str) -> Result<()> {
    let until = clock() + PREVIEW_SECONDS + 10.0;
    while clock() < until {
        match execute("status", &json!({"token": token})).await {
            Ok(value) if value["status"] != "preview" => return Ok(()),
            Ok(_) | Err(Error::Invalid("busy" | "compositor_unavailable")) => {}
            Err(error) => return Err(error),
        }
        sleep(Duration::from_millis(380)).await;
    }
    invalid("recovery_unconfirmed")
}

fn request() -> Result<Value> {
    let mut line = Vec::new();
    io::stdin()
        .lock()
        .take(LIMIT as u64 + 1)
        .read_until(b'\n', &mut line)
        .map_err(|_| Error::Invalid("display_state_unavailable"))?;
    Ok(store::parse(&line)?)
}

pub async fn run(args: &[String]) -> anyhow::Result<()> {
    let action = args.first().map(String::as_str).unwrap_or("");
    let result = match args {
        [action, token] if action == "watch" && hex_token(token, 24) => match watch(token).await {
            Ok(()) => return Ok(()),
            Err(error) => Err(error),
        },
        [action, token] if action == "cancel" && hex_token(token, 24) => {
            execute("revert", &json!({"token": token})).await
        }
        [action] if matches!(action.as_str(), "available" | "recover") => {
            execute(action, &json!({})).await
        }
        [action] if matches!(action.as_str(), "preview" | "keep" | "revert" | "status") => {
            match request() {
                Ok(data) => execute(action, &data).await,
                Err(error) => Err(error),
            }
        }
        _ => invalid("invalid_request"),
    };
    println!("{}", result.unwrap_or_else(status_line));
    if action == "watch" {
        std::process::exit(1);
    }
    Ok(())
}
