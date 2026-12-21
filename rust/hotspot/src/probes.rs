use super::*;
use regex::Regex;
use std::process::{Command, Stdio};

pub const QR: &str = "/usr/bin/qrencode";

fn probe(args: &[&str]) -> Option<String> {
    let output = rice_io::run(
        Command::new(args[0])
            .args(&args[1..])
            .env_clear()
            .env("LC_ALL", "C")
            .env("PATH", "/bin:/usr/bin")
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .stdout(Stdio::piped()),
        None,
        1000,
    )
    .ok()?;
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).into_owned())
}

fn parse_channels(info: &str) -> Option<Value> {
    let rows = Regex::new(r"\*\s+([0-9]+)(?:\.0+)? MHz \[([0-9]+)\]([^\n]*)").unwrap();
    let excluded =
        Regex::new(r"(?i)disabled|no IR|passive scan|radar detection|no 20\s?MHz").unwrap();
    let (mut bg, mut a) = (Vec::new(), Vec::new());
    let mut found = false;
    for row in rows.captures_iter(info) {
        let Ok(freq) = row[1].parse::<u32>() else {
            continue;
        };
        if !matches!(freq, 2412..=2484 | 5180..=5885) {
            continue;
        }
        found = true;
        let Ok(ch) = row[2].parse::<u32>() else {
            continue;
        };
        if excluded.is_match(&row[3]) {
            continue;
        }
        if (1..=13).contains(&ch) && freq == 2407 + ch * 5 {
            bg.push(ch);
        } else if (36..=177).contains(&ch) && freq == 5000 + ch * 5 {
            a.push(ch);
        }
    }
    found.then(|| json!({"bg":bg,"a":a}))
}

fn ap_channels(interface: &str) -> Option<Value> {
    if interface.contains('/') {
        return None;
    }
    let link = std::fs::read_link(format!("/sys/class/net/{interface}/phy80211")).ok()?;
    let phy = link.file_name()?.to_str()?;
    let suffix = phy.strip_prefix("phy")?;
    if suffix.is_empty() || !suffix.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    parse_channels(&probe(&["iw", "phy", phy, "info"])?)
}

pub fn check_radio<'a>(
    adapter: &Value,
    band: &'a Value,
    channel: &Value,
) -> Result<(&'a str, u32)> {
    let invalid = "Select a valid hotspot band and channel.";
    let band = band.as_str().ok_or_else(|| user(invalid))?;
    let channel = channel.as_u64().ok_or_else(|| user(invalid))?;
    if !matches!(band, "" | "bg" | "a") || (channel != 0 && band.is_empty()) {
        return Err(user(invalid));
    }
    if !band.is_empty() {
        let channels = ap_channels(text(&adapter["name"]));
        if !items(&adapter["bands"]).iter().any(|b| b == band)
            || channels
                .as_ref()
                .is_some_and(|ch| items(&ch[band]).is_empty())
        {
            return Err(user(
                "This band has no available hotspot channel. Try Auto or 2.4 GHz.",
            ));
        }
        if channel != 0 && !channels.is_some_and(|ch| items(&ch[band]).iter().any(|c| c == channel))
        {
            return Err(user(
                "This channel is unavailable for hotspot use. Select Auto or another channel.",
            ));
        }
    }
    Ok((band, channel as u32))
}

fn station_details(interface: &str, run: impl Fn(&[&str]) -> Option<String>) -> Value {
    let info = run(&["iw", "dev", interface, "info"]).unwrap_or_default();
    if !info.lines().any(|line| line.trim() == "type AP") {
        return json!({});
    }
    let mut details = json!({});
    if let Some(c) = Regex::new(r"(?m)^\s*channel (\d+) \((\d+)(?:\.0+)? MHz\)")
        .unwrap()
        .captures(&info)
        && let (Ok(channel), Ok(frequency)) = (c[1].parse::<u32>(), c[2].parse::<u32>())
    {
        details = json!({"channel":channel, "frequency":frequency});
    }
    let Some(dump) = run(&["iw", "dev", interface, "station", "dump"]) else {
        return details;
    };
    let mac = Regex::new(r"^([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})\s").unwrap();
    let reject = Regex::new(r"(?m)^\s*(?:authorized|associated):\s*no\b").unwrap();
    let signal = Regex::new(r"(?m)^\s*signal:\s*(-?\d+)").unwrap();
    let mut clients: Vec<_> = Regex::new("(?m)^Station ")
        .unwrap()
        .split(&dump)
        .skip(1)
        .filter_map(|row| {
            let address = mac.captures(row)?[1].to_ascii_lowercase();
            if reject.is_match(row) {
                return None;
            }
            let strength = signal.captures(row).and_then(|s| s[1].parse::<i32>().ok());
            Some(json!({"mac":address,"signal":strength}))
        })
        .collect();
    if !clients.is_empty() {
        let raw = run(&["ip", "-j", "-4", "neigh", "show", "dev", interface]).unwrap_or_default();
        if let Ok(rows) =
            serde_json::from_str::<Vec<Value>>(if raw.is_empty() { "[]" } else { &raw })
        {
            let mut addresses = HashMap::new();
            for row in &rows {
                if row.get("lladdr").is_none()
                    || items(&row["state"])
                        .iter()
                        .any(|s| s == "FAILED" || s == "INCOMPLETE")
                {
                    continue;
                }
                let (Some(address), Some(ip)) = (row["lladdr"].as_str(), row.get("dst")) else {
                    details["clients"] = clients.into();
                    return details;
                };
                addresses.insert(address.to_lowercase(), ip);
            }
            for client in &mut clients {
                client["ip"] = addresses
                    .get(text(&client["mac"]))
                    .map_or_else(|| json!(""), |ip| (*ip).clone());
            }
        }
    }
    details["clients"] = clients.into();
    details
}

pub fn inspect(status: &mut Value) {
    if status["verifiedActive"] == true {
        status["stationDetails"] = station_details(text(&status["deviceName"]), probe);
    } else if status["active"] == false {
        status["channels"] = Value::Object(
            items(&status["adapters"])
                .iter()
                .map(|a| {
                    let name = text(&a["name"]);
                    (name.to_owned(), ap_channels(name).unwrap_or(Value::Null))
                })
                .collect(),
        );
    }
}

pub fn qr_payload(ssid: &str, password: &str, hidden: bool) -> String {
    let escape = |s: &str| {
        let mut out = String::new();
        for c in s.chars() {
            if "\\;,:\"".contains(c) {
                out.push('\\')
            }
            out.push(c);
        }
        out
    };
    format!(
        "WIFI:T:WPA;S:{};P:{};{};",
        escape(ssid),
        escape(password),
        if hidden { "H:true;" } else { "" }
    )
}

pub fn wifi_qr(ssid: &str, password: &str, hidden: bool) -> Result<String> {
    let payload = qr_payload(ssid, password, hidden);
    let image = rice_io::run(
        Command::new(QR)
            .args(["-t", "PNG", "-s", "6", "-o", "-"])
            .stderr(Stdio::null())
            .stdout(Stdio::piped()),
        Some(payload.as_bytes()),
        2000,
    )
    .ok()
    .filter(|o| o.status.success())
    .ok_or_else(|| user("Could not generate a Wi-Fi QR code. Check that qrencode is installed."))?;
    Ok(format!(
        "data:image/png;base64,{}",
        base64::engine::general_purpose::STANDARD.encode(image.stdout)
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn radio_output() {
        assert_eq!(
            parse_channels(
                "* 2412 MHz [1]\n* 2437.00 MHz [6] (no IR)\n* 5180 MHz [36] (radar detection)\n* 5745 MHz [149]\n* 5955 MHz [1]"
            ),
            Some(json!({"bg":[1],"a":[149]}))
        );
        assert_eq!(
            parse_channels("* 2437 MHz [6] (no 20MHz)"),
            Some(json!({"bg":[],"a":[]}))
        );
        assert_eq!(parse_channels("other"), None);
        let details = station_details("wlan0", |args| {
            Some(match args[3] {
            "info" => "type AP\n channel 6 (2437.0 MHz), width: 20 MHz",
            "station" => "Station AA:BB:CC:DD:EE:FF (on wlan0)\n signal: -48 dBm\nStation 11:22:33:44:55:66 (on wlan0)\n authorized: no\nStation 22:33:44:55:66:77 (on wlan0)\n",
            _ => r#"[{"lladdr":"aa:bb:cc:dd:ee:ff","dst":"10.0.0.1"},{"lladdr":"22:33:44:55:66:77","dst":"10.0.0.2","state":["FAILED"]}]"#,
        }.into())
        });
        assert_eq!(
            details,
            json!({"channel":6,"frequency":2437,"clients":[{"mac":"aa:bb:cc:dd:ee:ff","signal":-48,"ip":"10.0.0.1"},{"mac":"22:33:44:55:66:77","signal":null,"ip":""}]})
        );
        assert_eq!(
            qr_payload(r#"a,;:""#, "a\\b", true),
            r#"WIFI:T:WPA;S:a\,\;\:\";P:a\\b;H:true;;"#
        );
    }
}
