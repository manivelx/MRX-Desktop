#!/usr/bin/env bash
# After a switch to an empty workspace nothing is focused, so Super+Q closes nothing.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
client a "A"; a=$ID; settle
[[ "$(field "$a" focused)" == True ]] || fail "new window is not focused"
"$CTL" workspace 3 >/dev/null; settle
[[ "$(field "$a" focused)" == False ]] || fail "hidden window is still marked focused"
xdotool key super+q; settle
kill -0 "$PID_a" 2>/dev/null || fail "Super+Q on an empty workspace closed the hidden window"
"$CTL" workspace 1 >/dev/null; settle
xdotool key super+q; settle
kill -0 "$PID_a" 2>/dev/null && fail "Super+Q did not close the visible focused window"
echo "PASS: the close shortcut only acts on the active workspace"
