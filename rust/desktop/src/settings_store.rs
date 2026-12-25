use rustix::fs::{FlockOperation, Mode, OFlags, flock, mkdirat, open, openat};
use serde::de::{self, Deserializer, MapAccess, SeqAccess, Visitor};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::ffi::OsStr;
use std::fs::{DirBuilder, File, Metadata};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{DirBuilderExt, MetadataExt};
use std::path::{Path, PathBuf};

pub const LIMIT: usize = 65_536;
const DIRECTORY: OFlags = OFlags::RDONLY
    .union(OFlags::DIRECTORY)
    .union(OFlags::CLOEXEC);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Issue {
    Invalid(&'static str),
    Conflict,
}

pub type Result<T> = std::result::Result<T, Issue>;

impl From<io::Error> for Issue {
    fn from(_: io::Error) -> Self {
        Self::Invalid("unsafe_file")
    }
}

impl From<rustix::io::Errno> for Issue {
    fn from(_: rustix::io::Errno) -> Self {
        Self::Invalid("unsafe_file")
    }
}

#[derive(PartialEq, Eq)]
pub enum Member {
    Missing,
    Data(Vec<u8>),
    Oversized(String),
}

impl Member {
    pub fn revision(&self) -> String {
        match self {
            Self::Missing => "missing".to_owned(),
            Self::Data(data) => sha256(data),
            Self::Oversized(revision) => revision.clone(),
        }
    }

    pub fn bytes(&self) -> Result<Option<&[u8]>> {
        match self {
            Self::Missing => Ok(None),
            Self::Data(data) => Ok(Some(data)),
            Self::Oversized(_) => Err(Issue::Invalid("too_large")),
        }
    }
}

pub(crate) fn sha256(data: &[u8]) -> String {
    Sha256::digest(data)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn oversized(info: &Metadata) -> Member {
    let ns = |sec: i64, subsec: i64| i128::from(sec) * 1_000_000_000 + i128::from(subsec);
    let key = format!(
        "({}, {}, {}, {}, {})",
        info.dev(),
        info.ino(),
        info.len(),
        ns(info.mtime(), info.mtime_nsec()),
        ns(info.ctime(), info.ctime_nsec())
    );
    Member::Oversized(sha256(key.as_bytes()))
}

fn require_owner(info: &Metadata, private: bool) -> Result<()> {
    if info.uid() != rustix::process::getuid().as_raw() || (private && info.mode() & 0o077 != 0) {
        return Err(Issue::Invalid("unsafe_file"));
    }
    Ok(())
}

pub fn open_store(create: bool) -> Result<Option<File>> {
    let base = crate::config().map_err(|_| Issue::Invalid("unsafe_file"))?;
    if !base.is_absolute() {
        return Err(Issue::Invalid("unsafe_file"));
    }
    if create {
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&base)?;
    }
    let root = match open(&base, DIRECTORY | OFlags::NOFOLLOW, Mode::empty()) {
        Ok(fd) => File::from(fd),
        Err(rustix::io::Errno::NOENT) => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    require_owner(&root.metadata()?, false)?;
    if create {
        match mkdirat(&root, "rice-settings", Mode::RUSR | Mode::WUSR | Mode::XUSR) {
            Ok(()) | Err(rustix::io::Errno::EXIST) => {}
            Err(error) => return Err(error.into()),
        }
    }
    match openat(
        &root,
        "rice-settings",
        DIRECTORY | OFlags::NOFOLLOW,
        Mode::empty(),
    ) {
        Ok(fd) => {
            let directory = File::from(fd);
            require_owner(&directory.metadata()?, true)?;
            Ok(Some(directory))
        }
        Err(rustix::io::Errno::NOENT) => Ok(None),
        Err(error) => Err(error.into()),
    }
}

pub fn open_external(path: &Path) -> Result<File> {
    Ok(File::from(open(path, DIRECTORY, Mode::empty())?))
}

pub fn lock(directory: &File, name: &str) -> Result<File> {
    let file = File::from(openat(
        directory,
        name,
        OFlags::CREATE | OFlags::RDWR | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::RUSR | Mode::WUSR,
    )?);
    let info = file.metadata()?;
    require_owner(&info, true)?;
    if !info.is_file() {
        return Err(Issue::Invalid("unsafe_file"));
    }
    match flock(&file, FlockOperation::NonBlockingLockExclusive) {
        Ok(()) => Ok(file),
        Err(rustix::io::Errno::WOULDBLOCK) => Err(Issue::Invalid("busy")),
        Err(error) => Err(error.into()),
    }
}

pub fn read(
    directory: Option<&File>,
    name: &OsStr,
    private: bool,
    allow_oversized: bool,
) -> Result<Member> {
    let Some(directory) = directory else {
        return Ok(Member::Missing);
    };
    let file = match openat(
        directory,
        name,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    ) {
        Ok(fd) => File::from(fd),
        Err(rustix::io::Errno::NOENT) => return Ok(Member::Missing),
        Err(error) => return Err(error.into()),
    };
    let info = file.metadata()?;
    require_owner(&info, private)?;
    if !info.is_file() || info.nlink() != 1 {
        return Err(Issue::Invalid("unsafe_file"));
    }
    if info.len() > LIMIT as u64 {
        return if allow_oversized {
            Ok(oversized(&info))
        } else {
            Err(Issue::Invalid("too_large"))
        };
    }
    let mut data = Vec::new();
    (&file).take(LIMIT as u64 + 1).read_to_end(&mut data)?;
    if data.len() > LIMIT {
        let info = file.metadata()?;
        return if allow_oversized && info.len() > LIMIT as u64 {
            Ok(oversized(&info))
        } else {
            Err(Issue::Invalid("too_large"))
        };
    }
    Ok(Member::Data(data))
}

pub fn write(
    directory: &File,
    name: &OsStr,
    data: &[u8],
    expected: &Member,
    create_only: bool,
) -> Result<()> {
    if data.len() > LIMIT {
        return Err(Issue::Invalid("too_large"));
    }
    // The descriptor keeps temp files and renames in the directory that owns the lock.
    let base = PathBuf::from(format!("/proc/self/fd/{}", directory.as_raw_fd()));
    let mut staged = tempfile::Builder::new()
        .prefix(".stage-")
        .tempfile_in(&base)?;
    staged.write_all(data)?;
    staged.as_file().sync_all()?;
    let destination = base.join(name);
    if create_only {
        staged.persist_noclobber(destination).map_err(|error| {
            if error.error.kind() == io::ErrorKind::AlreadyExists {
                Issue::Invalid("destination_exists")
            } else {
                error.error.into()
            }
        })?;
    } else {
        if &read(
            Some(directory),
            name,
            true,
            matches!(expected, Member::Oversized(_)),
        )? != expected
        {
            return Err(Issue::Conflict);
        }
        staged
            .persist(destination)
            .map_err(|error| Issue::from(error.error))?;
    }
    directory.sync_all()?;
    if read(Some(directory), name, true, false)?.bytes()? != Some(data) {
        return Err(Issue::Conflict);
    }
    Ok(())
}

struct UniqueKeys;
impl<'de> serde::Deserialize<'de> for UniqueKeys {
    fn deserialize<D: Deserializer<'de>>(decoder: D) -> std::result::Result<Self, D::Error> {
        struct Check;
        impl<'de> Visitor<'de> for Check {
            type Value = UniqueKeys;
            fn expecting(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                formatter.write_str("JSON with distinct keys")
            }
            fn visit_map<M: MapAccess<'de>>(
                self,
                mut map: M,
            ) -> std::result::Result<Self::Value, M::Error> {
                let mut keys = HashSet::new();
                while let Some(key) = map.next_key::<String>()? {
                    if !keys.insert(key) {
                        return Err(de::Error::custom("duplicate key"));
                    }
                    map.next_value::<UniqueKeys>()?;
                }
                Ok(UniqueKeys)
            }
            fn visit_seq<S: SeqAccess<'de>>(
                self,
                mut seq: S,
            ) -> std::result::Result<Self::Value, S::Error> {
                while seq.next_element::<UniqueKeys>()?.is_some() {}
                Ok(UniqueKeys)
            }
            fn visit_bool<E>(self, _: bool) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
            fn visit_i64<E>(self, _: i64) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
            fn visit_u64<E>(self, _: u64) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
            fn visit_f64<E>(self, _: f64) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
            fn visit_str<E>(self, _: &str) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
            fn visit_unit<E>(self) -> std::result::Result<Self::Value, E> {
                Ok(UniqueKeys)
            }
        }
        decoder.deserialize_any(Check)
    }
}

pub fn parse(data: &[u8]) -> Result<Value> {
    if data.len() > LIMIT {
        return Err(Issue::Invalid("too_large"));
    }
    let data = data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data);
    serde_json::from_slice::<UniqueKeys>(data).map_err(|_| Issue::Invalid("invalid_document"))?;
    serde_json::from_slice(data).map_err(|_| Issue::Invalid("invalid_document"))
}

pub fn encode(document: &Value) -> Vec<u8> {
    use std::fmt::Write as _;
    let mut encoded = String::new();
    for ch in serde_json::to_string_pretty(document)
        .expect("serializable settings")
        .chars()
    {
        if ch < '\u{7f}' {
            encoded.push(ch);
        } else {
            for unit in ch.encode_utf16(&mut [0; 2]) {
                write!(&mut encoded, "\\u{unit:04x}").expect("writing settings string");
            }
        }
    }
    encoded.push('\n');
    encoded.into_bytes()
}
