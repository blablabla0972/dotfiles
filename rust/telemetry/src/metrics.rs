use std::fs;

pub fn cpu_times() -> Option<(i64, i64)> {
    let raw = fs::read_to_string("/proc/stat").ok()?;
    let fields = raw
        .lines()
        .next()?
        .split_whitespace()
        .skip(1)
        .take(8)
        .map(str::parse::<i64>)
        .collect::<Result<Vec<_>, _>>()
        .ok()?;
    Some((
        fields.iter().try_fold(0_i64, |s, x| s.checked_add(*x))?,
        fields.get(3)?.checked_add(*fields.get(4)?)?,
    ))
}

pub fn cpu_usage(before: (i64, i64), after: (i64, i64)) -> Option<i64> {
    let total = after.0 as i128 - before.0 as i128;
    let idle = after.1 as i128 - before.1 as i128;
    (total > 0 && idle >= 0).then(|| {
        ((100 * (total - idle)) as f64 / total as f64)
            .round_ties_even()
            .clamp(0., 100.) as i64
    })
}

pub fn gib(value: f64) -> String {
    if value.is_nan() {
        return "nan GiB".into();
    }
    format!("{:.1} GiB", value / 1024_f64.powi(3))
}

pub fn root_filesystem() -> String {
    fn root() -> Option<String> {
        for line in fs::read_to_string("/proc/self/mountinfo").ok()?.lines() {
            let (before, after) = line.split_once(" - ")?;
            if before.split_whitespace().nth(4)? == "/" {
                return Some(after.split_whitespace().next()?.into());
            }
        }
        None
    }
    root().unwrap_or_else(|| "unknown".into())
}
