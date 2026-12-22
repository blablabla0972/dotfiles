"""Run the standalone rust-anything gates with private desktop fixtures."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

from hotspot import parity

RUST = Path(__file__).resolve().parent
GATE = os.environ.get("RUST_ANYTHING", "rust-anything")


def verify(unit, home, system_bus=None):
    crate = RUST / unit
    manifest = json.loads((crate / "rust-anything.json").read_text())
    repo = (crate / manifest["root"]).resolve()
    if (manifest["schema"] != "rust-anything/bridge@1" or manifest["kind"] != "standalone"
            or repo != (RUST.parent if unit == "telemetry" else crate / "proof")
            or not (repo / manifest["unit"]).is_file()):
        raise ValueError(f"Invalid standalone manifest for {unit}")
    env = dict(os.environ, CARGO_HOME=os.environ.get("CARGO_HOME", str(Path.home() / ".cargo")),
               RUSTUP_HOME=os.environ.get("RUSTUP_HOME", str(Path.home() / ".rustup")),
               HOME=str(home), XDG_RUNTIME_DIR=str(home), XDG_STATE_HOME=str(home / "state"),
               XDG_CONFIG_HOME=str(home / "config"), XDG_DATA_HOME=str(home / "data"),
               XDG_CACHE_HOME=str(home / "cache"), CARGO_BUILD_JOBS="4",
               DBUS_SYSTEM_BUS_ADDRESS=system_bus or "unix:path=" + str(home / "no-system-bus"),
               PATH=str(RUST / "clipboard/proof/bin") + os.pathsep + os.environ["PATH"])
    for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                "DBUS_SESSION_BUS_ADDRESS", "CLIPBOARD_STATE", "CLIPHIST_DB_PATH"):
        env.pop(key, None)

    def run(*args, **kwargs):
        return subprocess.run(args, env=env, cwd=RUST.parent, check=True, **kwargs)

    if unit == "clipboard":
        env["CLIPHIST_DB_PATH"] = str(home / "seed.db")
        (home / "cache").mkdir()
        for payload in (b"Hello, world.\n", "Tiếng Việt\t🔒\n".encode(), b"\x00\xff\xfe\x02",
                        base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")):
            run("cliphist", "store", input=payload)
    if unit in ("clipboard", "launcher"):
        name = "clipboard" if unit == "clipboard" else "launcher-run"
        run("rust-anything", "app", "record", repo, "--name", name, "--inputs", repo / "inputs.jsonl",
            "--", "python3", manifest["unit"], stdout=subprocess.DEVNULL)
        recorded = json.loads((repo / "rust/app-cases/rust-anything.cases.json").read_text())["cases"]
        expected = json.loads((repo / "expected.json").read_text())["cases"]
        if recorded != expected:
            raise ValueError(f"{unit} case drift: " + ", ".join(sorted(
                k for k in recorded.keys() | expected.keys() if recorded.get(k) != expected.get(k))))
    run("rust-anything", "app", "replay", repo)
    # Exercise the locked release with the stock CLI as well as the standalone gate.
    binary = RUST / "target/release" / manifest["crate_name"]
    run("cargo", "build", "--locked", "--release", "--quiet", "--manifest-path", crate / "Cargo.toml",
        "--target-dir", RUST / "target")
    run("rust-anything", "app", "replay", repo, "--build", str(binary))
    run(GATE, "gate", crate)


def verify_hotspot(home):
    address = f"unix:path={home}/bus"
    with subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address=1",
                           "--address=" + address], stdout=subprocess.PIPE, text=True) as daemon:
        try:
            if daemon.stdout.readline().split(",", 1)[0].strip() != address:
                raise RuntimeError("Private D-Bus failed to start")
            parity.DBusGMainLoop(set_as_default=True)
            bus = parity.dbus.bus.BusConnection(address)
            bus.request_name(parity.NM)
            parity.SSID = "Rice-Hotspot"
            net = parity.Network(bus, parity.BASE)
            net.bus = bus
            net.reset("off")
            loop = parity.GLib.MainLoop()
            worker = threading.Thread(target=loop.run, daemon=True)
            worker.start()
            try:
                verify("hotspot", home, address)
            finally:
                loop.quit()
                worker.join(2)
                bus.close()
        finally:
            daemon.terminate()


if __name__ == "__main__":
    units = ("telemetry", "clipboard", "launcher", "hotspot")
    for unit in sys.argv[1:] or units:
        if unit not in units:
            raise ValueError(unit)
        with tempfile.TemporaryDirectory(prefix="rice-proof-") as directory:
            if unit == "hotspot":
                verify_hotspot(Path(directory))
            else:
                verify(unit, Path(directory))
