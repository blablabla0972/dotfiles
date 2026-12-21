use serde_json::{Value, json};
use std::time::Duration;

/// Cached proxy data used by `sample`, also convenient for deterministic tests.
#[derive(Clone, Debug, Default)]
pub struct Proxy {
    pub owner: Option<String>,
    pub properties: serde_json::Map<String, Value>,
}
fn prop(p: Option<&Proxy>, key: &str, default: Value) -> Value {
    p.and_then(|x| x.properties.get(key))
        .filter(|v| !v.is_null())
        .cloned()
        .unwrap_or(default)
}
/// Build a power snapshot from cached UPower and PowerProfiles proxy data.
pub fn sample(supply: Option<&Proxy>, display: Option<&Proxy>, modes: Option<&Proxy>) -> Value {
    let mut out = json!({"battery": null, "profile": ""});
    let joined = supply
        .and_then(|s| s.owner.as_ref())
        .is_some_and(|x| !x.is_empty())
        && supply.and_then(|s| s.owner.as_ref()) == display.and_then(|d| d.owner.as_ref());
    if joined
        && prop(supply, "OnBattery", Value::Null).is_boolean()
        && prop(display, "Percentage", Value::Null).is_number()
    {
        let level = prop(display, "Percentage", json!(0))
            .as_f64()
            .unwrap_or(0.0)
            .clamp(0.0, 100.0);
        out["onBattery"] = prop(supply, "OnBattery", json!(false));
        out["battery"] = json!({"ready":true,"isPresent":prop(display,"IsPresent",json!(false)),"isLaptopBattery":prop(display,"Type",json!(0))==json!(2),"percentage":level/100.0,"state":prop(display,"State",json!(0)),"changeRate":prop(display,"EnergyRate",json!(0)),"energy":prop(display,"Energy",json!(0)),"energyCapacity":prop(display,"EnergyFull",json!(0)),"timeToFull":prop(display,"TimeToFull",json!(0)),"timeToEmpty":prop(display,"TimeToEmpty",json!(0))});
    }
    if modes
        .and_then(|m| m.owner.as_ref())
        .is_some_and(|x| !x.is_empty())
    {
        out["profile"] = prop(modes, "ActiveProfile", json!(""));
        out["performance"] = prop(modes, "Profiles", json!([]))
            .as_array()
            .map(|a| {
                a.iter()
                    .any(|x| x.get("Profile") == Some(&json!("performance")))
            })
            .unwrap_or(false)
            .into();
    }
    out
}

fn decode(v: &gio::glib::Variant) -> Option<Value> {
    use gio::glib::Variant;
    use std::collections::HashMap;
    match v.type_().as_str() {
        "b" => v.get::<bool>().map(Value::from),
        "s" => v.str().map(Value::from),
        "d" => v.get::<f64>().filter(|d| d.is_finite()).map(Value::from),
        "i" => v.get::<i32>().map(Value::from),
        "u" => v.get::<u32>().map(Value::from),
        "x" => v.get::<i64>().map(Value::from),
        "t" => v.get::<u64>().map(Value::from),
        "aa{sv}" => Some(Value::Array(
            v.get::<Vec<HashMap<String, Variant>>>()?
                .iter()
                .filter_map(|item| Some(json!({"Profile":item.get("Profile")?.str()?})))
                .collect(),
        )),
        _ => None,
    }
}

/// Create non-activating Gio proxies and return a same-thread wait closure.
pub fn watch() -> impl FnMut(Duration) {
    use gio::prelude::*;
    use gio::{BusType, DBusProxy, DBusProxyFlags};
    use std::{cell::RefCell, rc::Rc};
    let flags = DBusProxyFlags::DO_NOT_AUTO_START | DBusProxyFlags::GET_INVALIDATED_PROPERTIES;
    let ctx = gio::glib::MainContext::default();
    let slots: Rc<RefCell<Vec<Option<DBusProxy>>>> = Rc::new(RefCell::new(vec![None, None, None]));
    let previous: Rc<RefCell<Option<Value>>> = Rc::new(RefCell::new(None));
    let specs = [
        (
            "org.freedesktop.UPower",
            "/org/freedesktop/UPower",
            "org.freedesktop.UPower",
        ),
        (
            "org.freedesktop.UPower",
            "/org/freedesktop/UPower/devices/DisplayDevice",
            "org.freedesktop.UPower.Device",
        ),
        (
            "org.freedesktop.UPower.PowerProfiles",
            "/org/freedesktop/UPower/PowerProfiles",
            "org.freedesktop.UPower.PowerProfiles",
        ),
    ];
    for (i, (name, path, iface)) in specs.into_iter().enumerate() {
        let ss = slots.clone();
        let prev = previous.clone();
        DBusProxy::for_bus(
            BusType::System,
            flags,
            None,
            name,
            path,
            iface,
            None::<&gio::Cancellable>,
            move |res| {
                let Ok(proxy) = res else { return };
                let ss2 = ss.clone();
                let prev2 = prev.clone();
                let publish = move || {
                    let ps = ss2.borrow();
                    let conv = |p: &Option<DBusProxy>| -> Option<Proxy> {
                        p.as_ref().map(|x| {
                            let mut q = Proxy {
                                owner: x.name_owner().map(|s| s.to_string()),
                                properties: serde_json::Map::new(),
                            };
                            for k in [
                                "OnBattery",
                                "Percentage",
                                "IsPresent",
                                "Type",
                                "State",
                                "EnergyRate",
                                "Energy",
                                "EnergyFull",
                                "TimeToFull",
                                "TimeToEmpty",
                                "ActiveProfile",
                                "Profiles",
                            ] {
                                if let Some(v) = x.cached_property(k) {
                                    let Some(z) = decode(&v) else { continue };
                                    q.properties.insert(k.into(), z);
                                }
                            }
                            q
                        })
                    };
                    let val = sample(
                        conv(&ps[0]).as_ref(),
                        conv(&ps[1]).as_ref(),
                        conv(&ps[2]).as_ref(),
                    );
                    if prev2.borrow().as_ref() != Some(&val) {
                        super::emit(&json!({"power":val}));
                        *prev2.borrow_mut() = Some(val);
                    }
                };
                ss.borrow_mut()[i] = Some(proxy.clone());
                let publish = std::rc::Rc::new(publish);
                let p1 = publish.clone();
                proxy.connect_local("g-properties-changed", false, move |_| {
                    p1();
                    None
                });
                let p2 = publish.clone();
                let _ = proxy.connect_local("notify::g-name-owner", false, move |_| {
                    p2();
                    None
                });
                publish();
            },
        );
    }
    move |d| {
        let loop_ = gio::glib::MainLoop::new(Some(&ctx), false);
        let l = loop_.clone();
        gio::glib::timeout_add_local_once(d, move || l.quit());
        loop_.run();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn decodes_profile_and_battery_types() {
        use gio::glib::variant::ToVariant;
        use std::collections::HashMap;
        let profiles = vec![HashMap::from([(
            "Profile".to_owned(),
            "performance".to_variant(),
        )])];
        assert_eq!(
            decode(&profiles.to_variant()),
            Some(json!([{"Profile":"performance"}]))
        );
        assert_eq!(decode(&f64::NAN.to_variant()), None);
        assert_eq!(decode(&2u32.to_variant()), Some(json!(2)));
        assert_eq!(decode(&3600i64.to_variant()), Some(json!(3600)));
    }
    #[test]
    fn rejects_mixed_owner() {
        let mut s = Proxy {
            owner: Some("a".into()),
            ..Proxy::default()
        };
        let mut d = Proxy {
            owner: Some("b".into()),
            ..Proxy::default()
        };
        s.properties.insert("OnBattery".into(), json!(true));
        d.properties.insert("Percentage".into(), json!(50));
        assert_eq!(sample(Some(&s), Some(&d), None)["battery"], Value::Null);
    }
}
