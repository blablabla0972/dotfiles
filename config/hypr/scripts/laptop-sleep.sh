#!/usr/bin/env bash
set -euo pipefail
power_supply_dir=${RICE_POWER_SUPPLY_DIR:-/sys/class/power_supply}
lid_closed() {
    local file
    for file in /proc/acpi/button/lid/*/state; do
        [[ -r $file && $(<"$file") =~ ^state:[[:blank:]]+closed[[:blank:]]*$ ]] || return 1
    done
}
monitors_ready() {
    timeout 2 hyprctl -j monitors | jq -e '
        type == "array" and length > 0 and all(.[];
            type == "object" and (.name | type) == "string" and (.name | length) > 0 and
            (.disabled | type) == "boolean" and
            (.disabled or (.name | test("^(eDP|LVDS|DSI|HEADLESS)-"))))' >/dev/null
}
battery_discharging() {
    local status="$power_supply_dir/BAT0/status"
    [[ -r $status && $(<"$status") == Discharging ]]
}
case ${1:-} in
    battery) battery_discharging || exit 0 ;;
    idle|lid) ;;
    *) exit 2 ;;
esac

exec 8>"${XDG_RUNTIME_DIR:?}/rice-sleep.lock"
flock -n 8 || exit 0
locked() { timeout 1 hyprctl -j locked | jq -e '.locked == true' >/dev/null; }
if ! locked; then
    # The wrapper lives until unlock. Never wait on its exit before sleeping.
    bash "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/start-rice-shell.sh" lock 8>&- &
    for ((attempt = 0; attempt < 50; ++attempt)); do
        locked && break
        sleep 0.1
    done
    locked || { printf 'Lock not confirmed. Sleep cancelled.\n' >&2; exit 1; }
fi
# Never retry a blocked sleep with inhibitors bypassed.
capability=$(busctl --timeout=3s call org.freedesktop.login1 /org/freedesktop/login1 \
    org.freedesktop.login1.Manager CanSuspendThenHibernate) || exit 1
case $1 in
    lid) monitors_ready && lid_closed || exit 0 ;;
    battery) battery_discharging || exit 1 ;;
esac
case "$capability" in
    's "yes"') exec systemctl --check-inhibitors=yes suspend-then-hibernate ;;
    's "na"'|'s "no"') exec systemctl --check-inhibitors=yes suspend ;;
    *) printf 'Sleep unavailable (%s).\n' "$capability" >&2; exit 1 ;;
esac
