#!/bin/bash
set -euo pipefail
# Run a rice profile inside disposable HOME, D-Bus and headless Wayland.
cd "$(dirname "$0")/.."
if [[ ${1:-} == startup ]]; then export RICE_MANAGER_RUNTIME="${XDG_RUNTIME_DIR:?}"; fi
unset HYPRLAND_INSTANCE_SIGNATURE SWAYSOCK WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY
export PYTHONDONTWRITEBYTECODE=1
export RICE_PRIVATE_GLASS_TEST=1 RICE_PRIVATE_CLIPBOARD_TEST=1 RICE_PRIVATE_OUTPUT_TEST=1
if [[ -n ${RICE_TEST_QUICKSHELL:-} ]]; then
    export PATH="$(dirname "$RICE_TEST_QUICKSHELL"):$PATH"
fi
export XDG_RUNTIME_DIR
XDG_RUNTIME_DIR="$(mktemp -d /tmp/rice-lab.XXXXXXXX)"
export HOME="$XDG_RUNTIME_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state"
export XDG_DATA_HOME="$HOME/.local/share"
export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/no-system-bus"
unset DBUS_SESSION_BUS_ADDRESS SESSION_MANAGER SSH_AUTH_SOCK QT_QPA_PLATFORMTHEME QT_QPA_PLATFORM QT_IM_MODULE GTK_IM_MODULE XMODIFIERS XAUTHORITY
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_DATA_HOME"
export WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER="${RENDERER:-pixman}" WLR_HEADLESS_OUTPUTS=1
printf '%s\n' 'output HEADLESS-1 mode 1920x1080@144Hz' 'seat seat0 fallback true' 'xwayland disable' 'output * bg #192129 solid_color' > "$XDG_RUNTIME_DIR/sway.config"
cleanup() {
    for _ in {1..30}; do
        if ! grep -Fq " $XDG_RUNTIME_DIR/" /proc/self/mountinfo; then
            rm -rf --one-file-system -- "$XDG_RUNTIME_DIR"
            return
        fi
        sleep .1
    done
    echo "Mount still active under $XDG_RUNTIME_DIR" >&2
    return 1
}
trap cleanup EXIT
# D-Bus services inherit the environment at bus startup, before Sway is ready.
export XDG_CURRENT_DESKTOP=sway XDG_SESSION_TYPE=wayland
export WAYLAND_DISPLAY=wayland-1 GDK_BACKEND=wayland
dbus-run-session -- bash -ec '
env -u WAYLAND_DISPLAY sway -c "$XDG_RUNTIME_DIR/sway.config" >"$XDG_RUNTIME_DIR/sway.log" 2>&1 &
pid=$!
trap "kill $pid 2>/dev/null || true; wait $pid || true" EXIT
for _ in {1..100}; do [[ -S "$XDG_RUNTIME_DIR/wayland-1" ]] && break; sleep .05; done
[[ -S "$XDG_RUNTIME_DIR/wayland-1" ]] || { tail -12 "$XDG_RUNTIME_DIR/sway.log"; exit 1; }
export SWAYSOCK
SWAYSOCK=$(echo "$XDG_RUNTIME_DIR"/sway-ipc.*.sock)
if [[ "${1:-}" == startup ]]; then shift; python3 tests/benchmark_startup.py "$@"; exit; fi
if [[ "${1:-}" == focused ]]; then shift; PYTHONPATH=tests python3 -m unittest -q "$@"; exit; fi
python3 tests/run_tests.py "$@"
' lab "$@"
