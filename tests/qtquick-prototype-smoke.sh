#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
[[ -x "$binary" ]] || { echo "Build the prototype first: $binary" >&2; exit 1; }
command -v xvfb-run >/dev/null || { echo "xvfb-run is required" >&2; exit 1; }
command -v xdotool >/dev/null || { echo "xdotool is required" >&2; exit 1; }

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

xvfb-run -a bash -s -- "$binary" "$log" <<'TEST'
set -Eeuo pipefail
binary="$1"
log="$2"

"$binary" --render-loop=basic --popup-mode=popup >"$log" 2>&1 &
pid=$!
cleanup() {
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT

wait_for_count() {
    local pattern="$1" expected="$2"
    for _ in $(seq 1 100); do
        local count
        count="$(grep -F -c "$pattern" "$log" 2>/dev/null || true)"
        if (( count >= expected )); then return 0; fi
        if ! kill -0 "$pid" 2>/dev/null; then
            cat "$log"
            echo "Qt Quick host exited while waiting for: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    cat "$log"
    echo "Timed out waiting for $expected occurrence(s) of: $pattern" >&2
    exit 1
}

wait_for_count "[MRX] X11 prototype started" 1
wait_for_count "[MRX-GL]" 1

panel_id="$(xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Panel
xdotool key Escape
wait_for_count "[MRX-POPUP] dismissed= escape" 1

xdotool mousemove 1010 40 click 1
wait_for_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_count "[MRX-POPUP] dismissed= outside-click" 1

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$log"; then
    cat "$log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi

echo "Qt Quick X11/Xvfb popup smoke passed (software GL only; not hardware validation)."
TEST
 | head -n1)"
xprop -id "$panel_id" _NET_WM_WINDOW_TYPE | grep -q "_NET_WM_WINDOW_TYPE_DOCK" || {
    xprop -id "$panel_id" _NET_WM_WINDOW_TYPE
    echo "Panel did not receive its pre-map EWMH dock type" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL
    echo "Panel strut was not published" >&2
    exit 1
}

# The prototype panel spans the 1280px Xvfb screen. The System control is
# in the right-hand portion of the panel.
xdotool mousemove 1010 40 click 1
wait_for_count "[MRX-POPUP] shown mode= popup" 1
wait_for_count "[MRX-POPUP] grabs pointer= true" 1
popup_id="$(xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup
xdotool key Escape
wait_for_count "[MRX-POPUP] dismissed= escape" 1

xdotool mousemove 1010 40 click 1
wait_for_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_count "[MRX-POPUP] dismissed= outside-click" 1

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$log"; then
    cat "$log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi

echo "Qt Quick X11/Xvfb popup smoke passed (software GL only; not hardware validation)."
TEST
 | head -n1)"
xwininfo -id "$popup_id" | grep -q 'Override Redirect State: yes' || {
    xwininfo -id "$popup_id"
    echo "Qt::Popup did not create an override-redirect X11 window" >&2
    exit 1
}

xdotool key Escape
wait_for_count "[MRX-POPUP] dismissed= escape" 1

xdotool mousemove 1010 40 click 1
wait_for_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_count "[MRX-POPUP] dismissed= outside-click" 1

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$log"; then
    cat "$log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi

echo "Qt Quick X11/Xvfb popup smoke passed (software GL only; not hardware validation)."
TEST
