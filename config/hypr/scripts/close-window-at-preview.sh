#!/usr/bin/env bash
set -euo pipefail

# Query outside the Lua callback so IPC never blocks the compositor.
state=$(hyprctl -j hymission-overview-state 2>/dev/null) || exit 0
address=$(jq -er --argjson x "$1" --argjson y "$2" --arg focused "$3" '
    def contains_pointer:
        ([.x, .y, .width, .height] | all(type == "number")) and
        .x <= $x and $x < .x + .width and .y <= $y and $y < .y + .height;

    select(.initError == "")
    | if .active == false and .phase == "inactive" then
          $focused
      elif .active == true and .phase == "active"
           and .relayout_active == false and .gesture.active == false then
          select(any(.strip[]?; .geometry | contains_pointer) | not)
          | [.windows[] | select(.dragOnly != true and (.contentGeometry | contains_pointer))]
          | select(length == 1) | .[0].address
      else empty end
    | select(type == "string" and test("^0x[0-9a-fA-F]+\\z") and (test("^0x0+$") | not))
' <<<"$state" 2>/dev/null) || exit 0

# Never fall back to closing the focused client if this preview disappeared.
exec hyprctl dispatch "hl.dsp.window.close({window=\"address:$address\"})"
