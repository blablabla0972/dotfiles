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
TOOL = os.environ.get("RUST_ANYTHING", "rust-anything")


def verify(unit, home):
    crate = RUST / unit
    manifest = json.loads((crate / "rust-anything.json").read_text())
    repo = (crate / manifest["root"]).resolve()
    if manifest["kind"] != "standalone" or not (repo / manifest["unit"]).is_file():
        raise ValueError(f"Invalid standalone manifest for {unit}")
    env = dict(os.environ, CARGO_HOME=os.environ.get("CARGO_HOME", str(Path.home() / ".cargo")),
               RUSTUP_HOME=os.environ.get("RUSTUP_HOME", str(Path.home() / ".rustup")),
               HOME=str(home), XDG_RUNTIME_DIR=str(home), XDG_STATE_HOME=str(home / "state"),
               XDG_CONFIG_HOME=str(home / "config"), XDG_DATA_HOME=str(home / "data"),
               XDG_CACHE_HOME=str(home / "cache"), CARGO_BUILD_JOBS="4",
               DBUS_SYSTEM_BUS_ADDRESS="unix:path=" + str(home / "no-system-bus"),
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
        run(TOOL, "app", "record", repo, "--name", name, "--inputs", repo / "inputs.jsonl",
            "--", "python3", manifest["unit"], stdout=subprocess.DEVNULL)
        recorded = json.loads((repo / "rust/app-cases/rust-anything.cases.json").read_text())["cases"]
        expected = json.loads((repo / "expected.json").read_text())["cases"]
        if recorded != expected:
            raise ValueError(f"{unit} case drift: " + ", ".join(sorted(
                k for k in recorded.keys() | expected.keys() if recorded.get(k) != expected.get(k))))
    if unit == "hotspot":
        env["DBUS_SYSTEM_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]
    run(TOOL, "app", "replay", repo)
    run(TOOL, "gate", crate)


def main():
    units = sys.argv[1:] or ["telemetry", "clipboard", "launcher", "hotspot"]
    for unit in units:
        if unit not in ("telemetry", "clipboard", "launcher", "hotspot"):
            raise ValueError(unit)
        if unit == "hotspot":
            if not os.environ.get("RICE_PROOF_BUS"):
                subprocess.run(["dbus-run-session", "--", sys.executable, "-B", __file__, unit],
                               env=dict(os.environ, RICE_PROOF_BUS="1"), check=True)
                continue
            parity.DBusGMainLoop(set_as_default=True)
            bus = parity.dbus.SessionBus()
            bus.request_name(parity.NM)
            parity.SSID = "Rice-Hotspot"
            net = parity.Network(bus, parity.BASE)
            net.bus = bus
            net.reset("off")
            loop = parity.GLib.MainLoop()
            threading.Thread(target=loop.run, daemon=True).start()
        with tempfile.TemporaryDirectory(prefix="rice-proof-") as directory:
            verify(unit, Path(directory))


if __name__ == "__main__":
    main()
