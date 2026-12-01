#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
wm="$root/target/debug/mrx-wm"
ctl="$root/target/debug/mrxctl"
for file in "$binary" "$wm" "$ctl"; do
    [[ -x "$file" ]] || { echo "Required executable is missing: $file" >&2; exit 1; }
done
for command_name in xvfb-run xdotool xprop xwininfo python3; do
    command -v "$command_name" >/dev/null || {
        echo "Required test command is missing: $command_name" >&2
        exit 1
    }
done

runtime="$(mktemp -d)"
trap 'rm -rf "$runtime"' EXIT

xvfb-run -a -s "-screen 0 1280x1024x24" bash -s -- "$binary" "$wm" "$ctl" "$runtime" <<'MRX_SMOKE_SCRIPT'
set -Eeuo pipefail
binary="$1"
wm="$2"
ctl="$3"
runtime="$4"
export XDG_RUNTIME_DIR="$runtime/runtime"
export MRX_CONFIG_HOME="$runtime/config"
export LIBGL_ALWAYS_SOFTWARE=1
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"

wm_log="$runtime/wm.log"
qt_log="$runtime/qt.log"
wm_pid=""
qt_pid=""

cleanup() {
    if [[ -n "$qt_pid" ]]; then
        kill "$qt_pid" 2>/dev/null || true
        wait "$qt_pid" 2>/dev/null || true
    fi
    if [[ -n "$wm_pid" ]]; then
        kill "$wm_pid" 2>/dev/null || true
        wait "$wm_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT

"$wm" >"$wm_log" 2>&1 &
wm_pid=$!

wm_ready=0
for _ in $(seq 1 100); do
    if "$ctl" ping >/dev/null 2>&1; then
        wm_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        cat "$wm_log"
        echo "MRX WM exited before IPC became ready" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$wm_ready" == 1 ]] || {
    cat "$wm_log"
    echo "Timed out waiting for MRX WM IPC" >&2
    exit 1
}

"$binary" --render-loop=basic --popup-mode=popup >"$qt_log" 2>&1 &
qt_pid=$!

wait_for_log() {
    local pattern="$1"
    for _ in $(seq 1 100); do
        if grep -Fq "$pattern" "$qt_log" 2>/dev/null; then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            cat "$qt_log"
            echo "Qt Quick host exited while waiting for: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    cat "$qt_log"
    echo "Timed out waiting for Qt log entry: $pattern" >&2
    exit 1
}

wait_for_regex() {
    local pattern="$1"
    for _ in $(seq 1 100); do
        if grep -Eq "$pattern" "$qt_log" 2>/dev/null; then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            cat "$qt_log"
            echo "Qt Quick host exited while waiting for pattern: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    cat "$qt_log"
    echo "Timed out waiting for Qt log pattern: $pattern" >&2
    exit 1
}

wait_for_log_count() {
    local pattern="$1" expected="$2"
    for _ in $(seq 1 100); do
        local count
        count="$(grep -F -c "$pattern" "$qt_log" 2>/dev/null || true)"
        if (( count >= expected )); then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            cat "$qt_log"
            echo "Qt Quick host exited while waiting for $expected occurrences of: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    cat "$qt_log"
    echo "Timed out waiting for $expected occurrences of: $pattern" >&2
    exit 1
}

wait_for_log "[MRX] X11 prototype started"
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-X11] compositor-selection-owner= false"
wait_for_log "[MRX-IPC] snapshot"

panel_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Panel | grep -q "_NET_WM_WINDOW_TYPE_DOCK" || {
    xprop -id "$panel_id" _NET_WM_WINDOW_TYPE
    echo "Panel did not receive its pre-map EWMH dock type" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL
    echo "Panel strut was not published" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT
    echo "Legacy panel strut was not published" >&2
    exit 1
}

WORKAREA_READY=0
for _ in $(seq 1 50); do
    if xprop -root _NET_WORKAREA 2>/dev/null | grep -Eq '0, 76, 1280, 948'; then
        WORKAREA_READY=1
        break
    fi
    sleep 0.1
done
[[ "$WORKAREA_READY" == 1 ]] || {
    xprop -root _NET_WORKAREA >&2 || true
    cat "$wm_log" >&2
    echo "MRX WM did not reserve the panel strut in _NET_WORKAREA" >&2
    exit 1
}

# Workspace 2 is the second chip in the monitor-local workspace row.
active_before="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
xdotool mousemove 243 38 click 1
wait_for_regex 'workspace=[[:space:]]+2'
active_after="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
[[ "$active_before" == "$active_after" ]] || {
    echo "Panel click unexpectedly changed the active application window" >&2
    printf 'before: %s\nafter: %s\n' "$active_before" "$active_after" >&2
    exit 1
}
python3 - "$ctl" <<'PY'
import json, subprocess, sys
snapshot = json.loads(subprocess.check_output([sys.argv[1], "snapshot"], text=True))
assert snapshot["active_workspace"] == 2, snapshot
print("PASS: QML workspace chip sends a monitor-targeted MRX IPC command")
PY

# The System control is in the right-hand portion of the 1280px Xvfb panel.
xdotool mousemove 1110 38 click 1
wait_for_log "[MRX-POPUP] shown mode= popup"
wait_for_log "[MRX-POPUP] grabs pointer= true"

popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
xwininfo -id "$popup_id" | grep -q 'Override Redirect State: yes' || {
    xwininfo -id "$popup_id"
    echo "Qt::Popup did not create an override-redirect X11 window" >&2
    exit 1
}

xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_log "[MRX-POPUP] dismissed= outside-click"

# Reuse the same popup window repeatedly; no per-open QML/window allocation.
for cycle in $(seq 1 25); do
    xdotool mousemove 1110 38 click 1
    wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((cycle + 2))"
    xdotool key Escape
    wait_for_log_count "[MRX-POPUP] dismissed= escape" "$((cycle + 1))"
done
xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 28
popup_id_after="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -Fq "[MRX-IPC] " "$qt_log" && grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Re-run the same QML against Qt Quick's built-in software graphics API.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-software.log"
"$binary" --graphics-api=software --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-RENDERER] API= Software"
wait_for_log "[MRX-IPC] snapshot"
if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected in software mode" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC failed in software mode" >&2
    exit 1
fi

echo "Qt Quick + MRX IPC + X11/Xvfb smoke passed (OpenGL/llvmpipe and Qt software API; not GT 740 validation)."
MRX_SMOKE_SCRIPT
)"
focused_window="$(xdotool getwindowfocus)"
[[ "$focused_window" != "$panel_id" ]] || {
    echo "Non-focusable panel unexpectedly owns X input focus" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_WINDOW_TYPE | grep -q "_NET_WM_WINDOW_TYPE_DOCK" || {
    xprop -id "$panel_id" _NET_WM_WINDOW_TYPE
    echo "Panel did not receive its pre-map EWMH dock type" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_DESKTOP | grep -Eq '4294967295|0xffffffff' || {
    xprop -id "$panel_id" _NET_WM_DESKTOP
    echo "Panel was not assigned to all desktops before mapping" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STATE | grep -q "_NET_WM_STATE_STICKY" || {
    xprop -id "$panel_id" _NET_WM_STATE
    echo "Panel did not retain its sticky EWMH state" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL
    echo "Panel strut was not published" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT
    echo "Legacy panel strut was not published" >&2
    exit 1
}

WORKAREA_READY=0
for _ in $(seq 1 50); do
    if xprop -root _NET_WORKAREA 2>/dev/null | grep -Eq '0, 76, 1280, 948'; then
        WORKAREA_READY=1
        break
    fi
    sleep 0.1
done
[[ "$WORKAREA_READY" == 1 ]] || {
    xprop -root _NET_WORKAREA >&2 || true
    cat "$wm_log" >&2
    echo "MRX WM did not reserve the panel strut in _NET_WORKAREA" >&2
    exit 1
}

# Workspace 2 is the second chip in the monitor-local workspace row.
active_before="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
xdotool mousemove 243 38 click 1
wait_for_regex 'workspace=[[:space:]]+2'
active_after="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
[[ "$active_before" == "$active_after" ]] || {
    echo "Panel click unexpectedly changed the active application window" >&2
    printf 'before: %s\nafter: %s\n' "$active_before" "$active_after" >&2
    exit 1
}
python3 - "$ctl" <<'PY'
import json, subprocess, sys
snapshot = json.loads(subprocess.check_output([sys.argv[1], "snapshot"], text=True))
assert snapshot["active_workspace"] == 2, snapshot
print("PASS: QML workspace chip sends a monitor-targeted MRX IPC command")
PY

# The System control is in the right-hand portion of the 1280px Xvfb panel.
xdotool mousemove 1110 38 click 1
wait_for_log "[MRX-POPUP] shown mode= popup"
wait_for_log "[MRX-POPUP] grabs pointer= true"

popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
xwininfo -id "$popup_id" | grep -q 'Override Redirect State: yes' || {
    xwininfo -id "$popup_id"
    echo "Qt::Popup did not create an override-redirect X11 window" >&2
    exit 1
}

xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_log "[MRX-POPUP] dismissed= outside-click"

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -Fq "[MRX-IPC] " "$qt_log" && grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Re-run the same QML against Qt Quick's built-in software graphics API.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-software.log"
"$binary" --graphics-api=software --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-RENDERER] API= Software"
wait_for_log "[MRX-IPC] snapshot"
if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected in software mode" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC failed in software mode" >&2
    exit 1
fi

echo "Qt Quick + MRX IPC + X11/Xvfb smoke passed (OpenGL/llvmpipe and Qt software API; not GT 740 validation)."
MRX_SMOKE_SCRIPT
)"
[[ "$popup_id_after" == "$popup_id" ]] || {
    echo "Popup was recreated instead of reusing its pooled X11 window" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 27

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -Fq "[MRX-IPC] " "$qt_log" && grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Re-run the same QML against Qt Quick's built-in software graphics API.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-software.log"
"$binary" --graphics-api=software --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-RENDERER] API= Software"
wait_for_log "[MRX-IPC] snapshot"
if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected in software mode" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC failed in software mode" >&2
    exit 1
fi

echo "Qt Quick + MRX IPC + X11/Xvfb smoke passed (OpenGL/llvmpipe and Qt software API; not GT 740 validation)."
MRX_SMOKE_SCRIPT
)"
focused_window="$(xdotool getwindowfocus)"
[[ "$focused_window" != "$panel_id" ]] || {
    echo "Non-focusable panel unexpectedly owns X input focus" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_WINDOW_TYPE | grep -q "_NET_WM_WINDOW_TYPE_DOCK" || {
    xprop -id "$panel_id" _NET_WM_WINDOW_TYPE
    echo "Panel did not receive its pre-map EWMH dock type" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_DESKTOP | grep -Eq '4294967295|0xffffffff' || {
    xprop -id "$panel_id" _NET_WM_DESKTOP
    echo "Panel was not assigned to all desktops before mapping" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STATE | grep -q "_NET_WM_STATE_STICKY" || {
    xprop -id "$panel_id" _NET_WM_STATE
    echo "Panel did not retain its sticky EWMH state" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT_PARTIAL
    echo "Panel strut was not published" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STRUT | grep -Eq '0, 0, 76, 0' || {
    xprop -id "$panel_id" _NET_WM_STRUT
    echo "Legacy panel strut was not published" >&2
    exit 1
}

WORKAREA_READY=0
for _ in $(seq 1 50); do
    if xprop -root _NET_WORKAREA 2>/dev/null | grep -Eq '0, 76, 1280, 948'; then
        WORKAREA_READY=1
        break
    fi
    sleep 0.1
done
[[ "$WORKAREA_READY" == 1 ]] || {
    xprop -root _NET_WORKAREA >&2 || true
    cat "$wm_log" >&2
    echo "MRX WM did not reserve the panel strut in _NET_WORKAREA" >&2
    exit 1
}

# Workspace 2 is the second chip in the monitor-local workspace row.
active_before="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
xdotool mousemove 243 38 click 1
wait_for_regex 'workspace=[[:space:]]+2'
active_after="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
[[ "$active_before" == "$active_after" ]] || {
    echo "Panel click unexpectedly changed the active application window" >&2
    printf 'before: %s\nafter: %s\n' "$active_before" "$active_after" >&2
    exit 1
}
python3 - "$ctl" <<'PY'
import json, subprocess, sys
snapshot = json.loads(subprocess.check_output([sys.argv[1], "snapshot"], text=True))
assert snapshot["active_workspace"] == 2, snapshot
print("PASS: QML workspace chip sends a monitor-targeted MRX IPC command")
PY

# The System control is in the right-hand portion of the 1280px Xvfb panel.
xdotool mousemove 1110 38 click 1
wait_for_log "[MRX-POPUP] shown mode= popup"
wait_for_log "[MRX-POPUP] grabs pointer= true"

popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
xwininfo -id "$popup_id" | grep -q 'Override Redirect State: yes' || {
    xwininfo -id "$popup_id"
    echo "Qt::Popup did not create an override-redirect X11 window" >&2
    exit 1
}

xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 2
xdotool mousemove 20 200 click 1
wait_for_log "[MRX-POPUP] dismissed= outside-click"

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -Fq "[MRX-IPC] " "$qt_log" && grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Re-run the same QML against Qt Quick's built-in software graphics API.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-software.log"
"$binary" --graphics-api=software --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-RENDERER] API= Software"
wait_for_log "[MRX-IPC] snapshot"
if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected in software mode" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(mismatch|exceeded|Invalid|disconnected|reset)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC failed in software mode" >&2
    exit 1
fi

echo "Qt Quick + MRX IPC + X11/Xvfb smoke passed (OpenGL/llvmpipe and Qt software API; not GT 740 validation)."
MRX_SMOKE_SCRIPT
