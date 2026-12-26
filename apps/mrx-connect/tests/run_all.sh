#!/usr/bin/env bash
# Builds MRX Connect and runs every test in this folder. Usage: tests/run_all.sh
# Needs (Debian/Ubuntu): qt6-base-dev qt6-declarative-dev qt6-declarative-dev-tools qt6-tools-dev-tools cmake ninja-build
#   qml6-module-qtquick* libxcb1-dev python3-dbus python3-gi python3-pil python3-pycryptodome dbus xvfb openbox x11-apps xdotool x11-utils x11vnc openssl
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$(dirname "$HERE")"
# Each test sets its own HOME. A CI runner also sets XDG_CONFIG_HOME, which would make every test share one settings
# file (a setting saved by one test then changes the next), so the XDG folders are cleared here.
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME
BUILD="${MRX_CONNECT_BUILD:-${XDG_RUNTIME_DIR:-/tmp}/mrx-connect-build}"
cmake -S "$APP" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null && cmake --build "$BUILD" >/dev/null || { echo "FAIL  build"; exit 1; }
BIN="$BUILD/mrx-connect"
fail=0
run() { if timeout 300 "$@" >/tmp/mrx-connect-test.out 2>&1; then echo "PASS  $*" | sed "s|$HERE/||;s|$BIN||"; else echo "FAIL  $*" | sed "s|$HERE/||;s|$BIN||"; tail -15 /tmp/mrx-connect-test.out; fail=1; fi; }
run bash "$HERE/run_tests.sh" "$BIN"
for t in "$HERE"/test_*.sh; do
    [ "$(basename "$t")" = test_regress.sh ] && continue
    run bash "$t" "$BIN"
done
run bash "$HERE/test_regress.sh"
exit $fail
