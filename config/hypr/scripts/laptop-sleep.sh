#!/usr/bin/env bash
set -euo pipefail
case ${1:-} in
    battery) [[ $(cat /sys/class/power_supply/BAT0/status 2>/dev/null) == Discharging ]] || exit 0 ;;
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
if [[ $1 == lid ]]; then
    # The lid may have reopened or a dock may have appeared during locking.
    if grep -q open /proc/acpi/button/lid/*/state 2>/dev/null; then exit 0; fi
    timeout 2 hyprctl -j monitors | jq -e 'all(.[]; .disabled == true or
        (.name | test("^(DP|HDMI|DVI|VGA)-") | not))' >/dev/null || exit 0
fi

# Never retry a blocked sleep with inhibitors bypassed.
capability=$(busctl --timeout=3s call org.freedesktop.login1 /org/freedesktop/login1 \
    org.freedesktop.login1.Manager CanSuspendThenHibernate) || exit 1
case "$capability" in
    's "yes"') exec systemctl --check-inhibitors=yes suspend-then-hibernate ;;
    's "na"'|'s "no"') exec systemctl --check-inhibitors=yes suspend ;;
    *) printf 'Sleep unavailable (%s).\n' "$capability" >&2; exit 1 ;;
esac
