#!/usr/bin/env bash
# Lowering the workspace count must not strand windows or leave EWMH stale.
set -euo pipefail
source "$(dirname "$0")/wm-test-lib.sh"

start_wm
client a a
settle
"$CTL" move "$ID" 5 >/dev/null
"$CTL" workspace 5 >/dev/null
settle
mkdir -p "$MRX_CONFIG_HOME/profiles"
printf '[workspace]\ncount = 3\n' >"$MRX_CONFIG_HOME/profiles/small.toml"
"$CTL" profile import small >/dev/null
sleep 1
[[ "$(field "$ID" workspace)" == 3 ]] || { echo "FAIL: window left on workspace $(field "$ID" workspace)"; exit 1; }
xprop -root _NET_NUMBER_OF_DESKTOPS | grep -q '= 3$' || { echo "FAIL: stale desktop count"; exit 1; }
xprop -root _NET_CURRENT_DESKTOP | grep -q '= 2$' || { echo "FAIL: stale current desktop"; exit 1; }
xwininfo -id "$ID" | grep -q IsViewable || { echo "FAIL: moved window is not shown"; exit 1; }
echo "PASS: workspace count change"
