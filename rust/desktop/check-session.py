"""Compare the installed Rust shutdown capture with session-restore.py."""

from contextlib import ExitStack
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote
import fcntl
import json
import os
import shutil
import stat
import subprocess
import sys
import time


ROOT = Path(__file__).resolve().parents[2]
REFERENCE = ROOT / "config/hypr/scripts/session-restore.py"
OPT_IN = b'{"version":1,"ui":{"automaticSessionRestore":true}}'


def capture(signature="current", *, app="Editor", pid=-1, width="800"):
    return (
        f"rice-capture-v2\t{signature}\n"
        "M\tDP-1\t1\t1\tspecial:tools\t1920\t1080\t123\n"
        f"W\t{app}\t4294967295\tname:projet%20été\tDP-1\t14\t48\t{width}\t600\t0\t0\t0\t0\t1\t{pid}\n"
        "end\t2\n"
    ).encode()


def compare(root, binary, reference):
    commands = ([sys.executable, "-B", reference, "--capture"], [binary, "session-capture"])
    roots = [root / name for name in ("python", "rust")]
    states = [path / "state/rice-session-restore" for path in roots]
    runtimes = [path / "runtime/hypr/current" for path in roots]
    prefs = [path / "config/rice-settings/preferences.json" for path in roots]
    for preference, runtime in zip(prefs, runtimes, strict=True):
        preference.parent.mkdir(parents=True)
        preference.write_bytes(OPT_IN)
        runtime.mkdir(parents=True)

    def run(raw, code=0, *, signature="current", home=None):
        observed = []
        for command, prefix in zip(commands, roots, strict=True):
            env = {
                "HOME": str(home or prefix),
                "PATH": "",
                "HYPRLAND_INSTANCE_SIGNATURE": signature,
                "XDG_CONFIG_HOME": str(prefix / "config"),
                "XDG_RUNTIME_DIR": str(prefix / "runtime"),
                "XDG_STATE_HOME": str(prefix / "state"),
            }
            result = subprocess.run(command, env=env, input=raw, capture_output=True, timeout=2)
            observed.append((result.returncode, result.stdout, result.stderr))
        assert observed[0][0] == code and observed[0] == observed[1], observed
        for state in states:
            assert not list(state.glob(".session-*"))
        return observed[0][2]

    def snapshot(name, expected):
        for state in states:
            path = state / name
            assert path.read_bytes() == expected
            assert stat.S_IMODE(path.stat().st_mode) == 0o600

    old = b"rice-session-v1\tprevious\nM\tDP-1\t1\t1\tspecial\nW\tEditor\t0\t1\tDP-1\t14\t48\t800\t600\t0\t0\t0\t0\n"
    run(old, signature="previous")
    snapshot("latest.tsv", old)
    for state in states:
        assert stat.S_IMODE(state.stat().st_mode) == 0o700
        assert stat.S_IMODE((state / "snapshot.lock").stat().st_mode) == 0o600

    raw = capture(pid=987654321)
    run(raw)
    snapshot("previous.tsv", old)
    payload = raw.split(b"\n", 1)[1].rsplit(b"\t", 2)[0] + b"\t\n"
    checksum = sha256(b"current\n" + payload).hexdigest().encode()
    saved = b"rice-session-v2\tcurrent\t" + checksum + b"\n" + payload
    snapshot("latest.tsv", saved)
    latest_times = [(state / "latest.tsv").stat().st_mtime_ns for state in states]
    run(raw)
    assert [(state / "latest.tsv").stat().st_mtime_ns for state in states] == latest_times

    for path in states:
        (path / "previous.tsv").write_bytes(b"broken")
    run(raw)
    snapshot("previous.tsv", saved)
    for path in states:
        (path / "latest.tsv").write_bytes(saved.replace(b"\t800\t", b"\t801\t"))
        (path / "previous.tsv").write_bytes(old)
        (path / "previous.tsv").chmod(0o600)
    run(raw)
    snapshot("previous.tsv", old)

    for invalid in (
        raw[:-4], raw.replace(b"end\t2", b"end\t1"), capture("unrelated"), capture(width="0"),
        raw.replace(b"special:tools", b"1"), raw.replace(b"projet", b"%FF"), b"\xff",
        raw.replace(b"\t800\t", b"\t-9223372036854775808\t"),
        raw.replace(b"DP-1\t14", b"unknown\t14"), raw + b"x" * 262_144,
        raw.replace(b"end\t2", b"\n".join((raw.splitlines()[2], b"end\t3"))),
    ):
        run(invalid, 1)
        snapshot("latest.tsv", saved)
    run(raw.split(b"W\t", 1)[0] + b"end\t1\n")
    snapshot("latest.tsv", saved)

    for marker in ("rice-session.prepared", "rice-session.incomplete"):
        for runtime in runtimes:
            (runtime / marker).write_bytes(b"pending")
        run(b"unsealed")
        snapshot("latest.tsv", saved)
        for runtime in runtimes:
            (runtime / marker).unlink()
    with ExitStack() as stack:
        for state in states:
            lock = stack.enter_context((state / "snapshot.lock").open("rb"))
            fcntl.flock(lock, fcntl.LOCK_SH)
        assert run(raw, 1) == b"Rice session skipped (BlockingIOError)\n"

    for state in states:
        state.chmod(0o755)
    run(raw, 1)
    for state in states:
        state.chmod(0o700)
        lock = state / "snapshot.lock"
        lock.unlink()
        lock.symlink_to(state / "latest.tsv")
    run(raw, 1)
    for state in states:
        (state / "snapshot.lock").unlink()
    snapshot("latest.tsv", saved)

    for preference in prefs:
        preference.write_bytes(OPT_IN.replace(b"true", b"1"))
    run(b"unsealed")
    snapshot("latest.tsv", saved)
    for preference in prefs:
        preference.write_bytes(OPT_IN.replace(b'"version":1', b'"version":1.0'))
    run(capture("màn-hình", width="٨_٠٠"), signature="màn-hình")
    run(capture("\u0345"), 1, signature="\u0345")

    home = root / "home"
    cwd = home / "dự án; test"
    cwd.mkdir(parents=True)
    terminal = home / "alacritty"
    shutil.copy("/usr/bin/bash", terminal)
    with subprocess.Popen(
        [terminal, "--noprofile", "--norc", "-c", "exec 3<&0; /usr/bin/bash -c 'read -r <&3' & wait"],
        stdin=subprocess.PIPE, cwd=cwd, env={"PATH": "/usr/bin"},
    ) as child:
        try:
            proc = Path(f"/proc/{child.pid}/task/{child.pid}/children")
            deadline = time.monotonic() + 2
            while True:
                children = proc.read_text().split()
                if len(children) == 1 and Path(f"/proc/{children[0]}/exe").readlink().name == "bash":
                    break
                assert time.monotonic() < deadline, "test shell failed to start"
                time.sleep(0.01)
            run(capture(app="Alacritty", pid=child.pid), home=home)
            for state in states:
                sealed = (state / "latest.tsv").read_bytes()
                row = sealed.splitlines()[-1].split(b"\t")
                assert len(row) == 15 and row[-1] == quote(str(cwd)).encode()
            run(capture(app="foot", pid=child.pid), home=home)
            assert (states[0] / "latest.tsv").read_bytes().endswith(b"\t1\t\n")
        finally:
            child.stdin.close()
            child.wait(timeout=2)



if __name__ == "__main__":
    binary = Path(sys.argv[1]).resolve()
    with TemporaryDirectory() as temporary:
        root = Path(temporary)
        compare(root, binary, REFERENCE)
