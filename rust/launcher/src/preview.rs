use super::*;
use base64::{Engine, engine::general_purpose::STANDARD};
use std::{
    io::Write,
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    time::{Duration, Instant},
};
use tempfile::{Builder, TempDir};

const MEDIA_MAX: u64 = 256 * 1024 * 1024;
// The directory must be removed before the slot lock is released.
pub struct Lease {
    dir: TempDir,
    _lock: File,
}

fn private(m: &Metadata) -> bool {
    // SAFETY: getuid has no arguments and never fails.
    // SAFETY: getuid has no pointer arguments and cannot violate memory safety.
    m.is_dir() && m.uid() == unsafe { libc::getuid() } && m.mode() & 0o077 == 0
}
fn slot() -> io::Result<Lease> {
    let runtime = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap_or_default());
    if !runtime.is_absolute() || !private(&runtime.symlink_metadata()?) {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    for n in 0..2 {
        let p = runtime.join(format!("rice-quick-look-{n}"));
        if let Err(e) = fs::DirBuilder::new().mode(0o700).create(&p)
            && e.kind() != io::ErrorKind::AlreadyExists
        {
            return Err(e);
        }
        let Ok(lock) = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW)
            .open(&p)
        else {
            continue;
        };
        if !private(&lock.metadata()?) || lock.try_lock().is_err() {
            continue;
        }
        // Reclaim only the named regular media files in a stale, real directory.
        for entry in fs::read_dir(&p)? {
            let old = entry?;
            let name = old.file_name();
            if !name
                .to_string_lossy()
                .strip_prefix("source-")
                .is_some_and(|s| s.chars().count() == 8)
                || !old.file_type()?.is_dir()
            {
                continue;
            }
            for file in fs::read_dir(old.path())? {
                let file = file?;
                if file.file_name().as_encoded_bytes().starts_with(b"media.")
                    && file.file_type()?.is_file()
                {
                    fs::remove_file(file.path())?
                }
            }
            fs::remove_dir(old.path())?;
        }
        let dir = Builder::new()
            .prefix("source-")
            .rand_bytes(8)
            .permissions(fs::Permissions::from_mode(0o700))
            .tempdir_in(p)?;
        return Ok(Lease { dir, _lock: lock });
    }
    Err(io::ErrorKind::WouldBlock.into())
}

struct Source<'a> {
    path: PathBuf,
    meta: Metadata,
    request: &'a Value,
    ex: &'a [PathBuf],
}
impl Source<'_> {
    fn read<T>(&self, f: impl FnOnce(&mut File) -> io::Result<T>) -> io::Result<T> {
        let mut source = open_source(&self.path, &self.meta)?;
        let result = f(&mut source)?;
        let (path, m) = target(self.request, self.ex).ok_or(io::ErrorKind::NotFound)?;
        let v = version(&self.meta);
        if path != self.path || version(&m) != v || version(&source.metadata()?) != v {
            return Err(io::ErrorKind::NotFound.into());
        }
        Ok(result)
    }
    fn snapshot(&self, dest: &Path, ms: u64) -> io::Result<()> {
        let end = Instant::now() + Duration::from_millis(ms);
        self.read(|source| {
            let mut copy = OpenOptions::new()
                .create_new(true)
                .write(true)
                .mode(0o600)
                .open(dest)?;
            copy.set_permissions(fs::Permissions::from_mode(0o600))?;
            let mut bytes = vec![0; 1024 * 1024];
            let mut size = 0;
            loop {
                let n = source.read(&mut bytes)?;
                if n == 0 {
                    break;
                }
                if worker::cancelled() || Instant::now() >= end {
                    return Err(io::ErrorKind::TimedOut.into());
                }
                size += n as u64;
                if size > self.meta.len() {
                    return Err(io::ErrorKind::NotFound.into());
                }
                copy.write_all(&bytes[..n])?;
            }
            if size != self.meta.len() {
                return Err(io::ErrorKind::NotFound.into());
            }
            Ok(())
        })
    }

    fn render(&self, mime: &str, page: u64, result: &mut Value) -> io::Result<()> {
        let pdf = mime == "application/pdf";
        let coder = match mime {
            "image/png" => "PNG",
            "image/jpeg" => "JPEG",
            "image/webp" => "WEBP",
            "image/gif" => "GIF",
            "image/bmp" => "BMP",
            _ => "",
        };
        let missing = |bin: &str| glib::find_program_in_path(bin).is_none();
        if (pdf && (self.meta.len() > 20_000_000 || missing("pdfinfo") || missing("pdftoppm")))
            || (!pdf && (self.meta.len() > 12_000_000 || coder.is_empty() || missing("magick")))
        {
            result["error"] = json!("Preview unavailable for this file size, type or renderer");
            return Ok(());
        }
        let tmp = Builder::new()
            .prefix("rice-preview-")
            .permissions(fs::Permissions::from_mode(0o700))
            .tempdir()?;
        let input = tmp.path().join(if pdf { "input.pdf" } else { "input" });
        self.snapshot(&input, 1250)?;
        let failure = |code| {
            if code == -1 {
                "Preview timed out"
            } else {
                "Preview rendering failed"
            }
        };
        let mut cmd = Command::new(if pdf { "pdftoppm" } else { "magick" });
        if pdf {
            let (meta, status) = worker::capture(Command::new("pdfinfo").arg(&input), 700, 4096)?;
            static PAGES: LazyLock<regex::bytes::Regex> = LazyLock::new(|| {
                regex::bytes::Regex::new(r"(?m)^Pages:\s+([1-9][0-9]{0,8})[ \t]*$")
                    .expect("PDF page count")
            });
            let Some(count) = PAGES
                .captures(&meta)
                .filter(|_| status == 0)
                .and_then(|x| std::str::from_utf8(&x[1]).ok()?.parse::<u64>().ok())
            else {
                result["error"] = json!(failure(status));
                return Ok(());
            };
            if page > count {
                result["pages"] = json!(count);
                result["error"] = json!("PDF page out of range");
                return Ok(());
            }
            result["page"] = json!(page);
            result["pages"] = json!(count);
            let number = page.to_string();
            cmd.args([
                "-f",
                &number,
                "-l",
                &number,
                "-scale-to",
                "440",
                "-png",
                "-singlefile",
            ])
            .arg(&input);
        } else {
            cmd.args([
                "-limit",
                "thread",
                "1",
                "-limit",
                "memory",
                "48MiB",
                "-limit",
                "map",
                "48MiB",
                "-limit",
                "disk",
                "0",
                &format!("{coder}:{}[0]", input.display()),
                "-auto-orient",
                "-thumbnail",
                "480x360>",
                "-strip",
                "png:-",
            ]);
        }
        let (png, code) = worker::capture(&mut cmd, 1250, 650_000)?;
        if code == 0 && png.starts_with(b"\x89PNG") {
            result["image"] = json!(format!("data:image/png;base64,{}", STANDARD.encode(png)))
        } else {
            result["error"] = json!(failure(code))
        }
        Ok(())
    }
    fn media(&self, quick: bool, lease: &mut Option<Lease>, result: &mut Value) -> io::Result<()> {
        if !quick
            || env::var("RICE_EXTENDED_PREVIEW").as_deref() == Ok("0")
            || self.meta.len() > MEDIA_MAX
            || glib::find_program_in_path("ffprobe").is_none()
        {
            result["error"] = json!("Media preview unavailable for this file size or type");
            return Ok(());
        }
        let slot = slot()?;
        let path = slot.dir.path().join("media").with_extension(
            self.path
                .extension()
                .unwrap_or_default()
                .to_ascii_lowercase(),
        );
        self.snapshot(&path, 5000)?;
        let (data, status) = worker::capture(
            Command::new("ffprobe")
                .args([
                    "-v",
                    "error",
                    "-protocol_whitelist",
                    "file",
                    "-format_whitelist",
                    "wav,flac,ogg,mp3,mov,matroska,webm",
                    "-show_entries",
                    "stream=codec_type:stream_disposition=attached_pic",
                    "-of",
                    "json",
                ])
                .arg(&path),
            400,
            8192,
        )?;
        if status == 0 {
            let Ok(info) = serde_json::from_slice::<Value>(&data) else {
                *result = unavailable();
                return Ok(());
            };
            if !info.is_object() {
                *result = unavailable();
                return Ok(());
            }
            let streams = info["streams"].as_array().map_or(&[][..], Vec::as_slice);
            if streams.iter().any(|s| s.get("codec_type").is_none()) {
                *result = unavailable();
                return Ok(());
            }
            let video = streams
                .iter()
                .any(|s| s["codec_type"] == "video" && !truth(&s["disposition"]["attached_pic"]));
            if video || streams.iter().any(|s| s["codec_type"] == "audio") {
                result["mediaPath"] = json!(path);
                result["video"] = json!(video);
                *lease = Some(slot);
                return Ok(());
            }
        }
        result["error"] = json!("Media preview unavailable for this file type");
        Ok(())
    }
    fn read_preview(&self, mime: &str, result: &mut Value) -> io::Result<()> {
        self.read(|f| {
            if mime == "application/zip" {
                if self.meta.len() > 4 * 1024 * 1024 {
                    result["error"] = json!("Archive is too large to list");
                    return Ok(());
                }
                let Ok(archive) = zip::ZipArchive::new(f) else {
                    result["error"] = json!("Archive listing unavailable");
                    return Ok(());
                };
                let names: Vec<_> = archive
                    .file_names()
                    .take(48)
                    .map(|s| {
                        s.split('\0')
                            .next()
                            .unwrap_or_default()
                            .chars()
                            .take(256)
                            .map(|c| if c.is_ascii_control() { ' ' } else { c })
                            .collect::<String>()
                    })
                    .collect();
                result["text"] = json!(names.join("\n"));
                result["truncated"] = json!(archive.len() > names.len());
                return Ok(());
            }
            let mut data = Vec::new();
            f.take(LIMIT as u64 + 1).read_to_end(&mut data)?;
            if !data.contains(&0) {
                let truncated = data.len() > LIMIT;
                data.truncate(LIMIT);
                let text = match std::str::from_utf8(&data) {
                    Ok(t) => t,
                    Err(e) if truncated && e.error_len().is_none() => {
                        std::str::from_utf8(&data[..e.valid_up_to()]).unwrap_or_default()
                    }
                    _ => "",
                };
                if !text.is_empty() && !SECRET.is_match(text) {
                    result["text"] = json!(text);
                    result["truncated"] = json!(truncated)
                }
            }
            Ok(())
        })
    }
}

fn system() -> Value {
    let field = |key| {
        glib::os_info(key)
            .map(|s| s.to_string())
            .unwrap_or_default()
    };
    // SAFETY: uname writes a full utsname on success. Fields are NUL terminated.
    let mut u = std::mem::MaybeUninit::<libc::utsname>::uninit();
    // SAFETY: `u` points to writable storage for the complete `utsname` result.
    if unsafe { libc::uname(u.as_mut_ptr()) } != 0 {
        return unavailable();
    }
    // SAFETY: uname succeeded.
    let u = unsafe { u.assume_init() };
    let text = |b: &[libc::c_char]| {
        String::from_utf8_lossy(
            &b.iter()
                .take_while(|c| **c != 0)
                .map(|c| *c as u8)
                .collect::<Vec<_>>(),
        )
        .into_owned()
    };
    let session = env::var("XDG_CURRENT_DESKTOP").unwrap_or_else(|_| "Linux".into());
    json!({"text":format!("{}\nKernel {} · {}\nSession: {}",field("PRETTY_NAME"),text(&u.release),text(&u.machine),session)})
}
fn package(r: &Value) -> Value {
    let Some(name) = r["key"].as_str() else {
        return unavailable();
    };
    if name.is_empty()
        || name.starts_with('-')
        || !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"@_.+-".contains(&b))
    {
        return json!({"error":"Invalid package"});
    }
    match worker::capture(
        Command::new("pacman").args(["-Qi", "--", name]),
        700,
        usize::MAX,
    ) {
        Ok((mut bytes, 0)) => {
            bytes.truncate(LIMIT);
            json!({"text":String::from_utf8_lossy(&bytes)})
        }
        Ok(_) => json!({"error":"Package unavailable"}),
        Err(_) => unavailable(),
    }
}

fn size(n: u64) -> String {
    let mut out = n.to_string();
    let mut i = out.len();
    while i > 3 {
        i -= 3;
        out.insert(i, ',')
    }
    out
}

pub fn show(r: &Value, ex: &[PathBuf], quick: bool, lease: &mut Option<Lease>) -> Value {
    match r.get("kind") {
        None => return unavailable(),
        Some(k) if k == "system" => return system(),
        Some(k) if k == "packages" => return package(r),
        _ => {}
    }
    let page = match r.get("page") {
        None => 1,
        Some(v) => match v.as_u64().filter(|p| *p > 0) {
            Some(p) => p,
            None => return json!({"error":"Invalid preview page"}),
        },
    };
    if !r["path"].is_string() {
        return unavailable();
    }
    let missing = json!({"error":"File unavailable"});
    let Some((path, meta)) = target(r, ex) else {
        return missing;
    };
    if (!r["fileVersion"].is_null() && r["fileVersion"] != version(&meta))
        || (truth(&r["identity"]) && Some(path.as_path()) != r["path"].as_str().map(Path::new))
    {
        return missing;
    }
    let mime = if meta.is_dir() {
        "Folder".into()
    } else {
        super::mime_type(&path)
    };
    let mut result =
        json!({"detail":format!("{}\n{mime} · {} bytes",path.display(),size(meta.len()))});
    if meta.is_dir() {
        return result;
    }
    let source = Source {
        path,
        meta,
        request: r,
        ex,
    };
    let status = if mime == "application/pdf" || mime.starts_with("image/") {
        source.render(&mime, page, &mut result)
    } else if mime.starts_with("audio/")
        || mime.starts_with("video/")
        || source
            .path
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("opus"))
    {
        source.media(quick, lease, &mut result)
    } else {
        source.read_preview(&mime, &mut result)
    };
    if let Err(e) = status {
        match e.kind() {
            io::ErrorKind::NotFound => return missing,
            io::ErrorKind::TimedOut => result["error"] = json!("Preview timed out"),
            _ => result["error"] = json!("Preview unavailable"),
        }
    }
    result
}
