#!/usr/bin/env bash
# Builds tests/regress and runs every case, each with its own HOME and session bus.
# Usage: tests/test_regress.sh [case...]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="${REGRESS_BUILD:-${XDG_RUNTIME_DIR:-/tmp}/mrx-connect-regress}"
cmake -S "$HERE/regress" -B "$BUILD" >/dev/null && cmake --build "$BUILD" -j"$(nproc)" >/dev/null || { echo "FAIL  build"; exit 1; }
cases=("$@")
[ ${#cases[@]} -gt 0 ] || mapfile -t cases < <(QT_QPA_PLATFORM=offscreen "$BUILD/regress" --list)
fail=0
for c in "${cases[@]}"; do
    H="$(mktemp -d)"; chmod 700 "$H"
    if HOME="$H" XDG_CONFIG_HOME="$H/.config" XDG_DATA_HOME="$H/.local/share" XDG_RUNTIME_DIR="$H" FAKE_LOG="$H/log" PATH="$HERE/regress/bin:$PATH" QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
        timeout 60 dbus-run-session -- "$BUILD/regress" "$c" >"$H/out" 2>&1; then echo "PASS  $c"; else echo "FAIL  $c"; grep '^  ' "$H/out"; fail=1; fi
    rm -rf "$H"
done
exit $fail
