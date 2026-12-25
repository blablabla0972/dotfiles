use serde_json::{Value, json};
use std::{
    env,
    ffi::CStr,
    fs,
    io::{self, BufRead, BufReader, Write},
    process::{Command, Stdio},
    thread,
    time::{Duration, Instant},
};

pub mod power;

mod metrics;
use metrics::{cpu_times, cpu_usage, gib, root_filesystem};

fn os_name() -> String {
    fs::read_to_string("/etc/os-release")
        .or_else(|_| fs::read_to_string("/usr/lib/os-release"))
        .ok()
        .and_then(|s| {
            s.lines().find_map(|line| {
                let value = line.strip_prefix("PRETTY_NAME=")?;
                let mut chars = value.trim_matches(['"', '\'']).chars().peekable();
                let mut name = String::new();
                while let Some(mut c) = chars.next() {
                    if c == '\\' && matches!(chars.peek(), Some('"' | '\'' | '$' | '`' | '\\')) {
                        c = chars.next()?;
                    }
                    name.push(c);
                }
                Some(name)
            })
        })
        .unwrap_or_else(|| "Linux".into())
}

fn processes(text: &str) -> Option<Vec<Value>> {
    let mut rows = vec![];
    for line in text.lines() {
        let mut rest = line.trim_start();
        let mut field = || {
            let (part, tail) = rest.split_once(char::is_whitespace)?;
            rest = tail.trim_start();
            Some(part)
        };
        let pid = field()?.parse::<i64>().ok()?;
        let cpu = field()?;
        let rss = field()?;
        if rest.is_empty() {
            return None;
        }
        if pid == i64::from(std::process::id()) || rest == "ps" {
            continue;
        }
        let cpu = cpu.parse::<f64>().ok()?;
        let mib = (rss.parse::<i64>().ok()? as f64 / 1024.).round_ties_even() as i64;
        rows.push(json!({"pid":pid, "name":rest, "cpu":cpu, "mib":mib}));
        if rows.len() == 3 {
            break;
        }
    }
    Some(rows)
}

fn top_processes() -> Value {
    let ps = rice_io::run(
        Command::new("ps")
            .args(["-eo", "pid=,pcpu=,rss=,comm=", "--sort=-pcpu"])
            .env("LC_ALL", "C")
            .stdout(Stdio::piped())
            .stderr(Stdio::piped()),
        None,
        1000,
    );
    Value::Array(
        ps.ok()
            .filter(|o| o.status.success())
            .and_then(|o| processes(&String::from_utf8_lossy(&o.stdout)))
            .unwrap_or_default(),
    )
}

fn percent(used: u64, total: u64) -> i64 {
    (used as f64 / total as f64 * 100.)
        .round_ties_even()
        .clamp(0., 100.) as i64
}

fn disk() -> Option<(String, String, String, i64)> {
    let mut out = std::mem::MaybeUninit::<libc::statvfs>::uninit();
    // SAFETY: statvfs fills out on success.
    if unsafe { libc::statvfs(c"/".as_ptr(), out.as_mut_ptr()) } != 0 {
        return None;
    }
    // SAFETY: statvfs returned success and initialized the output structure.
    let stats = unsafe { out.assume_init() };
    let block = stats.f_frsize;
    let total = stats.f_blocks.checked_mul(block)?;
    if total == 0 {
        return None;
    }
    let used = stats.f_blocks.saturating_sub(stats.f_bfree) * block;
    let free = stats.f_bavail.min(stats.f_blocks) * block;
    Some((
        gib(used as f64),
        gib(total as f64),
        gib(free as f64),
        percent(used, total),
    ))
}

fn memory(raw: &str) -> (Option<u64>, Option<u64>) {
    let (mut total, mut avail) = (None, None);
    for line in raw.lines() {
        let Some((key, rest)) = line.split_once(':') else {
            continue;
        };
        if rest.contains(':') {
            continue;
        }
        let Some(n) = rest
            .split_whitespace()
            .next()
            .and_then(|v| v.parse::<u64>().ok())
        else {
            continue;
        };
        match key.trim() {
            "MemTotal" => total = (n > 0).then_some(n),
            "MemAvailable" => avail = Some(n),
            _ => (),
        }
    }
    (total, total.zip(avail).map(|(t, a)| a.min(t)))
}

fn uptime() -> Option<String> {
    let up = fs::read_to_string("/proc/uptime")
        .ok()?
        .split_whitespace()
        .next()?
        .parse::<f64>()
        .ok()?;
    if !up.is_finite() || up < 0. {
        return None;
    }
    let seconds = up as u64;
    let (d, h, m) = (seconds / 86400, seconds % 86400 / 3600, seconds % 3600 / 60);
    Some(if d > 0 {
        format!("{d}d {h}h {m}m")
    } else if h > 0 {
        format!("{h}h {m}m")
    } else {
        format!("{m}m")
    })
}

fn snapshot(include_processes: bool, wait: &mut dyn FnMut(Duration)) -> Value {
    let pct = cpu_times().and_then(|before| {
        wait(Duration::from_millis(200));
        cpu_usage(before, cpu_times()?)
    });
    let up = uptime();
    let (total, avail) = memory(&fs::read_to_string("/proc/meminfo").unwrap_or_default());
    let used = total.zip(avail).map(|(t, a)| t - a);
    let to_gib = |n: u64| gib(n as f64 * 1024.);
    let disk = disk();
    let model = fs::File::open("/proc/cpuinfo")
        .ok()
        .and_then(|cpu| {
            BufReader::with_capacity(512, cpu)
                .lines()
                .map_while(Result::ok)
                .find(|l| l.contains("model name"))?
                .split_once(':')
                .map(|(_, v)| v.trim().to_owned())
        })
        .unwrap_or_else(|| "Linux Processor".into());
    let mut loads = [0.; 3];
    // SAFETY: getloadavg writes at most three doubles, uname fills a zeroed struct.
    let valid = unsafe { libc::getloadavg(loads.as_mut_ptr(), 3) } == 3
        && loads.iter().all(|v| v.is_finite() && *v >= 0.);
    let load = loads.map(|x| format!("{x:.2}"));
    // SAFETY: utsname is a plain C output structure and zero is a valid initial value.
    let mut host = unsafe { std::mem::zeroed::<libc::utsname>() };
    // SAFETY: host points to writable storage of the exact utsname size.
    unsafe { libc::uname(&mut host) };
    // SAFETY: uname writes NUL-terminated fields into host on success.
    let hostname = unsafe { CStr::from_ptr(host.nodename.as_ptr()) }.to_string_lossy();
    // SAFETY: uname writes NUL-terminated fields into host on success.
    let kernel = unsafe { CStr::from_ptr(host.release.as_ptr()) }.to_string_lossy();
    // SAFETY: sysconf accepts this constant and has no pointer argument.
    let threads = unsafe { libc::sysconf(libc::_SC_NPROCESSORS_ONLN) }.max(1);
    let desktop = ["XDG_CURRENT_DESKTOP", "XDG_SESSION_DESKTOP"]
        .into_iter()
        .filter_map(|k| env::var(k).ok())
        .find(|s| !s.is_empty())
        .unwrap_or_else(|| "Linux".into());
    let mut v = json!({
        "cpu_pct":pct, "cpu_load":if valid {load.join(", ")} else {"—".into()},
        "cpu_model":model, "cpu_threads":threads, "load_1m":if valid {load[0].as_str()} else {"—"},
        "hostname":hostname, "os_name":os_name(), "kernel":kernel, "desktop":desktop,
        "filesystem":root_filesystem(), "ram_used":used.map(to_gib), "ram_total":total.map(to_gib),
        "ram_pct":used.zip(total).map(|(u,t)| percent(u,t)), "ram_available":avail.map(to_gib),
        "disk_used":disk.as_ref().map(|d|&d.0), "disk_total":disk.as_ref().map(|d|&d.1),
        "disk_free":disk.as_ref().map(|d|&d.2), "disk_pct":disk.map(|d|d.3), "uptime":up
    });
    if include_processes {
        v["processes"] = top_processes();
    }
    v
}

fn emit(v: &Value) {
    let mut out = io::stdout().lock();
    if writeln!(out, "{}", rice_io::encode(v, true, false))
        .and_then(|_| out.flush())
        .is_err()
    {
        std::process::exit(1);
    }
}

pub fn run_args(a: &[String]) {
    let mode = a.get(1).map(String::as_str);
    let period = match mode {
        Some("--processes") => return emit(&top_processes()),
        Some("--watch-summary") => 5.,
        Some("--watch") => match a.get(2) {
            Some(s) => match s.trim().parse::<f64>() {
                Ok(p) => p.max(0.25),
                Err(_) => {
                    eprintln!("ValueError: could not convert string to float: '{s}'");
                    std::process::exit(1);
                }
            },
            None => 5.,
        },
        _ => return emit(&snapshot(true, &mut thread::sleep)),
    };
    let summary = mode == Some("--watch-summary");
    let mut wait: Box<dyn FnMut(Duration)> = if summary {
        Box::new(power::watch())
    } else {
        Box::new(thread::sleep)
    };
    loop {
        let start = Instant::now();
        emit(&snapshot(!summary, &mut wait));
        let Ok(remaining) =
            Duration::try_from_secs_f64((period - start.elapsed().as_secs_f64()).max(0.))
        else {
            eprintln!("OverflowError: timestamp out of range for platform time_t");
            std::process::exit(1);
        };
        wait(remaining);
    }
}
pub fn run() {
    run_args(&env::args().collect::<Vec<_>>())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn gib_uses_binary_gibibytes() {
        assert_eq!(gib(1073741824.), "1.0 GiB");
    }
    #[test]
    fn filesystem_present() {
        assert_ne!(root_filesystem(), "unknown");
    }
    #[test]
    fn memory_and_rounding() {
        assert_eq!(
            memory("MemTotal: 12 kB\nMemAvailable: 42 kB"),
            (Some(12), Some(12))
        );
        assert_eq!(
            memory("MemTotal: 12 kB\nMemAvailable: -1 kB"),
            (Some(12), None)
        );
        assert_eq!(memory("MemAvailable: 1 kB"), (None, None));
        assert_eq!(cpu_usage((0, 0), (8, 7)), Some(12));
        assert_eq!(cpu_usage((2, 1), (8, 0)), None);
    }
    #[test]
    fn process_names_and_errors() {
        let s = " 9111111 9.8 2560 one  name \n 9111112 0 2 ps\n";
        assert_eq!(
            processes(s),
            Some(vec![
                json!({"pid":9111111,"cpu":9.8,"mib":2,"name":"one  name "})
            ])
        );
        assert_eq!(processes("1 2 not-a-number app"), None);
    }
}
#[cfg(test)]
mod order_test {
    #[test]
    fn print_order() {
        let v = serde_json::json!({"z":1,"a":2});
        println!("{}", v);
        assert_eq!(v.to_string(), r#"{"z":1,"a":2}"#);
    }
}
