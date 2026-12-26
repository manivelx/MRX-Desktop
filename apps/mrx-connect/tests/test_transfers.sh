#!/usr/bin/env bash
# Plays the part of KDE Connect against MRX Connect's progress service.
# Usage: tests/test_transfers.sh [path-to-mrx-connect]   (needs python3-dbus)
set -u
BIN="$(readlink -f "${1:-$(dirname "$0")/../build/mrx-connect}")"
HERE="$(cd "$(dirname "$0")" && pwd)"
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software PATH="$HERE/fakebin:$PATH"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
exec dbus-run-session -- bash -c '
"'"$BIN"'" --background >/dev/null 2>&1 & APP=$!
python3 "'"$HERE"'/transfer_test.py"; status=$?
kill $APP 2>/dev/null
exit $status'
