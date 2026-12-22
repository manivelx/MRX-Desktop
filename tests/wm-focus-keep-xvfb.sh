#!/usr/bin/env bash
# A popup closing keeps the current focus, and closing the focused window goes back to the
# window that was hovered before it.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
client a "A"; a=$ID; settle
client b "B"; b=$ID; settle
client c "C"; c=$ID; settle
hover "$a"; settle
[[ "$(active)" == "$a" ]] || fail "hover did not focus A"
client pop "popup" --popup --at 5 5 40 40; settle
tell pop quit; settle
[[ "$(active)" == "$a" ]] || fail "a closing popup moved focus from A to $(active)"
echo "PASS: closing a popup keeps focus"
hover "$c"; settle
[[ "$(active)" == "$c" ]] || fail "hover did not focus C"
tell c quit; settle
[[ "$(active)" == "$a" ]] || fail "expected the previously hovered A ($a), got $(active) (B is $b)"
echo "PASS: hover focus is part of the focus history"
