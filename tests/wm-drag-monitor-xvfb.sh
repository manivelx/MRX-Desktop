#!/usr/bin/env bash
# Super+dragging a floating window to another monitor moves it there for workspaces too.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
xrandr --setmonitor LEFT 960/250x1080/270+0+0 screen
xrandr --setmonitor RIGHT 960/250x1080/270+960+0 none
start_wm
xdotool mousemove 400 500; settle
client a "floating" --fixed; a=$ID; settle
[[ "$(field "$a" monitor)" == LEFT && "$(field "$a" floating)" == True ]] || fail "setup: $(field "$a" monitor), floating=$(field "$a" floating)"
hover "$a"; sleep 0.2
xdotool keydown super mousedown 1; sleep 0.2
xdotool mousemove_relative --sync 960 0; sleep 0.3
xdotool mouseup 1 keyup super; settle
[[ "$(field "$a" monitor)" == RIGHT ]] || fail "dragged window still belongs to $(field "$a" monitor)"
"$CTL" workspace 2 LEFT >/dev/null; settle
[[ "$(info "$a" 'Map State')" == IsViewable ]] || fail "switching LEFT's workspace hid a window on RIGHT"
echo "PASS: a dragged floating window belongs to the monitor it was dropped on"
