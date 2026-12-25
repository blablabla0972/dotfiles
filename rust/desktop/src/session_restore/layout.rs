use super::*;
use std::fmt::Write as _;
use std::time::{Duration, Instant};

#[derive(Debug, PartialEq, Eq)]
struct Cut {
    left: usize,
    right: usize,
    side: char,
    span: i64,
}

fn split_plan(rows: &[&SavedWindow]) -> Vec<Cut> {
    fn bounds(rects: &[[i64; 4]], ids: &[usize], axis: usize) -> (i64, i64) {
        ids.iter().fold((i64::MAX, i64::MIN), |(lo, hi), &id| {
            (lo.min(rects[id][axis]), hi.max(rects[id][axis + 2]))
        })
    }

    fn divide(rects: &[[i64; 4]], ids: &[usize]) -> Option<(usize, Vec<Cut>)> {
        if let [id] = ids {
            return Some((*id, Vec::new()));
        }
        for (axis, side) in [(0, 'r'), (1, 'd')] {
            let mut ordered = ids.to_vec();
            ordered.sort_by_key(|&id| rects[id][axis]);
            for cut in 1..ids.len() {
                let (first, second) = ordered.split_at(cut);
                let (start, end) = bounds(rects, first, axis);
                if end > rects[second[0]][axis]
                    || bounds(rects, first, 1 - axis) != bounds(rects, second, 1 - axis)
                {
                    continue;
                }
                if let (Some((left, first_cuts)), Some((right, second_cuts))) =
                    (divide(rects, first), divide(rects, second))
                {
                    let mut cuts = vec![Cut {
                        left,
                        right,
                        side,
                        span: end - start,
                    }];
                    cuts.extend(first_cuts);
                    cuts.extend(second_cuts);
                    return Some((left, cuts));
                }
            }
        }
        None
    }

    if !(2..=16).contains(&rows.len()) {
        return Vec::new();
    }
    let rects = rows
        .iter()
        .map(|w| [w.x, w.y, w.x + w.width, w.y + w.height])
        .collect::<Vec<_>>();
    let ids = (0..rows.len()).collect::<Vec<_>>();
    divide(&rects, &ids).map_or_else(Vec::new, |(_, cuts)| cuts)
}

fn workspace_label(saved: &SavedWindow) -> &str {
    saved
        .workspace
        .strip_prefix("name:")
        .unwrap_or(&saved.workspace)
}

fn lua_string(value: &str) -> String {
    let mut result = String::from("\"");
    for ch in value.chars() {
        match ch {
            '\\' => result.push_str("\\\\"),
            '"' => result.push_str("\\\""),
            '\0'..='\x1f' | '\x7f' => write!(result, "\\{:03}", u32::from(ch)).unwrap(),
            ch => result.push(ch),
        }
    }
    result.push('"');
    result
}

pub(super) async fn placement(saved: &SavedWindow, owned: &Owned) -> Result<()> {
    let client = &owned.client;
    let origin = client["workspace"]["address"]
        .as_str()
        .ok_or(CaptureError::Invalid)?;
    let label = workspace_label(saved);
    if origin == label && !(saved.floating || saved.pinned || client["floating"] == true) {
        return Ok(());
    }
    let (stable, address, pid) = identity(client)?;
    let xwayland = client["xwayland"].as_bool().ok_or(CaptureError::Invalid)?;
    let monitor = client["monitor"].as_i64().ok_or(CaptureError::Invalid)?;
    let siblings = owned
        .siblings
        .iter()
        .map(|id| format!("[{}]=true", lua_string(id)))
        .collect::<Vec<_>>()
        .join(",");
    let code = format!(
        "local address, selector, xwayland, pid, stable, app, output_id, origin = {}, {}, {xwayland}, {pid}, {}, {}, {monitor}, {}\n\
         local siblings, special, output, label = {{{siblings}}}, {}, {}, {}\n\
         local floating, fullscreen, pinned, saved_x, saved_y, saved_width, saved_height = {}, {}, {}, {}, {}, {}, {}\n{PLACEMENT}",
        lua_string(&format!("address:{address}")),
        lua_string(&saved.workspace),
        lua_string(stable),
        lua_string(&saved.app),
        lua_string(origin),
        saved.workspace.starts_with("special"),
        lua_string(&saved.monitor),
        lua_string(label),
        saved.floating,
        saved.fullscreen,
        saved.pinned,
        saved.x,
        saved.y,
        saved.width,
        saved.height,
    );
    if command(&["hyprctl", "eval", &code]).await?.trim() != "ok" {
        return Err(CaptureError::Invalid);
    }
    Ok(())
}

fn layout_scripts(
    windows: &[SavedWindow],
    rows: &[usize],
    cuts: &[Cut],
    owned: &[Owned],
) -> Option<(String, String)> {
    let label = workspace_label(&windows[rows[0]]);
    let mut by_app = HashMap::<&str, Vec<usize>>::new();
    for &row in rows {
        by_app.entry(&windows[row].app).or_default().push(row);
    }
    let mut paired = HashMap::new();
    for (app, app_rows) in by_app {
        let candidates = owned
            .iter()
            .filter(|w| {
                w.client["workspace"]["address"] == label
                    && app_class(&w.client) == app
                    && w.slot.is_some_and(|slot| rows.contains(&slot))
            })
            .collect::<Vec<_>>();
        if candidates.len() != app_rows.len() {
            return None;
        }
        let exact = app_rows
            .iter()
            .map(|&row| {
                candidates
                    .iter()
                    .copied()
                    .find(|candidate| candidate.slot == Some(row))
            })
            .collect::<Option<Vec<_>>>();
        let clients = if let Some(exact) = exact {
            exact
        } else {
            if app_rows.len() > 1
                && (!matches!(app, "alacritty" | "foot")
                    || app_rows
                        .iter()
                        .any(|&row| windows[row].title_hash != windows[app_rows[0]].title_hash)
                    || candidates
                        .iter()
                        .any(|w| w.client["initialTitle"] != candidates[0].client["initialTitle"]))
            {
                return None;
            }
            candidates
        };
        paired.extend(app_rows.into_iter().zip(clients));
    }
    let items = rows
        .iter()
        .map(|row| {
            let w = &windows[*row];
            let client = &paired[row].client;
            let (stable, address, pid) = identity(client).ok()?;
            Some(format!(
                "{{{}, {}, {pid}, {}, {}, {}, {}, {}, {}}}",
                lua_string(&format!("address:{address}")),
                lua_string(stable),
                lua_string(&w.app),
                w.x,
                w.y,
                w.width,
                w.height,
                client["xwayland"].as_bool()?,
            ))
        })
        .collect::<Option<Vec<_>>>()?
        .join(",");
    let steps = cuts
        .iter()
        .map(|c| {
            format!(
                "{{{},{},\"{}\",{}}}",
                c.left + 1,
                c.right + 1,
                c.side,
                c.span
            )
        })
        .collect::<Vec<_>>()
        .join(",");
    let ignored = owned
        .iter()
        .filter_map(|w| {
            w.slot
                .filter(|slot| !rows.contains(slot) && windows[*slot].label() == label)
        })
        .filter_map(|slot| identity(&owned.iter().find(|w| w.slot == Some(slot))?.client).ok())
        .map(|(stable, _, _)| format!("[{}]=true", lua_string(stable)))
        .collect::<Vec<_>>()
        .join(",");
    let probe = format!(
        "local plan, cuts = {{{items}}}, {{{steps}}}\nlocal ignored = {{{ignored}}}\nlocal label, output = {}, {}\n{TILE_CHECK}",
        lua_string(label),
        lua_string(&windows[rows[0]].monitor),
    );
    Some((
        format!("{probe}{DWINDLE}"),
        format!("{probe}return \"mismatch\""),
    ))
}

async fn restore_view(
    windows: &[SavedWindow],
    launched: &[Owned],
    focus: bool,
    apply_fullscreen: bool,
) -> Result<bool> {
    let mut plan = Vec::new();
    for owned in launched {
        let Some(saved) = owned.slot.and_then(|slot| windows.get(slot)) else {
            continue;
        };
        let (stable, address, pid) = identity(&owned.client)?;
        let xwayland = owned.client["xwayland"]
            .as_bool()
            .ok_or(CaptureError::Invalid)?;
        plan.push(format!(
            "[{}]={{{},{pid},{},{},{},{},{},{},{xwayland}}}",
            lua_string(stable),
            lua_string(&format!("address:{address}")),
            lua_string(workspace_label(saved)),
            lua_string(&saved.monitor),
            saved.fullscreen,
            saved.fullscreen_client,
            saved.active && focus,
            lua_string(&saved.app),
        ));
    }
    let code = format!(
        "local plan={{{}}}\nlocal apply_fullscreen={apply_fullscreen}\n{VIEW}",
        plan.join(",")
    );
    Ok(command(&["hyprctl", "repl", &code]).await?.trim() == "view")
}

pub(super) async fn restore_layouts(
    windows: &[SavedWindow],
    launched: &[Owned],
    events: &mut Events,
    mut deadline: Instant,
    report: &mut Report,
    focus: bool,
) -> Result<()> {
    let mut workspace_rows = HashMap::<&str, Vec<usize>>::new();
    for (row, window) in windows.iter().enumerate() {
        workspace_rows
            .entry(&window.workspace)
            .or_default()
            .push(row);
    }
    let layouts = workspace_rows
        .into_iter()
        .filter_map(|(ws, rows)| {
            let tiled = rows
                .iter()
                .copied()
                .filter(|&row| {
                    let w = &windows[row];
                    !w.floating && !w.pinned && w.fullscreen == 0 && w.fullscreen_client == 0
                })
                .collect::<Vec<_>>();
            if ws.starts_with("special")
                || tiled.len() < 2
                || tiled
                    .iter()
                    .any(|&row| windows[row].monitor != windows[tiled[0]].monitor)
            {
                return None;
            }
            let cuts = split_plan(&tiled.iter().map(|&row| &windows[row]).collect::<Vec<_>>());
            (!cuts.is_empty()).then_some((tiled, cuts))
        })
        .collect::<Vec<_>>();
    let view = launched
        .iter()
        .filter_map(|w| w.slot.and_then(|slot| windows.get(slot)))
        .any(|w| w.fullscreen != 0 || w.fullscreen_client != 0 || (focus && w.active));
    if layouts.is_empty() && !view {
        return report.record("no-layout");
    }
    if launched.is_empty() {
        return report.record("unowned");
    }
    if Instant::now() >= deadline || !enabled() {
        return report.record("expired");
    }

    // Pause the layout budget while locked. Recheck compositor identities after unlock.
    let start = Instant::now();
    let unlock_by = start + Duration::from_secs(60);
    loop {
        if Instant::now() >= unlock_by || !enabled() {
            return report.record("locked");
        }
        match query("locked").await?["locked"].as_bool() {
            Some(false) => break,
            Some(true) => {
                events
                    .wait(
                        unlock_by.min(Instant::now() + Duration::from_secs(1)),
                        false,
                    )
                    .await?;
            }
            None => return report.record("unknown-lock"),
        }
    }
    deadline += start.elapsed();
    if view
        && !layouts.is_empty()
        && Instant::now() < deadline
        && enabled()
        && !restore_view(windows, launched, focus, false).await?
    {
        report.record("guard-view")?;
    }
    if layouts.is_empty() {
        if view
            && Instant::now() < deadline
            && enabled()
            && !restore_view(windows, launched, focus, true).await?
        {
            report.record("guard-view")?;
        }
        return report.record("no-layout");
    }

    let live = clients().await?;
    let verified = launched
        .iter()
        .filter_map(|original| {
            let original_client = &original.client;
            let original_identity = identity(original_client).ok()?;
            let window = live.iter().find(|w| {
                identity(w).is_ok_and(|value| value == original_identity)
                    && app_class(w) == app_class(original_client)
                    && w["xwayland"] == original_client["xwayland"]
            })?;
            Some(Owned {
                client: window.clone(),
                slot: original.slot,
                siblings: Vec::new(),
            })
        })
        .collect::<Vec<_>>();
    let mut pending = HashMap::new();
    for (rows, cuts) in layouts {
        let saved = &windows[rows[0]];
        let label = workspace_label(saved);
        if live
            .iter()
            .filter(|w| {
                w["workspace"]["address"] == label
                    && w["floating"] != true
                    && w["fullscreen"] == 0
                    && w["fullscreenClient"] == 0
            })
            .count()
            != rows.len()
        {
            report.record("membership")?;
            continue;
        }
        if let Some(scripts) = layout_scripts(windows, &rows, &cuts, &verified) {
            pending.insert((saved.monitor.clone(), label.to_owned()), (scripts, false));
        } else {
            report.record("unowned")?;
        }
    }
    let poll = Duration::from_millis(500);
    while !pending.is_empty() && Instant::now() < deadline && enabled() {
        let active = query("activewindow").await?;
        if active.as_object().is_none_or(|window| window.is_empty()) {
            events
                .wait(deadline.min(Instant::now() + poll), false)
                .await?;
            continue;
        }
        let monitors = query("monitors").await?;
        if events.wait(Instant::now(), false).await? {
            continue;
        }
        let key = monitors
            .as_array()
            .ok_or(CaptureError::Invalid)?
            .iter()
            .find_map(|m| {
                (m["focused"] == true
                    && m["disabled"] == false
                    && m["mirrorOf"] == "none"
                    && m["specialWorkspace"]["address"] == "")
                    .then(|| {
                        Some((
                            m["name"].as_str()?.to_owned(),
                            m["activeWorkspace"]["address"].as_str()?.to_owned(),
                        ))
                    })?
            });
        let Some((key, ((apply, check), deferred))) = key
            .as_ref()
            .filter(|key| {
                active["workspace"]["address"] == key.1.as_str()
                    && identity(&active).ok().is_some_and(|active| {
                        verified
                            .iter()
                            .any(|w| identity(&w.client).is_ok_and(|value| value == active))
                    })
            })
            .and_then(|key| pending.get_mut(key).map(|plan| (key, plan)))
        else {
            if !events.wait(deadline, false).await? {
                break;
            }
            continue;
        };
        if Instant::now() >= deadline || !enabled() {
            break;
        }
        if *deferred && query("locked").await?["locked"] != false {
            return report.record("locked");
        }
        let reply = command(&["hyprctl", "repl", apply]).await?;
        let result = reply.trim();
        if matches!(result, "wait-area" | "wait-focus") {
            if !*deferred {
                report.record(result)?;
                *deferred = true;
            }
            events
                .wait(deadline.min(Instant::now() + poll), false)
                .await?;
            continue;
        }
        match result {
            "applied" => {
                let settle = Duration::from_millis(350);
                if Instant::now() + settle >= deadline {
                    report.record("unverified")?;
                } else {
                    tokio::time::sleep(settle).await;
                    let outcome = command(&["hyprctl", "repl", check]).await?;
                    report.record(match outcome.trim() {
                        "matched" => "verified",
                        "mismatch" => "mismatch",
                        _ => "unverified",
                    })?;
                }
            }
            "matched" | "guard-focus" | "guard-window" | "guard-workspace" | "guard-options" => {
                report.record(result)?;
            }
            _ => report.record("unknown-reply")?,
        }
        pending.remove(key);
    }
    if !pending.is_empty() {
        report.record("expired")?;
    }
    if view
        && Instant::now() < deadline
        && enabled()
        && !restore_view(windows, launched, focus, true).await?
    {
        report.record("guard-view")?;
    }
    Ok(())
}

const PLACEMENT: &str = r#"
local d, run = hl.dsp, hl.dispatch
local w, dest = hl.get_window(address), hl.get_workspace(selector)
if w and w.mapped and (not not w.xwayland) == xwayland and not w.group and not w.pinned
    and w.pid == pid and w.stable_id == stable
    and w.initial_class:lower() == app and w.class:lower() == app
    and w.monitor and w.monitor.id == output_id
    and w.workspace and w.workspace.addressable_name == origin then
    for _, other in ipairs(hl.get_windows()) do
        if other.pid == w.pid and other.stable_id ~= w.stable_id and not siblings[other.stable_id] then return end
    end
    if not dest then
        if (special and #hl.get_monitors() ~= 1) or not w.monitor.enabled
            or w.monitor.is_mirror then return end
        local target = hl.get_monitor(output)
        if not target or not target.enabled or target.is_mirror or not target.active_workspace
            or target.active_workspace.has_fullscreen or target.active_special_workspace then return end
        if not run(d.window.move({window=w, workspace=selector, follow=false})).ok then return end
        dest = w.workspace
        -- New workspaces inherit the focused monitor even with follow=false.
        -- Relocate only the workspace just created for this one owned window.
        if not special and dest and not dest.special and not dest.active
            and dest.addressable_name == label and dest.monitor
            and dest.monitor.name ~= output and not dest.has_fullscreen
            and dest.monitor.active_workspace and dest.monitor.active_workspace.id ~= dest.id then
            local members = hl.get_workspace_windows(dest)
            if #members ~= 1 or members[1].stable_id ~= w.stable_id then return end
            if not run(d.workspace.move({workspace=dest, monitor=target})).ok then return end
        end
    end
    if not dest or dest.addressable_name ~= label or not dest.monitor or not dest.monitor.enabled
        or dest.monitor.name ~= output or dest.monitor.is_mirror or dest.has_fullscreen then return end
    if w.workspace.addressable_name ~= dest.addressable_name then
        run(d.window.move({window=w, workspace=dest, follow=false}))
    end
    if not w.workspace or w.workspace.addressable_name ~= dest.addressable_name
        or not w.monitor or w.monitor.name ~= output then return end
    run(d.window.float({window=w, action=(floating and "enable" or "disable")}))
    if floating and fullscreen == 0 then
        local m = dest.monitor
        local width, height = m.width / m.scale, m.height / m.scale
        if m.transform % 2 == 1 then width, height = height, width end
        run(d.window.resize({window=w, x=math.min(saved_width, width), y=math.min(saved_height, height), relative=false}))
        local s = w.size
        local r = m.reserved or {left=0,top=0,right=0,bottom=0}
        local x = math.max(r.left, math.min(saved_x, width - r.right - s.x))
        local y = math.max(r.top, math.min(saved_y, height - r.bottom - s.y))
        run(d.window.move({window=w, x=m.x + x, y=m.y + y, relative=false}))
    end
    if pinned then run(d.window.pin({window=w, action="enable"})) end
end
"#;

const TILE_CHECK: &str = r#"
local ws, m, pivot = hl.get_active_workspace(), hl.get_active_monitor(), hl.get_active_window()
local ignored_count = 0
for _ in pairs(ignored) do ignored_count = ignored_count + 1 end
if not ws or not m or m.name ~= output or m.active_special_workspace
    or not m.enabled or m.is_mirror or ws.addressable_name ~= label or ws.special
    or ws.tiled_layout ~= "dwindle" or ws.has_fullscreen
    or ws.windows ~= #plan + ignored_count then return "guard-workspace" end
local tiles, original, active, owners = {}, {}, nil, {}
local function same(w, p)
    return w and w.mapped and not w.hidden and not w.group and not w.pinned and w.xwayland == p[9]
        and w.stable_id == p[2] and w.pid == p[3] and w.initial_class:lower() == p[4]
        and w.class:lower() == p[4] and w.workspace and w.workspace.addressable_name == label
        and w.monitor and w.monitor.name == output
end
local function box(w)
    local at, size = w.at, w.size
    return at.x - m.x, at.y - m.y, size.x, size.y
end
local function fits(w,p)
    local x,y,width,height = box(w)
    return math.abs(x-p[5]) <= 1 and math.abs(y-p[6]) <= 1
        and math.abs(width-p[7]) <= 1 and math.abs(height-p[8]) <= 1
end
local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
local sx, sy, ex, ey = x1, y1, x2, y2
local correct = true
for i, p in ipairs(plan) do
    local w = hl.get_window(p[1])
    if not same(w, p) or w.floating or w.fullscreen ~= 0 or w.fullscreen_client ~= 0 then return "guard-window" end
    owners[w.pid] = owners[w.pid] or {}
    owners[w.pid][p[2]] = true
    if pivot and w.stable_id == pivot.stable_id then active = i end
    tiles[i], original[i] = w, w
    local x,y,width,height = box(w)
    x1,y1,x2,y2 = math.min(x1,x),math.min(y1,y),math.max(x2,x+width),math.max(y2,y+height)
    sx,sy,ex,ey = math.min(sx,p[5]),math.min(sy,p[6]),math.max(ex,p[5]+p[7]),math.max(ey,p[6]+p[8])
    correct = correct and fits(w,p)
end
local tiled_count = 0
for _,w in ipairs(hl.get_windows()) do
    if w.mapped and w.workspace and w.workspace.addressable_name == label
        and not w.hidden and not w.group and not w.pinned and not w.floating
        and not ignored[w.stable_id] then tiled_count = tiled_count + 1 end
    if w.mapped and (owners[w.pid] or (w.workspace and w.workspace.addressable_name == label))
        and not (owners[w.pid] and owners[w.pid][w.stable_id]) and not ignored[w.stable_id] then return "guard-window" end
end
if tiled_count ~= #plan then return "guard-workspace" end
if correct then return "matched" end
"#;

const DWINDLE: &str = r#"
-- Only these two replies allow another attempt. No dispatcher has run yet.
if not pivot then return "wait-focus" end
if not active then return "guard-focus" end
if x1 ~= sx or y1 ~= sy or x2 ~= ex or y2 ~= ey then return "wait-area" end
local function option(key, expected)
    local value = hl.get_config("dwindle." .. key)
    return value == expected or value == (expected and 1 or 0)
end
if not option("use_active_for_splits", true) or not option("preserve_split", true)
    or not option("smart_resizing", true) or not option("permanent_direction_override", false) then return "guard-options" end

local d = hl.dsp
local function run(action)
    assert(hl.dispatch(action).ok)
end
local function swap(a,b)
    if a == b then return end
    run(d.window.swap({window=tiles[a], target=tiles[b]}))
    tiles[a], tiles[b] = tiles[b], tiles[a]
end
-- If only the occupants changed, keep the existing split tree.
local slots = {}
for i,p in ipairs(plan) do
    for _,w in ipairs(tiles) do
        if fits(w,p) then slots[i] = w; break end
    end
    if not slots[i] then slots = nil; break end
end
local pending = false
local function rebuild()
    -- Keep the focused window tiled. Each insertion splits its slot.
    for i,w in ipairs(tiles) do
        if i ~= active then run(d.window.float({window=w,action="enable"})) end
    end
    local slot = cuts[1][1]
    tiles[active], tiles[slot] = tiles[slot], tiles[active]
    for _,cut in ipairs(cuts) do
        local a,b,side,span = table.unpack(cut)
        assert(hl.get_active_window().stable_id == pivot.stable_id and ws.active and not m.active_special_workspace)
        swap(slot, a)
        slot = a
        pending = true
        run(d.layout("preselect " .. side))
        run(d.window.float({window=tiles[b],action="disable"}))
        assert(not tiles[b].floating)
        pending = false
        local dx = side == "r" and span - pivot.size.x or 0
        local dy = side == "d" and span - pivot.size.y or 0
        if dx ~= 0 or dy ~= 0 then run(d.window.resize({window=pivot,x=dx,y=dy,relative=true})) end
    end
end
local ok = pcall(function()
    if slots then tiles = slots else rebuild() end
    for i,w in ipairs(original) do
        for j,t in ipairs(tiles) do
            if w.stable_id == t.stable_id then swap(i,j); break end
        end
    end
    for i,w in ipairs(original) do assert(not w.floating and fits(w,plan[i])) end
end)
if not ok then
    if pending and ws.active then hl.dispatch(d.layout("preselect none")) end
    for i,w in ipairs(original) do
        if same(w,plan[i]) and w.floating then hl.dispatch(d.window.float({window=w,action="disable"})) end
    end
    error("dwindle restore interrupted")
end
return "applied"
"#;

const VIEW: &str = r#"
local touched, blocked, current = {}, {}, hl.get_active_window()
local safe = current and plan[current.stable_id] ~= nil
for _,w in ipairs(hl.get_windows()) do
    if w.mapped and w.workspace then
        local p = plan[w.stable_id]
        local label = w.workspace.addressable_name
        if p and w.pid == p[2] and hl.get_window(p[1]) == w and label == p[3]
            and w.initial_class:lower() == p[8] and w.class:lower() == p[8] and w.xwayland == p[9]
            and w.monitor and w.monitor.name == p[4] and not w.group and not w.hidden then
            touched[w.stable_id] = w
        else
            blocked[label] = true
            safe = false
        end
    end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if not w or blocked[p[3]] then return "guard-view" end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if not apply_fullscreen and (p[5] ~= 0 or p[6] ~= 0) then
        if w.fullscreen ~= 0 or w.fullscreen_client ~= 0 then
            if not hl.dispatch(hl.dsp.window.fullscreen_state({window=w,action="set",internal=0,client=0})).ok then
                return "guard-view"
            end
        end
        if not w.floating and not hl.dispatch(hl.dsp.window.float({window=w,action="enable"})).ok then
            return "guard-view"
        end
    elseif apply_fullscreen and (p[5] ~= 0 or p[6] ~= 0) and not w.workspace.has_fullscreen and not w.pinned then
        if w.floating and not hl.dispatch(hl.dsp.window.float({window=w,action="disable"})).ok then
            return "guard-view"
        end
        if not hl.dispatch(hl.dsp.window.fullscreen_state({window=w,action="set",internal=p[5],client=p[6]})).ok then
            return "guard-view"
        end
    end
end
for id,p in pairs(plan) do
    local w = touched[id]
    if apply_fullscreen and safe and p[7] and not w.active and not current.workspace.special
        and not w.workspace.special and not w.monitor.active_special_workspace
        and (not w.workspace.has_fullscreen or w.fullscreen ~= 0) then
        if not hl.dispatch(hl.dsp.focus({window=w})).ok then return "guard-view" end
    end
end
return "view"
"#;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nested_splits_and_ownership_use_saved_slots() {
        let windows =
            [(50, 50, 50, 50), (0, 0, 50, 100), (50, 0, 50, 50)].map(|(x, y, width, height)| {
                SavedWindow {
                    app: "foot".into(),
                    title_hash: (y + x) as u32,
                    workspace: "name:work".into(),
                    monitor: "DP-1".into(),
                    x,
                    y,
                    width,
                    height,
                    floating: false,
                    pinned: false,
                    fullscreen: 0,
                    fullscreen_client: 0,
                    cwd: String::new(),
                    active: false,
                    screen: None,
                }
            });
        let cuts = split_plan(&windows.iter().collect::<Vec<_>>());
        assert_eq!(
            cuts,
            [
                Cut {
                    left: 1,
                    right: 2,
                    side: 'r',
                    span: 50
                },
                Cut {
                    left: 2,
                    right: 0,
                    side: 'd',
                    span: 50
                },
            ]
        );
        let launched = [2, 1, 0].map(|slot| Owned {
            client: serde_json::json!({
                "address": format!("0x{}", slot + 1),
                "stableId": format!("0000000{}", slot + 1),
                "pid": slot + 10,
                "xwayland": false,
                "initialClass": "foot",
                "class": "foot",
                "initialTitle": format!("title {slot}"),
                "workspace": {"address": "work"},
            }),
            slot: Some(slot),
            siblings: Vec::new(),
        });
        let (apply, readback) = layout_scripts(&windows, &[0, 1, 2], &cuts, &launched).unwrap();
        assert!(apply.contains(r#""address:0x1", "00000001", 10, "foot", 50, 50, 50, 50"#));
        assert!(apply.contains(r#"{{2,3,"r",50},{3,1,"d",50}}"#));
        assert!(!readback.contains("hl.dispatch"));
        assert!(layout_scripts(&windows, &[0, 1, 2], &cuts, &launched[..2]).is_none());
    }
}
