#!/usr/bin/env bash
# `set` must build on the file as it is now, and refuse to replace a broken one.
set -euo pipefail
source "$(dirname "$0")/wm-test-lib.sh"

start_wm
file="$MRX_CONFIG_HOME/settings.toml"
"$CTL" set appearance.gaps 10 >/dev/null
settle
sed -i 's/^accent = .*/accent = "#112233"/' "$file"
"$CTL" set appearance.gaps 11 >/dev/null
settle
grep -q '^accent = "#112233"' "$file" || { echo "FAIL: set overwrote a hand edit"; exit 1; }
grep -q '^gaps = 11' "$file" || { echo "FAIL: set was not applied"; exit 1; }
echo 'not valid toml [' >"$file"
"$CTL" set appearance.gaps 12 >/dev/null 2>&1 || true
settle
[[ "$(cat "$file")" == 'not valid toml [' ]] || { echo "FAIL: set replaced a broken file"; exit 1; }
echo "PASS: set keeps the file's other contents"
