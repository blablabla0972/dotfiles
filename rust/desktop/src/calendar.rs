use chrono::{DateTime, Local, NaiveDateTime, SecondsFormat, TimeZone, Utc};
use libc::time_t;
use libloading::Library;
use rustix::fs::{Mode, OFlags, open};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::ptr::NonNull;
use std::sync::LazyLock;

const DAY: i64 = 86_400;
const HORIZON: i64 = 30 * DAY;
const MAX_BYTES: u64 = 16 * 1024 * 1024;
const MAX_OCCURRENCES: usize = 10_000;
const ERROR: &str = "error";
type Result<T> = std::result::Result<T, &'static str>;
type Pointer = *mut c_void;
type Recurrence = unsafe extern "C" fn(Pointer, Pointer, Pointer);

// Keep the library mapped until exit. GLib registers types and TLS callbacks
// whose functions may live in the loaded library.
static CALENDAR: LazyLock<Result<Api>> = LazyLock::new(Api::load);

macro_rules! api {
    ($($name:ident: $signature:ty),+ $(,)?) => {
        struct Api {
            _library: Library,
            $($name: $signature,)+
        }

        impl Api {
            fn load() -> Result<Self> {
                // SAFETY: the dynamic symbols use their libical-glib 4.0
                // header signatures, and the library is retained in CALENDAR.
                unsafe {
                    let library = Library::new("libical-glib.so.4.0")
                        .map_err(|_| "unavailable")?;
                    Ok(Self {
                        $($name: *library.get(concat!(stringify!($name), "\0").as_bytes())
                            .map_err(|_| "unavailable")?,)+
                        _library: library,
                    })
                }
            }
        }
    }
}

api! {
    g_object_unref: unsafe extern "C" fn(Pointer),
    g_free: unsafe extern "C" fn(Pointer),
    i_cal_component_new_from_string: unsafe extern "C" fn(*const c_char) -> Pointer,
    i_cal_component_isa: unsafe extern "C" fn(Pointer) -> c_int,
    i_cal_component_kind_from_string: unsafe extern "C" fn(*const c_char) -> c_int,
    i_cal_component_get_first_component: unsafe extern "C" fn(Pointer, c_int) -> Pointer,
    i_cal_component_get_next_component: unsafe extern "C" fn(Pointer, c_int) -> Pointer,
    i_cal_component_get_first_property: unsafe extern "C" fn(Pointer, c_int) -> Pointer,
    i_cal_component_get_uid: unsafe extern "C" fn(Pointer) -> *const c_char,
    i_cal_component_get_summary: unsafe extern "C" fn(Pointer) -> *const c_char,
    i_cal_component_get_sequence: unsafe extern "C" fn(Pointer) -> c_int,
    i_cal_component_get_status: unsafe extern "C" fn(Pointer) -> c_int,
    i_cal_component_get_recurrenceid: unsafe extern "C" fn(Pointer) -> Pointer,
    i_cal_component_get_dtstart: unsafe extern "C" fn(Pointer) -> Pointer,
    i_cal_component_foreach_recurrence: unsafe extern "C" fn(Pointer, Pointer, Pointer, Recurrence, Pointer),
    i_cal_property_get_parameter_as_string: unsafe extern "C" fn(Pointer, *const c_char) -> Pointer,
    i_cal_property_kind_from_string: unsafe extern "C" fn(*const c_char) -> c_int,
    i_cal_property_status_to_string: unsafe extern "C" fn(c_int) -> *const c_char,
    i_cal_timezone_get_utc_timezone: unsafe extern "C" fn() -> Pointer,
    i_cal_time_get_timezone: unsafe extern "C" fn(Pointer) -> Pointer,
    i_cal_time_new_from_timet_with_zone: unsafe extern "C" fn(time_t, c_int, Pointer) -> Pointer,
    i_cal_time_as_timet: unsafe extern "C" fn(Pointer) -> time_t,
    i_cal_time_as_timet_with_zone: unsafe extern "C" fn(Pointer, Pointer) -> time_t,
    i_cal_time_is_null_time: unsafe extern "C" fn(Pointer) -> c_int,
    i_cal_time_is_date: unsafe extern "C" fn(Pointer) -> c_int,
    i_cal_time_convert_to_zone: unsafe extern "C" fn(Pointer, Pointer) -> Pointer,
    i_cal_time_adjust: unsafe extern "C" fn(Pointer, c_int, c_int, c_int, c_int),
    i_cal_time_span_get_start: unsafe extern "C" fn(Pointer) -> time_t,
}

struct Object<'a> {
    handle: NonNull<c_void>,
    api: &'a Api,
}

impl<'a> Object<'a> {
    fn owned(api: &'a Api, raw: Pointer) -> Option<Self> {
        Some(Self {
            handle: NonNull::new(raw)?,
            api,
        })
    }

    fn ptr(&self) -> Pointer {
        self.handle.as_ptr()
    }

    fn event_time(&self, getter: unsafe extern "C" fn(Pointer) -> Pointer) -> Option<Self> {
        // SAFETY: getter returns a full ICalTime reference from the event.
        unsafe {
            Self::owned(self.api, getter(self.ptr()))
                .filter(|time| (self.api.i_cal_time_is_null_time)(time.ptr()) == 0)
        }
    }

    fn timezone(&self) -> Pointer {
        // SAFETY: the timezone is borrowed from libical's time cache.
        unsafe { (self.api.i_cal_time_get_timezone)(self.ptr()) }
    }

    fn zone_or(&self, utc: Pointer) -> Pointer {
        let zone = self.timezone();
        if zone.is_null() { utc } else { zone }
    }

    fn date_only(&self) -> bool {
        // SAFETY: called on ICalTime objects.
        unsafe { (self.api.i_cal_time_is_date)(self.ptr()) != 0 }
    }

    fn property(&self, kind: &CStr) -> Option<Self> {
        // SAFETY: self is an ICalComponent, and kind is a C property name.
        unsafe {
            Self::owned(
                self.api,
                (self.api.i_cal_component_get_first_property)(
                    self.ptr(),
                    (self.api.i_cal_property_kind_from_string)(kind.as_ptr()),
                ),
            )
        }
    }
}

impl Drop for Object<'_> {
    fn drop(&mut self) {
        // SAFETY: each wrapper owns exactly one GObject reference.
        unsafe { (self.api.g_object_unref)(self.ptr()) };
    }
}

unsafe fn text(pointer: *const c_char) -> Option<String> {
    if pointer.is_null() {
        return None;
    }
    // SAFETY: the caller supplies a live libical string or null.
    unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .ok()
        .map(str::to_owned)
}

impl Api {
    fn time(&self, timestamp: time_t, zone: Pointer) -> Result<Object<'_>> {
        // SAFETY: zone is a libical timezone held by the caller.
        Object::owned(self, unsafe {
            (self.i_cal_time_new_from_timet_with_zone)(timestamp, 0, zone)
        })
        .ok_or(ERROR)
    }

    fn occurrences(
        &self,
        event: &Object<'_>,
        from: time_t,
        to: time_t,
        utc: Pointer,
        limit: usize,
    ) -> Result<Vec<time_t>> {
        struct Spans<'a> {
            api: &'a Api,
            times: Vec<time_t>,
            limit: usize,
            exceeded: bool,
        }
        unsafe extern "C" fn collect(_: Pointer, span: Pointer, data: Pointer) {
            // SAFETY: libical calls synchronously with our Spans pointer and a live span.
            let buffer = unsafe { &mut *data.cast::<Spans<'_>>() };
            if buffer.times.len() == buffer.limit {
                buffer.exceeded = true;
            } else if !span.is_null() {
                buffer
                    .times
                    .push(unsafe { (buffer.api.i_cal_time_span_get_start)(span) });
            }
        }
        let from = self.time(from, utc)?;
        let to = self.time(to, utc)?;
        let mut data = Spans {
            api: self,
            times: Vec::new(),
            limit,
            exceeded: false,
        };
        // SAFETY: the borrowed event, times and Spans outlive the synchronous call.
        unsafe {
            (self.i_cal_component_foreach_recurrence)(
                event.ptr(),
                from.ptr(),
                to.ptr(),
                collect,
                (&mut data as *mut Spans<'_>).cast(),
            );
        }
        if data.exceeded {
            Err(ERROR)
        } else {
            Ok(data.times)
        }
    }
}

struct Event<'a> {
    component: Object<'a>,
    uid: Option<String>,
    sequence: c_int,
    cancelled: bool,
    title: Option<String>,
    start: Option<Object<'a>>,
    recurrence: Option<Object<'a>>,
}

impl<'a> Event<'a> {
    fn new(component: Object<'a>) -> Self {
        let api = component.api;
        let ptr = component.ptr();
        // SAFETY: the component is a VEVENT, and all borrowed strings are copied.
        unsafe {
            let status = (api.i_cal_component_get_status)(ptr);
            Self {
                uid: text((api.i_cal_component_get_uid)(ptr)),
                title: text((api.i_cal_component_get_summary)(ptr)),
                sequence: (api.i_cal_component_get_sequence)(ptr),
                cancelled: text((api.i_cal_property_status_to_string)(status)).as_deref()
                    == Some("CANCELLED"),
                start: component.event_time(api.i_cal_component_get_dtstart),
                recurrence: component.event_time(api.i_cal_component_get_recurrenceid),
                component,
            }
        }
    }

    fn range(&self) -> Option<String> {
        let property = self.component.property(c"RECURRENCE-ID")?;
        let api = property.api;
        // SAFETY: get_parameter returns an allocated string or null. g_free accepts null.
        unsafe {
            let raw =
                (api.i_cal_property_get_parameter_as_string)(property.ptr(), c"RANGE".as_ptr());
            let value = text(raw.cast());
            (api.g_free)(raw);
            value
        }
    }
}

struct RangeChange {
    anchor: time_t,
    cancelled: bool,
    shift: i32,
    title: Option<String>,
}

fn range_change(
    api: &Api,
    base: &Object<'_>,
    edit: &Event<'_>,
    anchor: time_t,
    utc: Pointer,
) -> Result<RangeChange> {
    let rid = edit.recurrence.as_ref().ok_or("unsupported")?;
    let compatible = |time: &Object<'_>| {
        time.date_only() == base.date_only()
            && time.timezone().is_null() == base.timezone().is_null()
    };
    if !compatible(rid) {
        return Err("unsupported");
    }
    let shift = if edit.cancelled {
        0
    } else {
        let moved = edit
            .start
            .as_ref()
            .filter(|time| compatible(time))
            .ok_or("unsupported")?;
        let zone = base.zone_or(utc);
        let wall = |time: &Object<'_>| -> Result<time_t> {
            // SAFETY: time and zone are live; the conversion returns a full reference.
            unsafe {
                let converted =
                    Object::owned(api, (api.i_cal_time_convert_to_zone)(time.ptr(), zone))
                        .ok_or(ERROR)?;
                Ok((api.i_cal_time_as_timet)(converted.ptr()))
            }
        };
        let offset = wall(moved)?.checked_sub(wall(rid)?).ok_or("unsupported")?;
        if offset.unsigned_abs() > HORIZON as u64 {
            return Err("unsupported");
        }
        offset as i32
    };
    Ok(RangeChange {
        anchor,
        cancelled: edit.cancelled,
        shift,
        title: edit.title.clone(),
    })
}

fn local_timestamp(time: NaiveDateTime) -> Option<DateTime<Utc>> {
    if let Some(local) = Local.from_local_datetime(&time).earliest() {
        return Some(local.to_utc());
    }
    // Floating times in a clock gap use the offset before the transition.
    let before = time.checked_sub_signed(chrono::Duration::days(1))?;
    let offset = Local
        .from_local_datetime(&before)
        .earliest()?
        .offset()
        .local_minus_utc();
    DateTime::from_timestamp(time.and_utc().timestamp() - i64::from(offset), 0)
}

struct Agenda {
    now: DateTime<Utc>,
    end: DateTime<Utc>,
    upcoming: Vec<(DateTime<Utc>, Value)>,
}

impl Agenda {
    fn collect(
        &mut self,
        timestamp: time_t,
        all_day: bool,
        floating: bool,
        title: &str,
    ) -> Result<()> {
        let start = DateTime::from_timestamp(timestamp, 0).ok_or(ERROR)?;
        let (time, date) = if all_day {
            let day = start.date_naive();
            if day < self.now.with_timezone(&Local).date_naive() {
                return Ok(());
            }
            let midnight = day.and_hms_opt(0, 0, 0).ok_or(ERROR)?;
            (local_timestamp(midnight).ok_or(ERROR)?, day.to_string())
        } else {
            let start = if floating {
                local_timestamp(start.naive_utc()).ok_or(ERROR)?
            } else {
                start
            };
            if start < self.now {
                return Ok(());
            }
            (start, start.to_rfc3339_opts(SecondsFormat::Secs, true))
        };
        if time < self.end {
            self.upcoming.push((
                time,
                json!({"date": date, "allDay": all_day, "title": title}),
            ));
            self.upcoming.sort_by_key(|event| event.0);
            self.upcoming.truncate(3);
        }
        Ok(())
    }
}

fn events(api: &Api, source: &CStr, now: DateTime<Utc>, mut remaining: usize) -> Result<Value> {
    // SAFETY: source is a C string and the kind names are recognised by libical.
    let (calendar, kind, utc) = unsafe {
        let calendar = Object::owned(api, (api.i_cal_component_new_from_string)(source.as_ptr()))
            .ok_or(ERROR)?;
        if (api.i_cal_component_isa)(calendar.ptr())
            != (api.i_cal_component_kind_from_string)(c"VCALENDAR".as_ptr())
        {
            return Err(ERROR);
        }
        (
            calendar,
            (api.i_cal_component_kind_from_string)(c"VEVENT".as_ptr()),
            (api.i_cal_timezone_get_utc_timezone)(),
        )
    };

    let mut masters = Vec::new();
    let mut overrides = Vec::<((Option<String>, time_t), Event<'_>)>::new();
    let mut index = HashMap::<_, usize>::new();
    // SAFETY: calendar remains alive while traversing and retaining its events.
    let mut next = unsafe { (api.i_cal_component_get_first_component)(calendar.ptr(), kind) };
    while let Some(component) = Object::owned(api, next) {
        let event = Event::new(component);
        if let Some(rid) = &event.recurrence {
            let original =
                unsafe { (api.i_cal_time_as_timet_with_zone)(rid.ptr(), rid.zone_or(utc)) };
            let key = (event.uid.clone(), original);
            if let Some(&position) = index.get(&key) {
                if event.sequence >= overrides[position].1.sequence {
                    overrides[position].1 = event;
                }
            } else {
                index.insert(key.clone(), overrides.len());
                overrides.push((key, event));
            }
        } else {
            masters.push(event);
        }
        next = unsafe { (api.i_cal_component_get_next_component)(calendar.ptr(), kind) };
    }

    let mut singles = Vec::new();
    let mut suppressed = HashMap::<Option<String>, HashSet<time_t>>::new();
    let mut ranges = HashMap::<String, Vec<(time_t, Event<'_>)>>::new();
    for ((uid, original), event) in overrides {
        match event.range().as_deref() {
            None => {
                suppressed.entry(uid).or_default().insert(original);
                singles.push(event);
            }
            Some("THISANDFUTURE") => {
                let uid = uid.filter(|uid| !uid.is_empty()).ok_or("unsupported")?;
                if [c"RRULE", c"RDATE", c"EXRULE", c"EXDATE"]
                    .iter()
                    .any(|kind| event.component.property(kind).is_some())
                {
                    return Err("unsupported");
                }
                ranges.entry(uid).or_default().push((original, event));
            }
            _ => return Err("unsupported"),
        }
    }
    if !ranges.is_empty() {
        let mut counts = HashMap::new();
        for uid in masters.iter().filter_map(|event| event.uid.as_deref()) {
            *counts.entry(uid).or_insert(0) += 1;
        }
        if ranges
            .keys()
            .any(|uid| counts.get(uid.as_str()) != Some(&1))
        {
            return Err("unsupported");
        }
    }

    let end = now + chrono::Duration::seconds(HORIZON);
    let mut agenda = Agenda {
        now,
        end,
        upcoming: Vec::new(),
    };
    for (master, event) in masters
        .into_iter()
        .map(|event| (true, event))
        .chain(singles.into_iter().map(|event| (false, event)))
    {
        let Some(base) = event.start.as_ref().filter(|_| !event.cancelled) else {
            continue;
        };
        let zone = base.zone_or(utc);
        let mut changes = Vec::new();
        let mut padding = 0;
        if let Some(mut edits) = event
            .uid
            .as_ref()
            .filter(|_| master)
            .and_then(|uid| ranges.remove(uid))
        {
            edits.sort_by_key(|(anchor, _)| *anchor);
            for (anchor, edit) in edits {
                remaining = remaining.checked_sub(1).ok_or(ERROR)?;
                let start = anchor.checked_sub(1).ok_or(ERROR)?;
                let end = anchor.checked_add(1).ok_or(ERROR)?;
                if !api
                    .occurrences(&event.component, start, end, utc, MAX_OCCURRENCES)?
                    .contains(&anchor)
                {
                    return Err("unsupported");
                }
                let change = range_change(api, base, &edit, anchor, utc)?;
                padding = padding.max(i64::from(change.shift).abs());
                changes.push(change);
            }
        }
        let times = api.occurrences(
            &event.component,
            now.timestamp() - DAY - padding,
            end.timestamp() + DAY + padding,
            utc,
            remaining,
        )?;
        remaining -= times.len();
        let hidden = suppressed.get(&event.uid).filter(|_| master);
        let date_only = base.date_only();
        let floating = base.timezone().is_null();
        for mut timestamp in times {
            if hidden.is_some_and(|ids| ids.contains(&timestamp)) {
                continue;
            }
            let mut title = event.title.as_deref().unwrap_or("");
            if let Some(change) = changes
                .partition_point(|change| change.anchor <= timestamp)
                .checked_sub(1)
                .and_then(|index| changes.get(index))
            {
                if change.cancelled {
                    continue;
                }
                if change.shift != 0 {
                    let time = api.time(timestamp, zone)?;
                    // SAFETY: adjust mutates this owned time in place.
                    unsafe {
                        (api.i_cal_time_adjust)(time.ptr(), 0, 0, 0, change.shift);
                        timestamp = (api.i_cal_time_as_timet_with_zone)(time.ptr(), zone);
                    }
                }
                title = change.title.as_deref().unwrap_or(title);
            }
            agenda.collect(timestamp, date_only, floating, title)?;
        }
    }
    if !ranges.is_empty() {
        return Err("unsupported");
    }
    Ok(
        json!({"status": "ok", "events": agenda.upcoming.into_iter().map(|(_, event)| event).collect::<Vec<_>>()}),
    )
}

fn input_path() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("RICE_CALENDAR_ICS").filter(|path| !path.is_empty()) {
        let path = PathBuf::from(path);
        return if let Ok(rest) = path.strip_prefix("~") {
            Ok(crate::file_policy::home().join(rest))
        } else {
            Ok(path)
        };
    }
    Ok(crate::config()
        .map_err(|_| ERROR)?
        .join("rice-shell/calendar.ics"))
}

fn read_events(path: &Path, now: DateTime<Utc>, limit: usize) -> Result<Value> {
    let file = File::from(
        open(
            path,
            OFlags::RDONLY | OFlags::NONBLOCK | OFlags::CLOEXEC,
            Mode::empty(),
        )
        .map_err(|error| {
            if error == rustix::io::Errno::NOENT {
                "missing"
            } else {
                ERROR
            }
        })?,
    );
    let meta = file.metadata().map_err(|_| ERROR)?;
    if !meta.is_file() || meta.len() > MAX_BYTES {
        return Err(ERROR);
    }
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| ERROR)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(ERROR);
    }
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
    let source = CString::new(std::str::from_utf8(bytes).map_err(|_| ERROR)?).map_err(|_| ERROR)?;
    events(
        CALENDAR.as_ref().map_err(|error| *error)?,
        &source,
        now,
        limit,
    )
}

pub fn run() -> Value {
    input_path()
        .and_then(|path| read_events(&path, Utc::now(), MAX_OCCURRENCES))
        .unwrap_or_else(|status| json!({"status": status}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn range_changes_follow_local_time_across_dst() {
        let Ok(api) = &*CALENDAR else { return };
        let now = Utc.with_ymd_and_hms(2026, 3, 7, 0, 0, 0).single().unwrap();
        let template = concat!(
            "BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\nUID:dst\n",
            "DTSTART;TZID=America/New_York:20260307T090000\nRRULE:FREQ=DAILY;COUNT=3\nSUMMARY:Recurring\nEND:VEVENT\n",
            "BEGIN:VEVENT\nUID:dst\nRECURRENCE-ID;TZID=America/New_York;RANGE=THISAND\r\n FUTURE:20260308T090000\n",
        );
        for (change, expected) in [
            (
                "DTSTART;TZID=America/New_York:20260308T110000",
                vec![
                    "2026-03-07T14:00:00Z",
                    "2026-03-08T15:00:00Z",
                    "2026-03-09T15:00:00Z",
                ],
            ),
            ("STATUS:CANCELLED", vec!["2026-03-07T14:00:00Z"]),
        ] {
            let source =
                CString::new(format!("{template}{change}\nEND:VEVENT\nEND:VCALENDAR\n")).unwrap();
            let result = events(api, &source, now, MAX_OCCURRENCES).unwrap();
            let dates: Vec<_> = result["events"]
                .as_array()
                .unwrap()
                .iter()
                .map(|event| event["date"].as_str().unwrap())
                .collect();
            assert_eq!(dates, expected);
            assert_eq!(events(api, &source, now, 1), Err(ERROR));
        }
    }
}
