#!/usr/bin/env bash
# Raising a window must draw its shadow over the window that is now below it.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
cc "$ROOT/tests/x11-root-pixel-check.c" -o "$T/pixel" -lXcomposite -lX11
start_wm
grep -q "compositor ready" "$T/wm.log" || fail "compositor did not start"
client a "A" --fixed --at 300 300 400 300; a=$ID; settle
client b "B" --fixed --at 550 450 400 300; settle
read -r ax ay aw <<<"$(info "$a" 'Absolute upper-left X') $(info "$a" 'Absolute upper-left Y') $(info "$a" Width)"
px=$((ax + aw + 8)); py=$((ay + 220))   # inside B, just right of A
white() { "$T/pixel" "$px" "$py" 255 255 255 3 >/dev/null 2>&1; }
white || fail "setup: B is not plain white at $px,$py"
xdotool windowactivate "$a"; sleep 1
[[ "$(active)" == "$a" ]] || fail "A was not activated"
white && fail "no shadow from the raised window at $px,$py"
echo "PASS: restacking repaints the shadow area"
