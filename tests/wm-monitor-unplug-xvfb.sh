#!/usr/bin/env bash
# Windows from a removed monitor, including ones on a hidden workspace, show up on the
# remaining monitor. RandR monitor objects stand in for real outputs.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
xrandr --setmonitor LEFT 960/250x1080/270+0+0 screen
xrandr --setmonitor RIGHT 960/250x1080/270+960+0 none
start_wm
xdotool mousemove 1400 500; settle
client a "on the right"; a=$ID; settle
[[ "$(field "$a" monitor)" == RIGHT ]] || fail "window opened on $(field "$a" monitor)"
"$CTL" workspace 2 RIGHT >/dev/null; settle
[[ "$(info "$a" 'Map State')" == IsUnMapped ]] || fail "window should be hidden before unplugging"
xrandr --delmonitor RIGHT; sleep 1
[[ "$(field "$a" monitor)" == LEFT ]] || fail "window is still on $(field "$a" monitor)"
[[ "$(info "$a" 'Map State')" == IsViewable ]] || fail "moved window stayed invisible"
xprop -id "$a" _NET_WM_STATE | grep -q HIDDEN && fail "moved window is still flagged hidden"
echo "PASS: windows of an unplugged monitor are mapped on the remaining one"
