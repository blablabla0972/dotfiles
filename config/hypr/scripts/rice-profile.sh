#!/usr/bin/env bash
set -euo pipefail

readonly STATE_DIR="${XDG_RUNTIME_DIR:?}/rice-profile"
readonly ORIGINAL_FILE="$STATE_DIR/original"
readonly APPLIED_FILE="$STATE_DIR/applied"
readonly LOCK_FILE="$STATE_DIR/.lock"

native_profile() {
    case "$1" in
        balanced|coding-focus) printf '%s\n' balanced ;;
        performance|gaming) printf '%s\n' performance ;;
        battery-saver) printf '%s\n' power-saver ;;
        *) return 2 ;;
    esac
}

read_native() {
    local value
    value=$(timeout 3s powerprofilesctl get 2>/dev/null) || return 1
    case "$value" in
        balanced|performance|power-saver) printf '%s\n' "$value" ;;
        *) return 1 ;;
    esac
}

save() {
    local temporary
    temporary=$(mktemp "$STATE_DIR/.profile.XXXXXX")
    printf '%s\n' "$2" >"$temporary"
    mv -fT "$temporary" "$1"
}

release() {
    rm -f -- "$ORIGINAL_FILE" "$APPLIED_FILE"
}

umask 077
mkdir -p "$STATE_DIR"
exec 9>"$LOCK_FILE"
flock -w 5 9 || exit 1

action=${1:-capture}
case "$action" in
    capture)
        if [[ ! -e "$ORIGINAL_FILE" ]]; then
            previous=$(read_native)
            save "$ORIGINAL_FILE" "$previous"
        fi
        exit 0 ;;
    release) release; exit ;;
    set|manual)
        [[ $# -eq 2 ]] || exit 2
        profile=$(native_profile "$2")
        ;;
    restore)
        [[ -e "$ORIGINAL_FILE" ]] || exit 0
        profile=$(<"$ORIGINAL_FILE")
        case "$profile" in
            balanced|performance|power-saver) ;;
            *) exit 1 ;;
        esac
        ;;
    *) printf 'usage: %s {capture|set PROFILE|manual PROFILE|release|restore}\n' "$0" >&2; exit 2 ;;
esac

previous=$(read_native)
applied=
if [[ -f "$APPLIED_FILE" ]]; then applied=$(<"$APPLIED_FILE"); fi
# A system change outside Rice becomes the new baseline.
if [[ $action == set ]]; then
    if [[ $previous != "$applied" || ! -e "$ORIGINAL_FILE" ]]; then
        save "$ORIGINAL_FILE" "$previous"
    fi
    save "$APPLIED_FILE" "$profile"
elif [[ $action == restore && $previous != "$applied" ]]; then
    release
    printf '%s\n' "$previous"
    exit 0
fi

status=0
timeout 4s powerprofilesctl set "$profile" >/dev/null || status=$?
actual=$(read_native) || actual=
if ((status)) || [[ $actual != "$profile" ]]; then
    # Undo only our own write. A different value belongs to another writer.
    if [[ -z "$actual" ]]; then actual=$(read_native) || actual=; fi
    if [[ $actual == "$profile" && $previous != "$profile" ]]; then
        timeout 4s powerprofilesctl set "$previous" >/dev/null
        [[ $(read_native) == "$previous" ]] || exit 1
    fi
    if [[ $action == set && -n "$actual" ]]; then save "$APPLIED_FILE" "$applied"; fi
    exit 1
fi
if [[ $action != set ]]; then release; fi
printf '%s\n' "$actual"
