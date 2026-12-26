use serde_json::Value;

#[cold]
fn push_unicode_escape(out: &mut String, value: char) {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut units = [0; 2];
    for unit in value.encode_utf16(&mut units) {
        out.push_str("\\u");
        for shift in [12, 8, 4, 0] {
            out.push(HEX[(((*unit as u32) >> shift) & 0xf) as usize] as char);
        }
    }
}

pub fn encode(value: &Value, ascii: bool, compact: bool) -> String {
    let raw = serde_json::to_string(value).unwrap_or_else(|_| "null".into());
    let mut out = String::with_capacity(raw.len() + 32);
    let mut quoted = false;
    let mut escaped = false;
    for c in raw.chars() {
        if quoted {
            if ascii && !escaped && (!c.is_ascii() || c == '\u{7f}') {
                push_unicode_escape(&mut out, c);
            } else {
                out.push(c);
            }
            if escaped {
                escaped = false;
            } else if c == '\\' {
                escaped = true;
            } else if c == '"' {
                quoted = false;
            }
        } else if c == '"' {
            quoted = true;
            out.push(c);
        } else {
            out.push(c);
            if !compact && (c == ',' || c == ':') {
                out.push(' ');
            }
        }
    }
    out
}

use std::{
    io::{self, Read, Write},
    os::fd::{AsRawFd, FromRawFd, OwnedFd},
    process::{Command, Output, Stdio}, // SPAWNS: bounded execution of the original command-line tools
    time::{Duration, Instant},
};

// Use a pidfd so there are no polling sleeps or timer threads on quick exits.
// stdout/stderr and stdin must progress together even for multi-MiB clipboard data.
pub fn run(cmd: &mut Command, input: Option<&[u8]>, ms: u64) -> io::Result<Output> {
    if input.is_some() {
        cmd.stdin(Stdio::piped());
    }
    let mut child = cmd.spawn()?;
    let start = Instant::now();
    let mut stdout = Vec::new();
    let mut stderr = Vec::new();
    let mut data = input.unwrap_or_default();
    let result = (|| {
        // SAFETY: pidfd_open takes a live child PID and returns a newly owned fd.
        let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, child.id(), 0u32) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: pidfd_open returned a fresh descriptor owned by this process.
        let pid = unsafe { OwnedFd::from_raw_fd(fd as i32) };
        let mut exited = false;
        loop {
            if data.is_empty() {
                child.stdin.take();
            }
            if exited && child.stdout.is_none() && child.stderr.is_none() {
                break;
            }
            let remaining = Duration::from_millis(ms).saturating_sub(start.elapsed());
            if remaining.is_zero() {
                return Err(io::ErrorKind::TimedOut.into());
            }
            let pollfd = |fd, events| libc::pollfd {
                fd,
                events,
                revents: 0,
            };
            let mut fds = [
                pollfd(if exited { -1 } else { pid.as_raw_fd() }, libc::POLLIN),
                pollfd(
                    child.stdin.as_ref().map_or(-1, AsRawFd::as_raw_fd),
                    libc::POLLOUT,
                ),
                pollfd(
                    child.stdout.as_ref().map_or(-1, AsRawFd::as_raw_fd),
                    libc::POLLIN,
                ),
                pollfd(
                    child.stderr.as_ref().map_or(-1, AsRawFd::as_raw_fd),
                    libc::POLLIN,
                ),
            ];
            // SAFETY: fds is a writable array, the descriptors stay live across poll.
            let n = unsafe {
                libc::poll(
                    fds.as_mut_ptr(),
                    fds.len() as _,
                    remaining.as_millis() as i32 + 1,
                )
            };
            if n < 0 {
                let e = io::Error::last_os_error();
                if e.kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                return Err(e);
            }
            exited |= fds[0].revents != 0;
            if fds[1].revents != 0
                && let Some(pipe) = &mut child.stdin
            {
                match pipe.write(&data[..data.len().min(4096)]) {
                    Ok(n) => data = &data[n..],
                    Err(e) if e.kind() == io::ErrorKind::BrokenPipe => data = &[],
                    Err(e) => return Err(e),
                }
            }
            fn drain(pipe: &mut Option<impl Read>, buf: &mut Vec<u8>) -> io::Result<()> {
                if let Some(r) = pipe {
                    let mut chunk = [0; 16384];
                    let n = r.read(&mut chunk)?;
                    if n == 0 {
                        pipe.take();
                    }
                    buf.extend_from_slice(&chunk[..n]);
                }
                Ok(())
            }
            if fds[2].revents != 0 {
                drain(&mut child.stdout, &mut stdout)?;
            }
            if fds[3].revents != 0 {
                drain(&mut child.stderr, &mut stderr)?;
            }
        }
        child.wait()
    })();
    if result.is_err() {
        let _ = child.kill();
        let _ = child.wait();
    }
    Ok(Output {
        status: result?,
        stdout,
        stderr,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn matches_python_spacing_and_ascii() {
        assert_eq!(
            encode(&serde_json::json!({"x":"Tiếng 📁"}), true, false),
            r#"{"x": "Ti\u1ebfng \ud83d\udcc1"}"#
        );
    }
}
