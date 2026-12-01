#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
[[ -x "$binary" ]] || { echo "Build the prototype first: $binary" >&2; exit 1; }
command -v xvfb-run >/dev/null || { echo "xvfb-run is required" >&2; exit 1; }

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

set +e
timeout --signal=TERM --kill-after=3s 15s \
    xvfb-run -a env QT_QPA_PLATFORM=xcb LIBGL_ALWAYS_SOFTWARE=1 \
    "$binary" --render-loop=basic >"$log" 2>&1
status=$?
set -e

# A healthy GUI process must remain alive until the deliberate timeout.
# Exit 0 means it terminated unexpectedly before the timeout.
if [[ "$status" -ne 124 ]]; then
    cat "$log"
    echo "Qt Quick host did not remain alive for the smoke interval (exit $status)" >&2
    exit 1
fi

grep -q '\[MRX\] X11 prototype started' "$log" || {
    cat "$log"
    echo "Prototype did not reach the event loop" >&2
    exit 1
}
grep -q '\[MRX-GL\]' "$log" || {
    cat "$log"
    echo "Qt Quick did not initialize its OpenGL scene graph" >&2
    exit 1
}
if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$log"; then
    cat "$log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi

echo "Qt Quick X11/Xvfb smoke passed (software GL only; not hardware validation)."
