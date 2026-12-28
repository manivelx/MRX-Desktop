#!/usr/bin/env bash
# A settings command that fails must make mrxctl fail.
set -euo pipefail
source "$(dirname "$0")/wm-test-lib.sh"

start_wm
"$CTL" set appearance.gaps 9 >/dev/null || { echo "FAIL: a good value was reported as failed"; exit 1; }
if "$CTL" set appearance.accent '"nope"' >/dev/null 2>&1; then echo "FAIL: bad value exited 0"; exit 1; fi
if "$CTL" profile import missing >/dev/null 2>&1; then echo "FAIL: missing profile exited 0"; exit 1; fi
echo "PASS: mrxctl reports the operation result"
