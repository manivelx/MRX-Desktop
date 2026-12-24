#!/usr/bin/env bash
# Setting a value to what it already is must not write, or add an undo step.
set -euo pipefail
source "$(dirname "$0")/wm-test-lib.sh"

start_wm
file="$MRX_CONFIG_HOME/settings.toml"
"$CTL" set appearance.gaps 20 >/dev/null
settle
before="$(stat -c '%i %y' "$file")"
"$CTL" set appearance.gaps 20 >/dev/null
settle
[[ "$(stat -c '%i %y' "$file")" == "$before" ]] || { echo "FAIL: unchanged value rewrote the file"; exit 1; }
"$CTL" undo >/dev/null
settle
grep -q '^gaps = 8' "$file" || { echo "FAIL: undo only repeated the same value"; exit 1; }
echo "PASS: unchanged set is a no-op"
