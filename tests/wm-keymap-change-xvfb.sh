#!/usr/bin/env bash
# After keys move (xmodmap, layout change), Super+Q is grabbed on the key that types q now.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
command -v xmodmap >/dev/null 2>&1 || { echo "Missing test dependency: xmodmap" >&2; exit 2; }
start_wm
code() { xmodmap -pke | awk -v s="$1" '$4 == s {print $2; exit}'; }
q="$(code q)"; a_key="$(code a)"
client a "A"; a=$ID; settle
xmodmap -e "keycode $q = a A" -e "keycode $a_key = q Q"; sleep 1
[[ "$(code q)" == "$a_key" ]] || fail "setup: the keys were not swapped"
# The old key now types "a": Super+it must not close anything.
xdotool keydown Super_L key "$q" keyup Super_L; settle
kill -0 "$PID_a" 2>/dev/null || fail "the old q key still closes windows"
xdotool keydown Super_L key "$a_key" keyup Super_L; settle
kill -0 "$PID_a" 2>/dev/null && fail "Super+Q does nothing after the keys moved"
echo "PASS: shortcuts follow the keyboard map"
