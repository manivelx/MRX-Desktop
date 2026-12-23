#!/usr/bin/env bash
# A WM (re)start keeps the lock marker while a locker is alive, so a later locker crash is
# still recovered; a marker with no locker behind it is cleared.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
mkdir -p "$T/mrx"
# Stand-ins: a process named mrx-lock, and the command the WM runs to start a new locker.
cp "$(command -v sleep)" "$T/mrx-lock"
printf '#!/bin/sh\ntouch "%s/restarted"\nexec sleep 30\n' "$T" >"$T/relock"; chmod +x "$T/relock"
export MRX_LOCK_COMMAND="$T/relock"
echo 1 >"$T/mrx/locked"
start_wm
[[ ! -e "$T/mrx/locked" ]] || fail "a stale marker was not cleared"
echo "PASS: a stale marker is cleared"
kill "$WM_PID"; wait "$WM_PID" 2>/dev/null || true
"$T/mrx-lock" 60 & LOCKER=$!; echo "$LOCKER" >>"$T/pids"
echo "$LOCKER" >"$T/mrx/lock.pid"; echo 1 >"$T/mrx/locked"
start_wm
[[ -e "$T/mrx/locked" ]] || fail "the marker of a running locker was deleted"
[[ ! -e "$T/restarted" ]] || fail "a second locker was started next to a live one"
kill -9 "$LOCKER"; wait "$LOCKER" 2>/dev/null || true
for _ in $(seq 1 60); do [[ -e "$T/restarted" ]] && break; sleep 0.1; done
[[ -e "$T/restarted" ]] || fail "the crashed locker was not restarted"
echo "PASS: the marker survives a WM restart and the crashed locker is restarted"
