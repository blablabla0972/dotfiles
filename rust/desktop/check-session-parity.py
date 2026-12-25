"""Compare session restore with the Python reference using isolated Hyprland commands."""

from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import runpy
import socket
import subprocess
import sys

CAPTURE = runpy.run_path(str(Path(__file__).with_name("check-session.py")))
REFERENCE = CAPTURE["REFERENCE"]


def tool(bindir, name, body):
    path = bindir / name
    path.write_text(body)
    path.chmod(0o700)


def setup(home):
    runtime = home / "run/hypr/login"
    runtime.mkdir(parents=True)
    state = home / "state/rice-session-restore"
    state.mkdir(mode=0o700, parents=True)
    prefs = home / "config/rice-settings/preferences.json"
    prefs.parent.mkdir(parents=True)
    prefs.write_bytes(CAPTURE["OPT_IN"])
    (home / "bin").mkdir()
    env = {**os.environ, "HOME": str(home), "PATH": f"{home}/bin:/usr/bin",
           "XDG_CONFIG_HOME": str(home / "config"), "XDG_RUNTIME_DIR": str(home / "run"),
           "XDG_STATE_HOME": str(home / "state"), "XDG_DATA_HOME": str(home / "data"),
           "XDG_DATA_DIRS": str(home / "unused"), "HYPRLAND_INSTANCE_SIGNATURE": "login"}
    return env, state, runtime


def run(command, env, *args):
    result = subprocess.run([*command, *args], env=env, capture_output=True, timeout=15)
    assert result.returncode == 0, (command[-1], args, result.stderr)


def checkpoint_modes(home, command):
    env, state, runtime = setup(home)
    source = home / "capture.tsv"
    source.write_bytes(CAPTURE["capture"]("login"))
    tool(home / "bin", "hyprctl", "#!/bin/sh\n/usr/bin/cat \"$HOME/capture.tsv\"\n")
    run(command, env, "--checkpoint")
    checkpoint = (state / "latest.tsv").read_bytes()
    old = b"rice-session-v1\tlast\nM\tDP-1\t1\t1\t\nW\tEditor\t0\t1\tDP-1\t14\t48\t800\t600\t0\t0\t0\t0\n"
    (state / "latest.tsv").write_bytes(old)
    run(command, env, "--prepare")
    assert (state / "latest.tsv").read_bytes() == checkpoint
    assert (state / "previous.tsv").read_bytes() == old
    owner = runtime / "rice-session.prepared"
    pid, start = map(int, owner.read_text().split())
    assert pid == os.getpid() and start > 0
    source.write_bytes(b"invalid")
    run(command, env, "--checkpoint")
    run(command, env, "--cancel")
    assert not owner.exists()
    run(command, env, "--skip")
    assert owner.exists() and (state / "skip-once").read_text() == "login"
    run(command, env, "--cancel")
    assert not owner.exists() and not (state / "skip-once").exists()
    return checkpoint


def restore(home, command, vanished):
    env, state, runtime = setup(home)
    env["RICE_FIXTURE_VANISHED"] = str(int(vanished))
    data = home / "data/applications"
    data.mkdir(parents=True)
    (data / "RiceParity.desktop").write_text(
        "[Desktop Entry]\nName=Rice Parity\nType=Application\nExec=/usr/bin/true\nStartupWMClass=RiceParity\n")
    fingerprint = 2166136261
    for byte in b"saved display":
        fingerprint = (fingerprint ^ byte) * 16777619 & 0xffffffff
    # A different display still occupies DP-1. The saved window belongs on DP-2.
    payload = (f"M\tDP-1\t1\t1\t\t1920\t1080\t{fingerprint}\n"
               "W\tRiceParity\t0\t2\tDP-1\t14\t48\t800\t600\t1\t0\t0\t0\t0\t\n")
    checksum = sha256(f"last\n{payload}".encode()).hexdigest()
    snapshot = f"rice-session-v2\tlast\t{checksum}\n{payload}"
    (state / "latest.tsv").write_text(snapshot)
    tool(home / "bin", "uwsm", r"""#!/usr/bin/python3
import json, os, sys
from pathlib import Path
assert sys.argv[1:5] == ["app", "-t", "service", "-u"]
assert sys.argv[6:] == ["--", "RiceParity.desktop"]
root = Path(os.environ["HOME"])
(root / "unit").write_text(sys.argv[5])
if os.environ["RICE_FIXTURE_VANISHED"] == "0":
    (root / "clients").write_text(json.dumps([dict(
        address="0x123", stableId="abc", pid=421, mapped=True, xwayland=False,
        initialClass="RiceParity", initialTitle="title", monitor=0,
        workspace=dict(address="1"), **{"class":"RiceParity"})]))
""")
    tool(home / "bin", "systemctl", r"""#!/usr/bin/python3
import os, sys
from pathlib import Path
if "xdg-desktop-autostart.target" in sys.argv:
    print("Id=xdg-desktop-autostart.target\nActiveState=active\nSourcePath=\nJob=")
else:
    assert sys.argv[3] == (Path(os.environ["HOME"]) / "unit").read_text()
    if os.environ["RICE_FIXTURE_VANISHED"] == "1":
        sys.exit(1)
    print(421)
""")
    tool(home / "bin", "hyprctl", r"""#!/usr/bin/python3
import json, os, sys
from pathlib import Path
root = Path(os.environ["HOME"])
clients = root / "clients"
if sys.argv[1:] == ["-j", "clients"]:
    print(clients.read_text() if clients.exists() else "[]")
elif sys.argv[1:] == ["-j", "monitors"]:
    print(json.dumps([
        dict(name="DP-1", id=0, description="other display", disabled=False, mirrorOf="none", focused=True),
        dict(name="DP-2", id=1, description="saved display", disabled=False, mirrorOf="none", focused=False),
    ]))
elif sys.argv[1] == "eval":
    assert all(value in sys.argv[2] for value in ('address:0x123', 'abc', '421', '"DP-2"', 'follow=false'))
    (root / "placed").touch()
    windows = json.loads(clients.read_text())
    windows[0].update(workspace={"address":"2"}, monitor=1)
    clients.write_text(json.dumps(windows))
    print("ok")
else:
    sys.exit(1)
""")
    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(str(runtime / ".socket2.sock"))
        listener.listen()
        run(command, env)
    assert (home / "unit").is_file()
    assert (home / "placed").is_file() == (not vanished)
    assert (state / "latest.tsv").read_text() == snapshot
    report = (runtime / "rice-session-restore.lock").read_text().splitlines()
    guard = runtime / "rice-session.incomplete"
    assert guard.exists() == vanished
    if vanished:
        assert guard.read_text() == "pending" and "partial" in report
    else:
        assert report == ["started", "no-layout"]
    return report


if __name__ == "__main__":
    binary = Path(sys.argv[1]).resolve()
    py = [sys.executable, "-B", REFERENCE]
    rs = [binary, "session-restore"]
    with TemporaryDirectory(prefix="rice-parity-") as directory:
        root = Path(directory)
        CAPTURE["compare"](root, binary, REFERENCE)
        assert checkpoint_modes(root / "p", py) == checkpoint_modes(root / "r", rs)
        for vanished in (False, True):
            assert restore(root / f"p{int(vanished)}", py, vanished) == restore(
                root / f"r{int(vanished)}", rs, vanished)
