#!/usr/bin/env bash
# set, reset, undo, profile import and reload all update a floating window's border.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
client a "floating" --fixed; a=$ID; settle
border() { info "$a" 'Border width'; }
expect() { [[ "$(border)" == "$1" ]] || fail "after $2 the border is $(border), expected $1"; echo "PASS: $2 updates the border"; }
default="$(border)"
"$CTL" set appearance.border_width 7 >/dev/null; settle; expect 7 set
"$CTL" profile export wide >/dev/null; settle
"$CTL" reset >/dev/null; settle; expect "$default" reset
"$CTL" undo >/dev/null; settle; expect 7 undo
"$CTL" reset >/dev/null; settle
"$CTL" profile import wide >/dev/null; settle; expect 7 "profile import"
sed -i 's/^border_width *=.*/border_width = 4/' "$MRX_CONFIG_HOME/settings.toml"
"$CTL" reload >/dev/null; settle; expect 4 reload
