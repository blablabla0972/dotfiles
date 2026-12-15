#!/usr/bin/env bash
set -eu

picture_dir=${XDG_PICTURES_DIR:-}
if [[ -z "$picture_dir" ]] && command -v xdg-user-dir >/dev/null 2>&1; then
    picture_dir=$(xdg-user-dir PICTURES)
fi
library="${picture_dir:-$HOME/Pictures}/Wallpaper"
if [[ ! -d "$library" && -d "$HOME/Pictures/Wallpaper" ]]; then
    library="$HOME/Pictures/Wallpaper"
fi
printf '%s\0' "$library"
