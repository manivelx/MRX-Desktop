#!/usr/bin/env bash
# A window that asks for fullscreen or maximized before it maps gets it, not a tile.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
client video "video" --fullscreen; v=$ID; settle
got="$(info "$v" Width)x$(info "$v" Height)"
# The screen the WM manages, as X reports it (the Xvfb of a CI image may differ from a laptop's).
want="$(xrandr --listmonitors | awk 'NR==2 {split($3,a,"[/x]"); split($3,b,"+"); split(b[1],c,"x"); gsub(/\/[0-9]+/,"",c[1]); gsub(/\/[0-9]+/,"",c[2]); print c[1] "x" c[2]}')"
[[ -n "$want" ]] || want=1920x1080
[[ "$got" == "$want" ]] || fail "started fullscreen but got $got (monitor is $want; $(xrandr --listmonitors | tr '\n' ' '))"
[[ "$(field "$v" fullscreen)" == True ]] || fail "snapshot does not say fullscreen"
xprop -id "$v" _NET_WM_STATE | grep -q FULLSCREEN || fail "_NET_WM_STATE lost FULLSCREEN"
echo "PASS: a window starting fullscreen covers the screen"
tell video quit; settle
client big "big" --maximized; m=$ID; settle
[[ "$(field "$m" maximized_horz)" == True && "$(field "$m" maximized_vert)" == True ]] || fail "not maximized"
(( $(info "$m" Width) >= ${want%%x*} - 20 )) || fail "maximized window is only $(info "$m" Width) wide"
echo "PASS: a window starting maximized fills the work area"
