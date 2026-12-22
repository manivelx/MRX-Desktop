#!/usr/bin/env bash
# Title changes reach the snapshot, and _NET_WM_NAME is read as UTF-8.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
client a "Old title"; a=$ID; settle
[[ "$(field "$a" title)" == "Old title" ]] || fail "initial title is '$(field "$a" title)'"
want="தமிழ் – new title"
tell a title "$want"; settle
got="$(PYTHONIOENCODING=utf-8 field "$a" title)"
[[ "$got" == "$want" ]] || fail "title is '$got', expected '$want'"
echo "PASS: a changed UTF-8 title is published"
