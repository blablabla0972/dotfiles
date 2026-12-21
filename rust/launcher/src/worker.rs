use std::{
    io::{self, Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::process::CommandExt,
    },
    process::{Command, Stdio},
    sync::atomic::{AtomicI32, Ordering},
    time::{Duration, Instant},
};

// Wake poll on stdin or a renderer. All cleanup runs outside the signal handler.
static WAKE: AtomicI32 = AtomicI32::new(-1);
static SIGNAL: AtomicI32 = AtomicI32::new(0);
extern "C" fn stop(sig: i32) {
    SIGNAL.store(sig, Ordering::Relaxed);
    let one = 1u64;
    // SAFETY: write is async-signal-safe. The eventfd is nonblocking and one is live.
    unsafe {
        libc::write(WAKE.load(Ordering::Relaxed), (&one as *const u64).cast(), 8);
    }
}
pub fn cancelled() -> bool {
    SIGNAL.load(Ordering::Relaxed) != 0
}

fn ready(fd: i32, end: Option<Instant>) -> io::Result<()> {
    let mut fds = [fd, WAKE.load(Ordering::Relaxed)].map(|fd| libc::pollfd {
        fd,
        events: libc::POLLIN,
        revents: 0,
    });
    loop {
        let ms = match end {
            None => -1,
            Some(t) => {
                t.checked_duration_since(Instant::now())
                    .ok_or(io::ErrorKind::TimedOut)?
                    .as_millis() as i32
                    + 1
            }
        };
        // SAFETY: both entries are initialized, and their descriptors remain open.
        let n = unsafe { libc::poll(fds.as_mut_ptr(), 2, ms) };
        if cancelled() {
            return Err(io::ErrorKind::Interrupted.into());
        }
        if n > 0 {
            return Ok(());
        }
        if n == 0 {
            return Err(io::ErrorKind::TimedOut.into());
        }
        let err = io::Error::last_os_error();
        if err.kind() != io::ErrorKind::Interrupted {
            return Err(err);
        }
    }
}

// Drain output while the child is running. Stop a provider after enough usable
// entries even if it keeps writing ignored or duplicate paths.
pub fn pump(cmd: &mut Command, ms: u64, mut consume: impl FnMut(&[u8]) -> bool) -> io::Result<i32> {
    let end = Instant::now() + Duration::from_millis(ms);
    let mut child = cmd
        .process_group(0)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let outcome = (|| {
        let mut pipe = child.stdout.take().ok_or(io::ErrorKind::BrokenPipe)?;
        let mut buf = [0; 65536];
        loop {
            ready(pipe.as_raw_fd(), Some(end))?;
            let n = pipe.read(&mut buf)?;
            if n == 0 {
                break;
            }
            if !consume(&buf[..n]) {
                return Err(io::ErrorKind::FileTooLarge.into());
            }
        }
        // A tool can close stdout and then hang. Keep the same deadline for wait.
        // SAFETY: the child is ours and has not been reaped.
        let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, child.id(), 0u32) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: pidfd_open succeeded and returned a fresh descriptor.
        let pid = unsafe { OwnedFd::from_raw_fd(fd as i32) };
        ready(pid.as_raw_fd(), Some(end))?;
        Ok(child.wait()?.code().unwrap_or(-1))
    })();
    if outcome.is_err() {
        // SAFETY: the unreaped child leads its private process group.
        unsafe {
            libc::kill(-(child.id() as i32), libc::SIGKILL);
        }
        let _ = child.wait();
    }
    outcome
}

pub fn capture(cmd: &mut Command, ms: u64, limit: usize) -> io::Result<(Vec<u8>, i32)> {
    let mut data = Vec::new();
    if limit != usize::MAX {
        cmd.env("LC_ALL", "C");
    }
    let status = pump(cmd, ms, |chunk| {
        if chunk.len() > limit - data.len() {
            return false;
        }
        data.extend_from_slice(chunk);
        true
    });
    match status {
        Ok(code) => Ok((data, code)),
        Err(e) if e.kind() == io::ErrorKind::TimedOut => {
            if limit != usize::MAX {
                data.clear()
            }
            Ok((data, -1))
        }
        Err(e) if e.kind() == io::ErrorKind::FileTooLarge => Ok((vec![], 1)),
        Err(e) => Err(e),
    }
}

fn serve(quick: bool, stream: bool) -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let mut buf = [0; 8192];
    let mut line = Vec::new();
    let mut leased = None;
    loop {
        ready(input.as_raw_fd(), None)?;
        let n = input.read(&mut buf)?;
        if leased.is_some() && n > 0 {
            continue;
        }
        if n == 0 && line.is_empty() {
            break;
        }
        // readline returns a final unterminated request at EOF.
        let bytes = if n == 0 { b"\n".as_slice() } else { &buf[..n] };
        for part in bytes.split_inclusive(|b| *b == b'\n') {
            if line.len() < 4 * 76000 {
                line.extend_from_slice(part)
            }
            if n != 0 && !part.ends_with(b"\n") {
                continue;
            }
            let response = std::str::from_utf8(&line)
                .ok()
                .filter(|s| s.trim_end_matches('\n').chars().count() < 76000)
                .and_then(|s| serde_json::from_str(s).ok())
                .map(|r| super::handle(r, quick, &mut leased))
                .unwrap_or_else(super::unavailable);
            if cancelled() {
                return Ok(());
            }
            writeln!(output, "{}", rice_io::encode(&response, true, false))?;
            output.flush()?;
            line.clear();
            if response.get("mediaPath").is_some() {
                break;
            }
            leased = None;
            if !stream {
                return Ok(());
            }
        }
        if n == 0 {
            break;
        }
    }
    Ok(())
}

pub fn run() {
    // SAFETY: eventfd returns an owned fd. The handler only touches atomics and write().
    let fd = unsafe { libc::eventfd(0, libc::EFD_CLOEXEC | libc::EFD_NONBLOCK) };
    if fd < 0 {
        std::process::exit(1)
    }
    WAKE.store(fd, Ordering::Relaxed);
    // SAFETY: stop has the POSIX handler ABI and stays valid until process exit.
    unsafe {
        libc::signal(libc::SIGTERM, stop as *const () as usize);
        libc::signal(libc::SIGINT, stop as *const () as usize);
    }
    let has = |flag: &str| std::env::args_os().skip(1).any(|x| x == flag);
    let result = if has("--lock-state") {
        let locked = super::lock();
        if cancelled() {
            Ok(())
        } else {
            writeln!(io::stdout(), "{}", locked)
        }
    } else {
        serve(has("--quick-look"), has("--stream"))
    };
    match SIGNAL.load(Ordering::Relaxed) {
        libc::SIGINT => {
            // SAFETY: restore default delivery after dropping snapshots and reaping children.
            unsafe {
                libc::signal(libc::SIGINT, libc::SIG_DFL);
                libc::raise(libc::SIGINT);
            }
        }
        libc::SIGTERM => std::process::exit(130),
        _ if result.is_err() => std::process::exit(1),
        _ => {}
    }
}
