#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
wm="$root/target/debug/mrx-wm"
ctl="$root/target/debug/mrxctl"
for file in "$binary" "$wm" "$ctl"; do
    [[ -x "$file" ]] || { echo "Required executable is missing: $file" >&2; exit 1; }
done
for command_name in dbus-run-session gdbus xvfb-run xdotool xprop xwininfo python3 timeout cc xrandr; do
    command -v "$command_name" >/dev/null || {
        echo "Required test command is missing: $command_name" >&2
        exit 1
    }
done

runtime="$(mktemp -d)"
trap 'rm -rf "$runtime"' EXIT
probe="$runtime/x11-input-probe"
grab_probe="$runtime/x11-keyboard-grab"
shape_probe="$runtime/x11-shape-check"
client="$runtime/x11-test-client"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-test-client.c" -lX11 -o "$client"
export client
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-input-probe.c" -lX11 -o "$probe"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-keyboard-grab.c" -lX11 -o "$grab_probe"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-shape-check.c" -lX11 -lXext -o "$shape_probe"

xvfb-run -a -s "-screen 0 1920x1080x24" dbus-run-session -- bash -s -- "$binary" "$wm" "$ctl" "$runtime" "$probe" "$grab_probe" "$shape_probe" <<'MRX_SMOKE_SCRIPT'
set -Eeuo pipefail
binary="$1"
wm="$2"
ctl="$3"
runtime="$4"
probe="$5"
grab_probe="$6"
shape_probe="$7"
export XDG_RUNTIME_DIR="$runtime/runtime"
export XDG_DATA_HOME="$runtime/data"
export XDG_DATA_DIRS="$runtime/system-data"
export MRX_CONFIG_HOME="$runtime/config"
export LIBGL_ALWAYS_SOFTWARE=1
export QT_QPA_PLATFORM=xcb
export QT_DEBUG_PLUGINS=1
# Keep CI diagnostics deterministic even if the runner injects Qt logging rules.
unset QT_LOGGING_CONF
export QT_LOGGING_RULES='default.debug=true;default.info=true;default.warning=true;default.critical=true;*.debug=true;*.info=true;*.warning=true;*.critical=true'
# Stand-in for systemctl, so no test can suspend or restart the machine.
export MRX_SYSTEMCTL="$runtime/fake-systemctl"
printf '#!/bin/sh\necho "$@" >>"%s"\n' "$runtime/power.log" >"$MRX_SYSTEMCTL"
chmod +x "$MRX_SYSTEMCTL"
# Stand-in screen locker: records each start and stays running like a real one.
export MRX_LOCK_COMMAND="$runtime/fake-locker"
printf '#!/bin/sh\necho started >>"%s"\nexec sleep 2\n' "$runtime/locker.log" >"$MRX_LOCK_COMMAND"
chmod +x "$MRX_LOCK_COMMAND"
# Stand-ins for the audio and radio tools: tests must not touch real devices.
mkdir -p "$runtime/mock-bin"
for tool in wpctl brightnessctl nmcli bluetoothctl playerctl; do
    printf '#!/bin/sh\necho "%s $*" >>"%s"\n[ "%s $1" = "wpctl get-volume" ] && echo "Volume: 0.45"\nexit 0\n' \
        "$tool" "$runtime/controls.log" "$tool" >"$runtime/mock-bin/$tool"
    chmod +x "$runtime/mock-bin/$tool"
done
export PATH="$runtime/mock-bin:$PATH"
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_DATA_HOME/applications" "$XDG_DATA_DIRS" "$MRX_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"
# Pixel and click-through checks need the bare root window.
printf '[appearance]\nwallpaper = "none"\n' >"$MRX_CONFIG_HOME/settings.toml"
cat > "$XDG_DATA_HOME/applications/mrx-smoke-editor.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=MRX Smoke Editor
GenericName=Text Editor
Comment=Qt Quick launcher fixture
Exec=/usr/bin/true
Icon=accessories-text-editor
Categories=Utility;TextEditor;
Keywords=notes;code;
DESKTOP

wm_log="$runtime/wm.log"
qt_log="$runtime/qt.log"
wm_pid=""
qt_pid=""
fake_ipc_pid=""
probe_pid=""
grab_pid=""

cleanup() {
    if [[ -n "$grab_pid" ]]; then
        kill "$grab_pid" 2>/dev/null || true
        wait "$grab_pid" 2>/dev/null || true
    fi
    if [[ -n "$probe_pid" ]]; then
        kill "$probe_pid" 2>/dev/null || true
        wait "$probe_pid" 2>/dev/null || true
    fi
    if [[ -n "$fake_ipc_pid" ]]; then
        kill "$fake_ipc_pid" 2>/dev/null || true
        wait "$fake_ipc_pid" 2>/dev/null || true
    fi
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

print_qt_diagnostics() {
    local log_file="$1"
    local process_id="${2:-}"
    echo "----- Qt startup diagnostics -----" >&2
    echo "QT_QPA_PLATFORM=${QT_QPA_PLATFORM:-<unset>}" >&2
    echo "QT_DEBUG_PLUGINS=${QT_DEBUG_PLUGINS:-<unset>}" >&2
    echo "QT_LOGGING_CONF=${QT_LOGGING_CONF:-<unset>}" >&2
    echo "QT_LOGGING_RULES=${QT_LOGGING_RULES:-<unset>}" >&2
    env | sort | grep '^QT_' >&2 || true
    if [[ -n "$process_id" ]]; then
        ps -o pid,ppid,stat,etime,args -p "$process_id" >&2 || true
    fi
    echo "----- complete Qt stdout/stderr: $log_file -----" >&2
    cat "$log_file" >&2 2>/dev/null || true
    echo "----- MRX WM process -----" >&2
    if [[ -n "$wm_pid" ]]; then
        ps -o pid,ppid,stat,etime,args -p "$wm_pid" >&2 || true
    else
        echo "MRX WM process is not running (wm_pid is unset)" >&2
    fi
    echo "----- MRX WM stdout/stderr: $wm_log -----" >&2
    cat "$wm_log" >&2 2>/dev/null || true
    echo "----- end Qt diagnostics -----" >&2
}

MRX_COMPOSITOR=off "$wm" >"$wm_log" 2>&1 &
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

# Match the established MRX multi-monitor integration test: create the RandR
# 1.5 monitor objects after WM startup so RESOURCE_CHANGE reaches the live loop.
xrandr --version
xrandr --query
xrandr --setmonitor MRX-LEFT 960/254x1080/286+0+0 none
xrandr --setmonitor MRX-RIGHT 960/254x1080/286+960+0 none
xrandr --listmonitors
MONITORS_READY=0
for _ in $(seq 1 30); do
    "$ctl" snapshot >"$runtime/wm-monitor-snapshot.json"
    if python3 - "$runtime/wm-monitor-snapshot.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as source:
    snapshot = json.load(source)
snapshot = snapshot.get("snapshot", snapshot)
names = {monitor.get("name") for monitor in snapshot.get("monitors", [])}
raise SystemExit(0 if names == {"MRX-LEFT", "MRX-RIGHT"} else 1)
PY
    then
        MONITORS_READY=1
        break
    fi
    sleep 0.1
done
[[ "$MONITORS_READY" == 1 ]] || {
    echo "MRX WM did not expose exactly the two explicit RandR monitor objects" >&2
    xrandr --listmonitors >&2 || true
    cat "$wm_log" >&2 || true
    exit 1
}
python3 - "$runtime/wm-monitor-snapshot.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as source:
    snapshot = json.load(source)
snapshot = snapshot.get("snapshot", snapshot)
monitors = {monitor["name"]: monitor for monitor in snapshot["monitors"]}
assert (monitors["MRX-LEFT"]["x"], monitors["MRX-LEFT"]["y"],
        monitors["MRX-LEFT"]["width"], monitors["MRX-LEFT"]["height"]) == (0, 0, 960, 1080), monitors
assert (monitors["MRX-RIGHT"]["x"], monitors["MRX-RIGHT"]["y"],
        monitors["MRX-RIGHT"]["width"], monitors["MRX-RIGHT"]["height"]) == (960, 0, 960, 1080), monitors
print("PASS: live RandR resource changes refresh two independent monitor geometries")
PY
"$ctl" snapshot >"$runtime/wm-monitor-snapshot.json"
python3 - "$runtime/wm-monitor-snapshot.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as source:
    snapshot = json.load(source)
snapshot = snapshot.get("snapshot", snapshot)
names = {monitor.get("name") for monitor in snapshot.get("monitors", [])}
expected = {"MRX-LEFT", "MRX-RIGHT"}
if not expected.issubset(names):
    raise SystemExit(f"MRX WM did not expose both RandR monitor objects: {sorted(names)!r}")
print("PASS: MRX WM snapshot exposes two explicit RandR monitor objects")
PY
probe_log="$runtime/input-probe.log"
"$probe" >"$probe_log" 2>&1 &
probe_pid=$!
PROBE_READY=0
for _ in $(seq 1 50); do
    if grep -q '^WINDOW 0x' "$probe_log"; then
        PROBE_READY=1
        break
    fi
    sleep 0.1
done
[[ "$PROBE_READY" == 1 ]] || {
    cat "$probe_log" >&2
    echo "Timed out waiting for the underlying X11 input probe" >&2
    exit 1
}

# Deterministic startup/shutdown test: this must exit naturally with status 0.
exit_log="$runtime/qt-graceful-exit.log"
printf '[MRX-SMOKE] launching deterministic Qt host: %s\\n' "$binary" >"$exit_log"
"$binary" --graphics-api=software --render-loop=basic --popup-mode=utility --exit-after-ms=1200 >>"$exit_log" 2>&1 &
exit_pid=$!
startup_seen=0
for _ in $(seq 1 150); do
    if grep -Fq "[MRX] X11 prototype started" "$exit_log" 2>/dev/null; then
        startup_seen=1
        break
    fi
    state="$(ps -o stat= -p "$exit_pid" 2>/dev/null || true)"
    if [[ -z "$state" || "$state" == Z* ]]; then break; fi
    sleep 0.1
done
if [[ "$startup_seen" != 1 ]]; then
    print_qt_diagnostics "$exit_log" "$exit_pid"
    if kill -0 "$exit_pid" 2>/dev/null; then kill "$exit_pid" 2>/dev/null || true; fi
    set +e; wait "$exit_pid"; exit_status=$?; set -e
    echo "Deterministic Qt startup did not reach its startup marker (exit=$exit_status)" >&2
    exit 1
fi
for _ in $(seq 1 100); do
    state="$(ps -o stat= -p "$exit_pid" 2>/dev/null || true)"
    [[ -z "$state" || "$state" == Z* ]] && break
    sleep 0.1
done
state="$(ps -o stat= -p "$exit_pid" 2>/dev/null || true)"
if [[ -n "$state" && "$state" != Z* ]]; then
    print_qt_diagnostics "$exit_log" "$exit_pid"
    kill "$exit_pid" 2>/dev/null || true
    set +e; wait "$exit_pid"; set -e
    echo "Qt host did not honor --exit-after-ms" >&2
    exit 1
fi
set +e
wait "$exit_pid"
exit_status=$?
set -e
if [[ "$exit_status" != 0 ]] || ! grep -Fq "[MRX-STARTUP] graceful exit timer fired" "$exit_log"; then
    print_qt_diagnostics "$exit_log"
    echo "Qt graceful shutdown did not exit successfully (exit=$exit_status)" >&2
    exit 1
fi
echo "PASS: Qt Quick host starts and exits gracefully with status 0."

"$binary" --render-loop=basic --popup-mode=popup >"$qt_log" 2>&1 &
qt_pid=$!

wait_for_log() {
    local pattern="$1"
    for _ in $(seq 1 100); do
        if grep -Fq "$pattern" "$qt_log" 2>/dev/null; then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            print_qt_diagnostics "$qt_log" "$qt_pid"
            echo "Qt Quick host exited while waiting for: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    print_qt_diagnostics "$qt_log" "$qt_pid"
    echo "Timed out waiting for Qt log entry: $pattern" >&2
    exit 1
}

wait_for_regex() {
    local pattern="$1"
    for _ in $(seq 1 100); do
        if grep -Eq "$pattern" "$qt_log" 2>/dev/null; then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            print_qt_diagnostics "$qt_log" "$qt_pid"
            echo "Qt Quick host exited while waiting for pattern: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    print_qt_diagnostics "$qt_log" "$qt_pid"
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
            print_qt_diagnostics "$qt_log" "$qt_pid"
            echo "Qt Quick host exited while waiting for $expected occurrences of: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    print_qt_diagnostics "$qt_log" "$qt_pid"
    echo "Timed out waiting for $expected occurrences of: $pattern" >&2
    exit 1
}

wait_for_log "[MRX] X11 prototype started"
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-X11] compositor-selection-owner= false"
wait_for_log "[MRX-IPC] snapshot"
wait_for_log "[MRX-SCREEN] initial count="
wait_for_log_count "panel input region snapshot-ready monitor=" 2

mapfile -t panel_ids < <(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Panel$')
[[ "${#panel_ids[@]}" -eq 2 ]] || {
    printf 'Expected two monitor-local panel windows, found %s\n' "${#panel_ids[@]}" >&2
    printf '%s\n' "${panel_ids[@]}" >&2
    exit 1
}
left_panel_id=""
right_panel_id=""
for candidate in "${panel_ids[@]}"; do
    panel_x="$(xwininfo -id "$candidate" | awk '/Absolute upper-left X:/ { print $4; exit }')"
    if [[ "$panel_x" == "0" ]]; then
        left_panel_id="$candidate"
    elif [[ "$panel_x" == "960" ]]; then
        right_panel_id="$candidate"
    fi
done
[[ -n "$left_panel_id" && -n "$right_panel_id" ]] || {
    echo "Panel windows were not placed at the two RandR monitor origins" >&2
    exit 1
}
panel_id="$right_panel_id"
probe_id="$(awk '/^WINDOW / { print $2; exit }' "$probe_log")"
xdotool windowlower "$probe_id"
python3 - "$panel_id" <<'PY'
import ctypes
import ctypes.util

import sys
import time
library = ctypes.util.find_library("X11")
if not library:
    raise SystemExit("libX11 is unavailable")
x11 = ctypes.CDLL(library)
x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
x11.XOpenDisplay.restype = ctypes.c_void_p
x11.XGetImage.argtypes = [
    ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int,
    ctypes.c_uint, ctypes.c_uint, ctypes.c_ulong, ctypes.c_int,
]
x11.XGetImage.restype = ctypes.c_void_p
x11.XGetPixel.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
x11.XGetPixel.restype = ctypes.c_ulong
x11.XDestroyImage.argtypes = [ctypes.c_void_p]
display = x11.XOpenDisplay(None)
if not display:
    raise SystemExit("Could not open X display for opaque-fallback pixel check")
rgb = (0, 0, 0)
for _ in range(50):
    image = x11.XGetImage(display, int(sys.argv[1]), 16, 9, 1, 1,
                          ctypes.c_ulong(-1).value, 2)
    if image:
        try:
            pixel = x11.XGetPixel(image, 0, 0)
        finally:
            x11.XDestroyImage(image)
        rgb = ((pixel >> 16) & 0xff, (pixel >> 8) & 0xff, pixel & 0xff)
        if rgb == (0x0b, 0x0b, 0x0b):
            break
    time.sleep(0.1)
if rgb != (0x0b, 0x0b, 0x0b):
    raise SystemExit(f"No-compositor panel background is not opaque #0b0b0b: {rgb!r}")
print("PASS: no-compositor panel background pixel is opaque #0b0b0b")
PY
"$shape_probe" "$panel_id" 960 42
# Super+L must work with Num Lock on and must not stack a second locker.
wait_for_lock_count() {
    for _ in $(seq 1 50); do
        [[ -f "$runtime/locker.log" && "$(wc -l <"$runtime/locker.log")" -eq "$1" ]] && return 0
        sleep 0.1
    done
    echo "Expected $1 screen locker start(s)" >&2
    exit 1
}
xdotool key super+l
wait_for_lock_count 1
xdotool key super+l
sleep 0.4
wait_for_lock_count 1
sleep 2.2
xdotool key Num_Lock
xdotool key super+l
wait_for_lock_count 2
xdotool key Num_Lock
echo "PASS: Super+L starts one screen locker, including with Num Lock on"

xdotool mousemove 640 21 click 1
CLICK_THROUGH_READY=0
for _ in $(seq 1 30); do
    if grep -q '^CLICK 640 21$' "$probe_log"; then
        CLICK_THROUGH_READY=1
        break
    fi
    sleep 0.1
done
[[ "$CLICK_THROUGH_READY" == 1 ]] || {
    cat "$probe_log" >&2
    echo "Blank panel area did not pass pointer input to the underlying X11 window" >&2
    exit 1
}
echo "PASS: blank panel area clicks through to the underlying X11 window"
# Query X input focus directly. xdotool's getwindowfocus also attempts
# window metadata lookups, which can raise BadWindow for Xvfb's root window.
focused_window="$(python3 - <<'PY'
import ctypes
import ctypes.util
import sys

library = ctypes.util.find_library("X11")
if not library:
    raise SystemExit("libX11 is unavailable")
x11 = ctypes.CDLL(library)
x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
x11.XOpenDisplay.restype = ctypes.c_void_p
x11.XGetInputFocus.argtypes = [
    ctypes.c_void_p,
    ctypes.POINTER(ctypes.c_ulong),
    ctypes.POINTER(ctypes.c_int),
]
x11.XGetInputFocus.restype = ctypes.c_int
x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
x11.XCloseDisplay.restype = ctypes.c_int

display = x11.XOpenDisplay(None)
if not display:
    raise SystemExit("XOpenDisplay failed")
focused = ctypes.c_ulong()
revert_to = ctypes.c_int()
try:
    if not x11.XGetInputFocus(display, ctypes.byref(focused), ctypes.byref(revert_to)):
        raise SystemExit("XGetInputFocus failed")
    print(focused.value)
finally:
    x11.XCloseDisplay(display)
PY
)" || {
    echo "Could not query the X input-focus window ID" >&2
    print_qt_diagnostics "$qt_log" "$qt_pid"
    exit 1
}
[[ "$focused_window" =~ ^[0-9]+$ ]] || {
    echo "XGetInputFocus returned a non-numeric window ID: '$focused_window'" >&2
    exit 1
}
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
xprop -id "$panel_id" _NET_WM_STATE | grep -q "_NET_WM_STATE_SKIP_TASKBAR" || {
    xprop -id "$panel_id" _NET_WM_STATE
    echo "Panel did not retain its skip-taskbar EWMH state" >&2
    exit 1
}
xprop -id "$panel_id" _NET_WM_STATE | grep -q "_NET_WM_STATE_SKIP_PAGER" || {
    xprop -id "$panel_id" _NET_WM_STATE
    echo "Panel did not retain its skip-pager EWMH state" >&2
    exit 1
}
xprop -id "$left_panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 42, 0.*0, 959, 0, 0' || {
    xprop -id "$left_panel_id" _NET_WM_STRUT_PARTIAL
    echo "Left panel did not publish its monitor-local x-range strut" >&2
    exit 1
}
xprop -id "$right_panel_id" _NET_WM_STRUT_PARTIAL | grep -Eq '0, 0, 42, 0.*960, 1919, 0, 0' || {
    xprop -id "$right_panel_id" _NET_WM_STRUT_PARTIAL
    echo "Right panel did not publish its monitor-local x-range strut" >&2
    exit 1
}
xprop -id "$left_panel_id" _NET_WM_STRUT | grep -Eq '0, 0, 0, 0' || {
    xprop -id "$left_panel_id" _NET_WM_STRUT
    echo "Split-monitor panel must not publish an incorrect root-wide legacy strut" >&2
    exit 1
}

WORKAREA_READY=0
for _ in $(seq 1 50); do
    if xprop -root _NET_WORKAREA 2>/dev/null | grep -Eq '0, 42, 1920, 10(38|34)'; then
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

# Workspace 2 is the second chip in the left monitor-local workspace row.
active_before="$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null || true)"
xdotool mousemove 56 21 click 1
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

# The System control is near the right edge of the 1920px Xvfb panel.
xdotool mousemove --window "$right_panel_id" 895 21 click 2
wait_for_log "[MRX-POPUP] shown mode= popup"
wait_for_log "[MRX-POPUP] grabs pointer= true"

popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
"$shape_probe" "$popup_id" 360 356
echo "PASS: no-compositor popup bounding shape clips square corners and preserves its centre"
xwininfo -id "$popup_id" | grep -q 'Override Redirect State: yes' || {
    xwininfo -id "$popup_id"
    echo "Qt::Popup did not create an override-redirect X11 window" >&2
    exit 1
}
printf -v panel_hex '0x%x' "$panel_id"
printf -v popup_hex '0x%x' "$popup_id"
xprop -id "$popup_id" WM_TRANSIENT_FOR | grep -qi "$panel_hex" || {
    xprop -id "$popup_id" WM_TRANSIENT_FOR
    echo "Qt popup did not publish its panel transient parent" >&2
    exit 1
}
if xprop -root _NET_CLIENT_LIST_STACKING | grep -qi "$popup_hex"; then
    xprop -root _NET_CLIENT_LIST_STACKING
    echo "Override-redirect popup was incorrectly added to the WM-managed stacking list" >&2
    exit 1
fi
echo "PASS: popup WM_TRANSIENT_FOR points to its panel"
echo "PASS: override-redirect popup is excluded from WM-managed stacking"

# The popup is opened from the right-hand panel. Its workspace controls must
# target that monitor, not whichever monitor currently owns keyboard focus.
xdotool mousemove --window "$popup_id" 132 103 click 1
python3 - "$ctl" <<'PY'
import json
import subprocess
import sys
import time

ctl = sys.argv[1]
for _ in range(50):
    snapshot = json.loads(subprocess.check_output([ctl, "snapshot"], text=True))
    snapshot = snapshot.get("snapshot", snapshot)
    active = [
        workspace for workspace in snapshot.get("workspaces", [])
        if workspace.get("monitor") == "MRX-RIGHT" and workspace.get("active")
    ]
    if any(workspace.get("id") == 2 for workspace in active):
        print("PASS: system-center workspace control switches its owning monitor")
        break
    time.sleep(0.1)
else:
    raise SystemExit(f"Popup workspace action did not activate workspace 2 on MRX-RIGHT: {active!r}")
PY

# System Center layout buttons must persist through Rust settings IPC and
# expose the updated settings snapshot back to the Qt client.
wait_for_layout() {
    local expected="$1"
    for _ in $(seq 1 50); do
        if python3 - "$MRX_CONFIG_HOME/settings.toml" "$expected" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as source:
    settings = tomllib.load(source)
raise SystemExit(0 if settings["window"]["layout"] == sys.argv[2] else 1)
PY
        then return 0; fi
        sleep 0.1
    done
    echo "Timed out waiting for persisted window layout: $expected" >&2
    cat "$MRX_CONFIG_HOME/settings.toml" >&2 2>/dev/null || true
    return 1
}
xdotool mousemove --window "$popup_id" 298 242 click 1
wait_for_layout columns
"$ctl" snapshot >"$runtime/layout-snapshot.json"
python3 - "$runtime/layout-snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
snapshot = response.get("snapshot", response)
assert snapshot["settings"]["window"]["layout"] == "columns", snapshot["settings"]
print("PASS: System Center Columns action updates Rust settings and snapshot state")
PY
xdotool mousemove --window "$popup_id" 132 242 click 1
wait_for_layout master-stack
echo "PASS: System Center can restore the master-stack layout"

# Power actions need two clicks; the fake systemctl records what would run.
xdotool mousemove --window "$popup_id" 221 318 click 1
sleep 0.5
[[ ! -e "$runtime/power.log" ]] || { echo "One click was enough to restart" >&2; exit 1; }
xdotool mousemove --window "$popup_id" 138 318 click 1
sleep 0.5
xdotool mousemove --window "$popup_id" 138 318 click 1
for _ in $(seq 1 50); do [[ -s "$runtime/power.log" ]] && break; sleep 0.1; done
[[ "$(cat "$runtime/power.log")" == suspend ]] || { echo "Expected only a suspend request" >&2; cat "$runtime/power.log" >&2; exit 1; }
echo "PASS: power actions require confirmation and run the requested systemctl verb"

# Choosing a wallpaper creates desktop-type windows that MRX does not manage.
xdotool mousemove --window "$popup_id" 78 282 click 1
wait_for_log "[MRX-WALLPAPER] monitor="
wallpaper_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Wallpaper$' | head -n1)"
xprop -id "$wallpaper_id" _NET_WM_WINDOW_TYPE | grep -q _NET_WM_WINDOW_TYPE_DESKTOP
printf -v wallpaper_hex '0x%x' "$wallpaper_id"
if xprop -root _NET_CLIENT_LIST | grep -qiw "$wallpaper_hex"; then
    echo "Wallpaper window was managed as a client" >&2
    exit 1
fi
xdotool mousemove --window "$popup_id" 282 282 click 1
for _ in $(seq 1 50); do
    xdotool search --name '^MRX Wallpaper$' >/dev/null 2>&1 || break
    sleep 0.1
done
if xdotool search --name '^MRX Wallpaper$' >/dev/null 2>&1; then
    echo "Wallpaper windows were not removed" >&2
    exit 1
fi
echo "PASS: wallpaper setting creates and removes unmanaged desktop windows"

xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

# The dock appears for real windows, focuses on click and closes on middle click.
xdotool mousemove 960 300
"$client" "MRX dock one" >/dev/null 2>&1 &
client_one=$!
sleep 0.4
"$client" "MRX dock two" >/dev/null 2>&1 &
client_two=$!
dock_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Dock$' | head -n1)"
xprop -id "$dock_id" _NET_WM_WINDOW_TYPE | grep -q _NET_WM_WINDOW_TYPE_DOCK
window_one="$(timeout 5s xdotool search --sync --name '^MRX dock one$' | head -n1)"
printf -v window_one_hex '0x%x' "$window_one"
wait_for_active() {
    for _ in $(seq 1 50); do
        xprop -root _NET_ACTIVE_WINDOW | grep -qiw "$1" && return 0
        sleep 0.1
    done
    xprop -root _NET_ACTIVE_WINDOW >&2
    echo "Window $1 did not become active" >&2
    exit 1
}
sleep 0.5
# With windows open the dock is a thin strip; hovering it reveals the dock.
dock_height() { xwininfo -id "$1" | awk '/Height:/ {print $2}'; }
# The monitor holding the windows tucks its dock away; an empty monitor keeps
# the launcher dock. Find the tucked one.
dock_id=""
for _ in $(seq 1 50); do
    for candidate in $(xdotool search --name '^MRX Dock$'); do
        if (( $(dock_height "$candidate") < 20 )); then dock_id="$candidate"; break; fi
    done
    [[ -n "$dock_id" ]] && break
    sleep 0.1
done
[[ -n "$dock_id" ]] || {
    echo "Dock should hide while windows are open" >&2
    exit 1
}
xdotool mousemove --window "$dock_id" 29 2
for _ in $(seq 1 50); do
    (( $(dock_height "$dock_id") > 20 )) && break
    sleep 0.1
done
(( $(dock_height "$dock_id") > 20 )) || {
    echo "Dock did not reveal on hover" >&2
    exit 1
}
sleep 0.3
xdotool mousemove --window "$dock_id" 29 24 click 1
wait_for_active "$window_one_hex"
xdotool mousemove --window "$dock_id" 29 24 click 2
for _ in $(seq 1 50); do
    xwininfo -id "$window_one" >/dev/null 2>&1 || break
    sleep 0.1
done
if xwininfo -id "$window_one" >/dev/null 2>&1; then
    echo "Dock middle click did not close the window" >&2
    exit 1
fi
kill "$client_one" "$client_two" 2>/dev/null || true
# The last window is gone: the dock stays, showing the pinned launchers.
sleep 0.5
xdotool search --name '^MRX Dock$' >/dev/null 2>&1 || {
    echo "Dock should stay on an empty desktop" >&2
    exit 1
}
echo "PASS: dock hides with windows, reveals on hover, focuses, closes, and stays as a launcher when empty"

# A notification sent over D-Bus shows as a card; clicking it dismisses it.
notify_call() {
    gdbus call --session --dest org.freedesktop.Notifications \
        --object-path /org/freedesktop/Notifications --method "org.freedesktop.Notifications.$@"
}
gdbus monitor --session --dest org.freedesktop.Notifications >"$runtime/notify-signals.log" 2>&1 &
notify_monitor=$!
sleep 0.5
notify_call Notify smoke 0 "" "MRX smoke" "<b>plain</b> body" "[]" "{}" 0 >/dev/null
toast_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Notifications$' | head -n1)"
sleep 0.5
"$shape_probe" "$toast_id" 360 76
xdotool mousemove --window "$toast_id" 180 38 click 1
for _ in $(seq 1 50); do
    grep -q "NotificationClosed (uint32 1, uint32 2)" "$runtime/notify-signals.log" && break
    sleep 0.1
done
grep -q "NotificationClosed (uint32 1, uint32 2)" "$runtime/notify-signals.log" || {
    cat "$runtime/notify-signals.log" >&2
    echo "Dismissal was not announced" >&2
    exit 1
}
notify_call Notify smoke 0 "" "short" "" "[]" "{}" 300 >/dev/null
sleep 1.5
if xdotool search --name '^MRX Notifications$' >/dev/null 2>&1; then
    echo "Expired notification stayed visible" >&2
    exit 1
fi
kill "$notify_monitor" 2>/dev/null || true
echo "PASS: notifications show, dismiss with a D-Bus signal and expire"

# The Apps panel control opens the same pooled popup in launcher mode.
xdotool mousemove --window "$right_panel_id" 414 21 click 1
wait_for_log "[MRX-POPUP] shown mode= popup  page= launcher"
wait_for_log "[MRX-IPC] applications received count= 1"
xwininfo -id "$popup_id" | grep -q "Width: 420" || {
    xwininfo -id "$popup_id"
    echo "Launcher popup did not resize to 420px width" >&2
    exit 1
}
xwininfo -id "$popup_id" | grep -q "Height: 500" || {
    xwininfo -id "$popup_id"
    echo "Launcher popup did not resize to 500px height" >&2
    exit 1
}
"$shape_probe" "$popup_id" 420 500
xdotool mousemove --window "$popup_id" 200 77 click 1
xdotool type --clearmodifiers "Smoke"
wait_for_log "[MRX-IPC] application search results count= 1"
xdotool mousemove --window "$popup_id" 200 155 click 1
wait_for_log "[MRX-IPC] application launch completed:"
wait_for_log "[MRX-IPC] process records received count= 1"
wait_for_log "[MRX-POPUP] dismissed= application-launched"
echo "PASS: Qt Quick launcher searches, launches a real XDG application and closes"

# Reopening must clear the old query and reload the full list.
xdotool mousemove --window "$right_panel_id" 414 21 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup  page= launcher" 2
wait_for_log_count "[MRX-IPC] applications received count= 1" 2
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 2
echo "PASS: Qt Quick launcher resets and reloads when reopened"

xdotool mousemove --window "$right_panel_id" 895 21 click 2
wait_for_log_count "[MRX-POPUP] shown mode= popup" 3
xdotool mousemove 20 200 click 1
wait_for_log "[MRX-POPUP] dismissed= outside-click"

# The clock opens the control centre, which reads and operates the system tools.
xdotool mousemove --window "$right_panel_id" 480 21 click 1
wait_for_log "[MRX-POPUP] shown mode= popup  page= control"
for _ in $(seq 1 50); do
    grep -q "wpctl get-volume" "$runtime/controls.log" 2>/dev/null && break
    sleep 0.1
done
sleep 1
popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
"$shape_probe" "$popup_id" 460 580
xdotool mousemove --window "$popup_id" 330 143 click 1
for _ in $(seq 1 50); do
    grep -q "wpctl set-mute" "$runtime/controls.log" && break
    sleep 0.1
done
grep -q "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" "$runtime/controls.log" || {
    cat "$runtime/controls.log" >&2
    echo "Control centre mute did not reach wpctl" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 3
echo "PASS: control centre opens from the clock and operates audio"

# Keyboard shortcuts reach the shell through the WM.
xdotool key super+i
wait_for_log "[MRX-POPUP] shown mode= popup  page= settings"
sleep 1
if ! xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Popup$' >/dev/null 2>&1; then
    # One retry: on a slow software renderer the first request can lose a race
    # with the previous popup closing.
    echo "Settings popup missing after the first request; retrying" >&2
    xdotool key super+i
    sleep 1.5
fi
popup_id="$(timeout 10s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')" || {
    xwininfo -root -tree | grep -i "MRX" >&2 || true
    grep -a "MRX-POPUP\|MRX-IPC.*settings\|WARNING\|CRITICAL" "$qt_log" | tail -n 25 >&2 || true
    echo "Settings popup did not become visible" >&2
    exit 1
}
"$shape_probe" "$popup_id" 1040 800
# "+" on window gaps (default 8) is saved by the WM. The settings page builds
# its rows when it opens, which a software renderer can take a moment over, so
# a click that arrives too early is repeated once (a landed click saves 10 and a
# second one is only sent while the file still says 8).
sleep 2
for attempt in 1 2 3; do
    grep -q "^gaps = 10" "$MRX_CONFIG_HOME/settings.toml" 2>/dev/null && break
    xdotool mousemove --window "$popup_id" 962 657 click 1
    for _ in $(seq 1 30); do
        grep -q "^gaps = 10" "$MRX_CONFIG_HOME/settings.toml" 2>/dev/null && break
        sleep 0.1
    done
done
grep -q "^gaps = 10" "$MRX_CONFIG_HOME/settings.toml" || {
    cat "$MRX_CONFIG_HOME/settings.toml" >&2
    xwininfo -id "$popup_id" >&2 || true
    xdotool getmouselocation >&2 || true
    grep -a "WARNING\|CRITICAL\|qml:" "$qt_log" | tail -n 25 >&2 || true
    echo "Settings page did not save the gap size" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 4
xdotool key super+v
wait_for_log "[MRX-POPUP] shown mode= popup  page= clipboard"
sleep 0.5
popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
xdotool windowfocus "$popup_id" 2>/dev/null || true
sleep 0.3
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 5
echo "PASS: shortcuts open settings and clipboard; a settings change is saved"

if [[ "${MRX_QT_POPUP_STRESS:-0}" == "1" ]]; then
# Stress the pooled popup for 1,000 open/close cycles.
focus_before_stress="$focused_window"
rss_before_kb="$(awk '/^VmRSS:/ { print $2; exit }' "/proc/$qt_pid/status")"
xdotool mousemove --window "$right_panel_id" 895 21
for cycle in $(seq 1 1000); do
    xdotool click 1
    sleep 0.01
    xdotool key Escape
    sleep 0.01
done
wait_for_log_count "[MRX-POPUP] shown mode= popup" 1003
wait_for_log_count "[MRX-POPUP] dismissed= escape" 1001
xdotool click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 1004
popup_id_after="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
[[ "$popup_id_after" == "$popup_id" ]] || {
    echo "Popup was recreated instead of reusing its pooled X11 window" >&2
    exit 1
}
mapfile -t popup_windows_after_stress < <(xdotool search --name '^MRX Qt Quick Prototype Popup$' 2>/dev/null || true)
[[ "${#popup_windows_after_stress[@]}" -eq 1 && "${popup_windows_after_stress[0]}" == "$popup_id" ]] || {
    printf 'Popup X11 window count grew during stress: %s\\n' "${#popup_windows_after_stress[@]}" >&2
    printf '%s\\n' "${popup_windows_after_stress[@]}" >&2
    exit 1
}
mapfile -t panels_after_stress < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
[[ "${#panels_after_stress[@]}" -eq 2 ]] || {
    echo "Panel window count changed during popup stress" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 1002
focus_after_stress="$(python3 - <<'PY'
import ctypes
import ctypes.util
x11 = ctypes.cdll.LoadLibrary(ctypes.util.find_library("X11"))
x11.XOpenDisplay.restype = ctypes.c_void_p
x11.XGetInputFocus.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_int)]
x11.XGetInputFocus.restype = ctypes.c_int
x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
x11.XCloseDisplay.restype = ctypes.c_int
display = x11.XOpenDisplay(None)
if not display: raise SystemExit("XOpenDisplay failed")
focused = ctypes.c_ulong()
revert_to = ctypes.c_int()
try:
    if not x11.XGetInputFocus(display, ctypes.byref(focused), ctypes.byref(revert_to)):
        raise SystemExit("XGetInputFocus failed")
    print(focused.value)
finally:
    x11.XCloseDisplay(display)
PY
)"
[[ "$focus_after_stress" == "$focus_before_stress" ]] || {
    printf 'Focus leaked across popup stress: before=%s after=%s\\n' "$focus_before_stress" "$focus_after_stress" >&2
    exit 1
}
rss_after_kb="$(awk '/^VmRSS:/ { print $2; exit }' "/proc/$qt_pid/status")"
rss_growth_kb=$((rss_after_kb - rss_before_kb))
(( rss_growth_kb <= 65536 )) || {
    printf 'Popup RSS grew by %s KiB over 1,000 cycles (limit 65536 KiB)\\n' "$rss_growth_kb" >&2
    exit 1
}
echo "PASS: 1,000 popup cycles reused one X11 window with stable focus, panel count and bounded RSS"
else
    echo "SKIP: 1,000-cycle popup stress (run workflow_dispatch: Qt Quick popup stress)"
fi

# Remove the right monitor while its panel-owned popup is open.
shown_before_remove="$(grep -F -c "[MRX-POPUP] shown mode= popup" "$qt_log" 2>/dev/null || true)"
xdotool mousemove --window "$right_panel_id" 895 21 click 2
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((shown_before_remove + 1))"
xrandr --delmonitor MRX-RIGHT
wait_for_log "[MRX-POPUP] dismissed= monitor-removed"
wait_for_log "[MRX-SCREEN] panel removed monitor="
wait_for_regex 'monitorCount=[[:space:]]+1'
remaining_panel_count=0
for _ in $(seq 1 50); do
    mapfile -t remaining_panel_ids < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    remaining_panel_count="${#remaining_panel_ids[@]}"
    if [[ "$remaining_panel_count" -eq 1 ]]; then break; fi
    sleep 0.1
done
[[ "$remaining_panel_count" -eq 1 ]] || {
    printf 'Expected one panel after right-monitor removal, found %s\n' "$remaining_panel_count" >&2
    exit 1
}
left_x="$(xwininfo -id "${remaining_panel_ids[0]}" | awk '/Absolute upper-left X:/ { print $4; exit }')"
[[ "$left_x" == "0" ]] || { echo "Left panel moved after right-monitor removal" >&2; exit 1; }
if xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Popup$' >/dev/null 2>&1; then
    echo "Popup remained visible after its owning monitor was removed" >&2
    exit 1
fi
echo "PASS: removing a monitor dismisses its popup and removes only its panel"

# Re-add the right monitor; the panel and popup controller must register again.
right_input_regions_before_readd="$(grep -F -c "[MRX-X11] panel input region snapshot-ready monitor= MRX-RIGHT" "$qt_log" 2>/dev/null || true)"
xrandr --setmonitor MRX-RIGHT 960/254x720/190+960+180 none
wait_for_regex 'monitorCount=[[:space:]]+2'
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 3
# Where the panel ends up is checked on the window itself below. It may be created in place,
# so no geometry correction is logged.
wait_for_log_count "[MRX-X11] panel input region snapshot-ready monitor= MRX-RIGHT" "$((right_input_regions_before_readd + 3))"
restored_panel_count=0
for _ in $(seq 1 50); do
    mapfile -t restored_panel_ids < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    restored_panel_count="${#restored_panel_ids[@]}"
    if [[ "$restored_panel_count" -eq 2 ]]; then break; fi
    sleep 0.1
done
[[ "$restored_panel_count" -eq 2 ]] || {
    printf 'Expected two panels after right-monitor re-addition, found %s\n' "$restored_panel_count" >&2
    exit 1
}
restored_right_panel_id=""
for _ in $(seq 1 50); do
    for candidate in "${restored_panel_ids[@]}"; do
        panel_at="$(xwininfo -id "$candidate" | awk '/Absolute upper-left X:/ { x=$4 } /Absolute upper-left Y:/ { print x "," $4; exit }')"
        if [[ "$panel_at" == "960,180" ]]; then restored_right_panel_id="$candidate"; fi
    done
    [[ -n "$restored_right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$restored_right_panel_id" ]] || { echo "Right panel was not recreated at x=960" >&2; exit 1; }
right_panel_y="$(xwininfo -id "$restored_right_panel_id" | awk '/Absolute upper-left Y:/ { print $4; exit }')"
[[ "$right_panel_y" == "180" ]] || { echo "Right panel was not recreated at its nonzero y=180 origin (y=$right_panel_y)" >&2; exit 1; }
panel_id="$restored_right_panel_id"
shown_after_readd="$(grep -F -c "[MRX-POPUP] shown mode= popup" "$qt_log" 2>/dev/null || true)"
xdotool mousemove --window "$restored_right_panel_id" 895 21 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((shown_after_readd + 1))"
popup_id_after_hotplug="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
[[ "$popup_id_after_hotplug" == "$popup_id" ]] || { echo "Popup window was not reused after monitor re-addition" >&2; exit 1; }
printf -v panel_hex '0x%x' "$panel_id"
xprop -id "$popup_id" WM_TRANSIENT_FOR | grep -qi "$panel_hex" || {
    xprop -id "$popup_id" WM_TRANSIENT_FOR
    echo "Reopened popup did not rebind to the recreated right panel" >&2
    exit 1
}
escape_before_hotplug="$(grep -F -c "[MRX-POPUP] dismissed= escape" "$qt_log" 2>/dev/null || true)"
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" "$((escape_before_hotplug + 1))"
echo "PASS: re-added monitor recreates panel and rebinds the shared popup"





# Stop the WM while Qt stays alive, then restart it. The client must report
# disconnect and automatically resubscribe without restarting the UI process.
snapshots_before_first_restart="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
"$ctl" shutdown >/dev/null
socket_removed=0
for _ in $(seq 1 100); do
    if [[ ! -S "$XDG_RUNTIME_DIR/mrx.sock" ]]; then
        socket_removed=1
        break
    fi
    sleep 0.1
done
[[ "$socket_removed" == 1 ]] || {
    cat "$wm_log" >&2
    echo "MRX WM shutdown did not remove its IPC socket" >&2
    exit 1
}
wait "$wm_pid"
wm_pid=""
wait_for_log "[MRX-IPC] subscription reset:"
sleep 0.8

"$wm" >>"$wm_log" 2>&1 &
wm_pid=$!
wm_ready=0
for _ in $(seq 1 100); do
    if "$ctl" ping >/dev/null 2>&1; then
        wm_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        cat "$wm_log" >&2
        echo "MRX WM failed to restart during IPC reconnect test" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$wm_ready" == 1 ]] || {
    cat "$wm_log" >&2
    echo "MRX WM IPC did not recover during reconnect test" >&2
    exit 1
}
wait_for_log_count "[MRX-IPC] snapshot" "$((snapshots_before_first_restart + 1))"
echo "PASS: Qt IPC client detects WM disconnect and automatically resubscribes after restart"

# Replace the WM with a deterministic IPC peer that serves the current
# snapshot but deliberately withholds command responses. The Qt event loop,
# popup input and render loop must remain live until sendCommand times out.
"$ctl" snapshot >"$runtime/snapshot-response.json"
"$ctl" shutdown >/dev/null
socket_removed=0
for _ in $(seq 1 100); do
    if [[ ! -S "$XDG_RUNTIME_DIR/mrx.sock" ]]; then
        socket_removed=1
        break
    fi
    sleep 0.1
done
[[ "$socket_removed" == 1 ]] || { echo "MRX WM did not stop before stalled-command test" >&2; exit 1; }
wait "$wm_pid"
wm_pid=""
snapshots_before_fake="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"

python3 - "$XDG_RUNTIME_DIR/mrx.sock" "$runtime/snapshot-response.json" "$runtime/fake-ipc.log" <<'PY' >"$runtime/fake-ipc-server.log" 2>&1 &
import json, os, socket, sys, threading, time
path, snapshot_path, log_path = sys.argv[1:]
with open(snapshot_path, encoding="utf-8") as stream:
    snapshot_response = json.load(stream)
    snapshot = snapshot_response.get("snapshot", snapshot_response)

def write_log(message):
    with open(log_path, "a", encoding="utf-8") as stream:
        stream.write(message + "\n")
        stream.flush()

def handle(client):
    try:
        data=bytearray()
        while b"\n" not in data:
            chunk=client.recv(4096)
            if not chunk:
                return
            data.extend(chunk)
            if len(data)>65536:
                return
        request=json.loads(data.split(b"\n",1)[0])
        request_id=request["request_id"]
        command=request["request"]["command"]
        write_log("ACCEPT "+command+" request_id="+str(request_id))
        if command=="subscribe":
            acknowledgement={"protocol_version":3,"request_id":request_id,"ok":True,"message":"subscription started"}
            event={"protocol_version":3,"request_id":request_id,"ok":True,"message":"snapshot event","snapshot":snapshot,"sequence":1}
            client.sendall(json.dumps(acknowledgement,separators=(",",":")).encode()+b"\n")
            client.sendall(json.dumps(event,separators=(",",":")).encode()+b"\n")
            write_log("SUBSCRIPTION_SENT keys="+str(list(snapshot)[:8]))
            while client.recv(4096):
                pass
        else:
            write_log("COMMAND "+command+" request_id="+str(request_id))
            # Do not respond: the real QLocalSocket command timer must expire.
            time.sleep(5)
    except Exception as error:
        write_log("ERROR "+repr(error))
        pass
    finally:
        client.close()

server=socket.socket(socket.AF_UNIX)
try:
    server.bind(path)
    os.chmod(path,0o600)
    server.listen(16)
    while True:
        client,_=server.accept()
        threading.Thread(target=handle,args=(client,),daemon=True).start()
finally:
    server.close()
PY
fake_ipc_pid=$!
fake_ready=0
for _ in $(seq 1 50); do
    if [[ -S "$XDG_RUNTIME_DIR/mrx.sock" ]]; then
        fake_ready=1
        break
    fi
    if ! kill -0 "$fake_ipc_pid" 2>/dev/null; then
        cat "$runtime/fake-ipc-server.log" >&2
        echo "Fake stalled IPC server failed to start" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$fake_ready" == 1 ]] || { echo "Fake stalled IPC socket did not appear" >&2; exit 1; }
fake_snapshot_ready=0
for _ in $(seq 1 100); do
    current_snapshots="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
    if (( current_snapshots > snapshots_before_fake )); then
        fake_snapshot_ready=1
        break
    fi
    if ! kill -0 "$fake_ipc_pid" 2>/dev/null; then
        break
    fi
    sleep 0.1
done
[[ "$fake_snapshot_ready" == 1 ]] || {
    cat "$runtime/fake-ipc-server.log" >&2
    cat "$runtime/fake-ipc.log" >&2 2>/dev/null || true
    print_qt_diagnostics "$qt_log" "$qt_pid"
    echo "Qt did not receive a fresh snapshot from the stalled IPC peer" >&2
    exit 1
}

# Workspace 1 is the first chip. The fake peer records the request but never replies.
xdotool mousemove 30 21 click 1
command_seen=0
for _ in $(seq 1 50); do
    if grep -Fq "COMMAND switch_workspace_on_monitor" "$runtime/fake-ipc.log" 2>/dev/null; then
        command_seen=1
        break
    fi
    sleep 0.1
done
[[ "$command_seen" == 1 ]] || {
    cat "$runtime/fake-ipc-server.log" >&2
    echo "Qt workspace command did not reach the stalled IPC peer" >&2
    exit 1
}

# A separate popup interaction must still be processed while the command socket is stalled.
stalled_popup_shows_before="$(grep -F -c "[MRX-POPUP] shown mode= popup" "$qt_log" 2>/dev/null || true)"
# The WM restart above may have caused the Qt host to recreate its panel windows.
# Reacquire the visible right-hand panel instead of using the pre-restart XID.
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r candidate; do
        panel_at="$(xwininfo -id "$candidate" | awk '/Absolute upper-left X:/ { x=$4 } /Absolute upper-left Y:/ { print x "," $4; exit }')"
        if [[ "$panel_at" == 960,* ]]; then right_panel_id="$candidate"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((stalled_popup_shows_before + 1))"
wait_for_log "[MRX-IPC] MRX IPC command timed out"
kill -0 "$qt_pid"
echo "PASS: stalled command response times out while Qt remains interactive and renders"

snapshots_before_restore="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
kill "$fake_ipc_pid" 2>/dev/null || true
wait "$fake_ipc_pid" 2>/dev/null || true
fake_ipc_pid=""

# Restore the real WM and ensure the live Qt client recovers from the fake peer.
"$wm" >>"$wm_log" 2>&1 &
wm_pid=$!
wm_ready=0
for _ in $(seq 1 100); do
    if "$ctl" ping >/dev/null 2>&1; then
        wm_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        cat "$wm_log" >&2
        echo "MRX WM failed to recover after stalled-command test" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$wm_ready" == 1 ]] || { echo "MRX WM IPC did not recover after stalled-command test" >&2; exit 1; }
real_snapshot_ready=0
for _ in $(seq 1 100); do
    current_snapshots="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
    if (( current_snapshots > snapshots_before_restore )); then
        real_snapshot_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        break
    fi
    sleep 0.1
done
[[ "$real_snapshot_ready" == 1 ]] || {
    print_qt_diagnostics "$qt_log" "$qt_pid"
    echo "Qt did not receive a fresh snapshot after restoring the real WM" >&2
    exit 1
}
echo "PASS: Qt IPC subscription recovers from stalled peer back to real WM"

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(protocol.*mismatch|request ID mismatch|frame exceeded|event exceeded|response exceeded|Invalid MRX IPC)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Exercise the non-grab utility fallback as an interactive popup mode.
# It must activate, dismiss on focus loss, and still honour Escape.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-utility.log"
"$binary" --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-IPC] snapshot"
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 2
wait_for_log_count "[MRX-X11] panel input region snapshot-ready monitor=" 2
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_log "[MRX-POPUP] shown mode= utility"
mapfile -t utility_popup_ids < <(timeout 5s xdotool search --sync --onlyvisible --name "^MRX Qt Quick Prototype Popup$")
[[ "${#utility_popup_ids[@]}" -eq 1 ]] || { echo "Expected exactly one utility popup window" >&2; exit 1; }
utility_popup_id="${utility_popup_ids[0]}"
xwininfo -id "$utility_popup_id" | grep -q "Override Redirect State: no" || {
    xwininfo -id "$utility_popup_id"
    echo "Utility fallback unexpectedly created an override-redirect popup" >&2
    exit 1
}
if grep -Fq "[MRX-POPUP] grabs pointer=" "$qt_log"; then
    echo "Utility fallback must not attempt popup pointer/keyboard grabs" >&2
    exit 1
fi
# The popup is dismissed only after it has been active, so make sure it was.
xdotool windowfocus --sync "$utility_popup_id" 2>/dev/null || true
sleep 0.5
xdotool windowfocus --sync "$probe_id"
wait_for_log "[MRX-POPUP] dismissed= focus-out"
if xdotool search --onlyvisible --name "^MRX Qt Quick Prototype Popup$" >/dev/null 2>&1; then
    echo "Utility popup remained visible after focus moved to another X11 window" >&2
    exit 1
fi
echo "PASS: utility fallback dismisses when focus leaves the popup"
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_log_count "[MRX-POPUP] shown mode= utility" 2
xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"
echo "PASS: utility fallback remains keyboard-dismissible without explicit grabs"

# Exercise a real competing keyboard grab after utility-mode coverage so the
# failed grab cannot contaminate the utility fallback acceptance test.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-grab-failure.log"
"$binary" --render-loop=basic --popup-mode=popup >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-IPC] snapshot"
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 2
wait_for_log_count "[MRX-X11] panel input region snapshot-ready monitor=" 2
grab_log="$runtime/keyboard-grab.log"
"$grab_probe" >"$grab_log" 2>&1 &
grab_pid=$!
grab_ready=0
for _ in $(seq 1 50); do
    if grep -q "^KEYBOARD_GRAB_READY$" "$grab_log"; then
        grab_ready=1
        break
    fi
    if ! kill -0 "$grab_pid" 2>/dev/null; then
        cat "$grab_log" >&2
        echo "Keyboard-grab helper exited before acquiring the X11 keyboard" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$grab_ready" == 1 ]] || { cat "$grab_log" >&2; echo "Timed out waiting for X11 keyboard grab" >&2; exit 1; }
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_regex '\[MRX-POPUP\] grabs pointer=[[:space:]]+true[[:space:]]+keyboard=[[:space:]]+false'
wait_for_log "[MRX-POPUP] dismissed= grab-failed"
kill "$grab_pid" 2>/dev/null || true
wait "$grab_pid" 2>/dev/null || true
grab_pid=""
if xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Popup$' >/dev/null 2>&1; then
    echo "Popup remained visible after the keyboard-grab failure path" >&2
    exit 1
fi
# Retry normal popup activation after the competing client releases its keyboard grab.
# This proves the failed attempt did not leave a stale pointer grab behind.
grab_attempts_before_retry="$(grep -F -c "[MRX-POPUP] grabs pointer=" "$qt_log" 2>/dev/null || true)"
shown_before_retry="$(grep -F -c "[MRX-POPUP] shown mode= popup" "$qt_log" 2>/dev/null || true)"
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1
wait_for_log_count "[MRX-POPUP] grabs pointer=" "$((grab_attempts_before_retry + 1))"
wait_for_regex '\[MRX-POPUP\] grabs pointer=[[:space:]]+true[[:space:]]+keyboard=[[:space:]]+true'
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((shown_before_retry + 1))"
xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

echo "PASS: pointer grab succeeds, competing keyboard grab fails, and popup closes safely"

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
 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || {
    echo "Could not reacquire the right panel after the WM restart" >&2
    exit 1
}
panel_id="$right_panel_id"
panel_origin_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
panel_origin_y="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left Y:/ { print $4; exit }')"
[[ "$panel_origin_x" =~ ^-?[0-9]+$ && "$panel_origin_y" =~ ^-?[0-9]+$ ]] || {
    echo "Could not determine the current right panel's absolute origin for the stalled-IPC popup check" >&2
    exit 1
}
xdotool mousemove --sync "$((panel_origin_x + 895))" "$((panel_origin_y + 21))" click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((stalled_popup_shows_before + 1))"
wait_for_log "[MRX-IPC] MRX IPC command timed out"
kill -0 "$qt_pid"
echo "PASS: stalled command response times out while Qt remains interactive and renders"

snapshots_before_restore="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
kill "$fake_ipc_pid" 2>/dev/null || true
wait "$fake_ipc_pid" 2>/dev/null || true
fake_ipc_pid=""

# Restore the real WM and ensure the live Qt client recovers from the fake peer.
"$wm" >>"$wm_log" 2>&1 &
wm_pid=$!
wm_ready=0
for _ in $(seq 1 100); do
    if "$ctl" ping >/dev/null 2>&1; then
        wm_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        cat "$wm_log" >&2
        echo "MRX WM failed to recover after stalled-command test" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$wm_ready" == 1 ]] || { echo "MRX WM IPC did not recover after stalled-command test" >&2; exit 1; }
real_snapshot_ready=0
for _ in $(seq 1 100); do
    current_snapshots="$(grep -F -c "[MRX-IPC] snapshot" "$qt_log" 2>/dev/null || true)"
    if (( current_snapshots > snapshots_before_restore )); then
        real_snapshot_ready=1
        break
    fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then
        break
    fi
    sleep 0.1
done
[[ "$real_snapshot_ready" == 1 ]] || {
    print_qt_diagnostics "$qt_log" "$qt_pid"
    echo "Qt did not receive a fresh snapshot after restoring the real WM" >&2
    exit 1
}
echo "PASS: Qt IPC subscription recovers from stalled peer back to real WM"

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log"
    echo "QML runtime warning/error detected" >&2
    exit 1
fi
if grep -E '\[MRX-IPC\].*(protocol.*mismatch|request ID mismatch|frame exceeded|event exceeded|response exceeded|Invalid MRX IPC)' "$qt_log"; then
    cat "$qt_log"
    echo "MRX IPC client reported a protocol or transport failure" >&2
    exit 1
fi

# Exercise the non-grab utility fallback as an interactive popup mode.
# It must activate, dismiss on focus loss, and still honour Escape.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-utility.log"
"$binary" --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-IPC] snapshot"
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 2
wait_for_log_count "[MRX-X11] panel input region snapshot-ready monitor=" 2
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_log "[MRX-POPUP] shown mode= utility"
mapfile -t utility_popup_ids < <(timeout 5s xdotool search --sync --onlyvisible --name "^MRX Qt Quick Prototype Popup$")
[[ "${#utility_popup_ids[@]}" -eq 1 ]] || { echo "Expected exactly one utility popup window" >&2; exit 1; }
utility_popup_id="${utility_popup_ids[0]}"
xwininfo -id "$utility_popup_id" | grep -q "Override Redirect State: no" || {
    xwininfo -id "$utility_popup_id"
    echo "Utility fallback unexpectedly created an override-redirect popup" >&2
    exit 1
}
if grep -Fq "[MRX-POPUP] grabs pointer=" "$qt_log"; then
    echo "Utility fallback must not attempt popup pointer/keyboard grabs" >&2
    exit 1
fi
# The popup is dismissed only after it has been active, so make sure it was.
xdotool windowfocus --sync "$utility_popup_id" 2>/dev/null || true
sleep 0.5
xdotool windowfocus --sync "$probe_id"
wait_for_log "[MRX-POPUP] dismissed= focus-out"
if xdotool search --onlyvisible --name "^MRX Qt Quick Prototype Popup$" >/dev/null 2>&1; then
    echo "Utility popup remained visible after focus moved to another X11 window" >&2
    exit 1
fi
echo "PASS: utility fallback dismisses when focus leaves the popup"
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_log_count "[MRX-POPUP] shown mode= utility" 2
xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"
echo "PASS: utility fallback remains keyboard-dismissible without explicit grabs"

# Exercise a real competing keyboard grab after utility-mode coverage so the
# failed grab cannot contaminate the utility fallback acceptance test.
kill "$qt_pid" 2>/dev/null || true
wait "$qt_pid" 2>/dev/null || true
qt_pid=""
qt_log="$runtime/qt-grab-failure.log"
"$binary" --render-loop=basic --popup-mode=popup >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log "[MRX-GL]"
wait_for_log "[MRX-IPC] snapshot"
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 2
wait_for_log_count "[MRX-X11] panel input region snapshot-ready monitor=" 2
grab_log="$runtime/keyboard-grab.log"
"$grab_probe" >"$grab_log" 2>&1 &
grab_pid=$!
grab_ready=0
for _ in $(seq 1 50); do
    if grep -q "^KEYBOARD_GRAB_READY$" "$grab_log"; then
        grab_ready=1
        break
    fi
    if ! kill -0 "$grab_pid" 2>/dev/null; then
        cat "$grab_log" >&2
        echo "Keyboard-grab helper exited before acquiring the X11 keyboard" >&2
        exit 1
    fi
    sleep 0.1
done
[[ "$grab_ready" == 1 ]] || { cat "$grab_log" >&2; echo "Timed out waiting for X11 keyboard grab" >&2; exit 1; }
right_panel_id=""
for _ in $(seq 1 50); do
    while IFS= read -r panel_id; do
        panel_x="$(xwininfo -id "$panel_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
        if [[ "$panel_x" == 960 ]]; then right_panel_id="$panel_id"; break; fi
    done < <(xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Panel$' 2>/dev/null || true)
    [[ -n "$right_panel_id" ]] && break
    sleep 0.1
done
[[ -n "$right_panel_id" ]] || { echo "Could not locate the right-hand MRX panel" >&2; exit 1; }
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1

wait_for_regex '\[MRX-POPUP\] grabs pointer=[[:space:]]+true[[:space:]]+keyboard=[[:space:]]+false'
wait_for_log "[MRX-POPUP] dismissed= grab-failed"
kill "$grab_pid" 2>/dev/null || true
wait "$grab_pid" 2>/dev/null || true
grab_pid=""
if xdotool search --onlyvisible --name '^MRX Qt Quick Prototype Popup$' >/dev/null 2>&1; then
    echo "Popup remained visible after the keyboard-grab failure path" >&2
    exit 1
fi
# Retry normal popup activation after the competing client releases its keyboard grab.
# This proves the failed attempt did not leave a stale pointer grab behind.
grab_attempts_before_retry="$(grep -F -c "[MRX-POPUP] grabs pointer=" "$qt_log" 2>/dev/null || true)"
shown_before_retry="$(grep -F -c "[MRX-POPUP] shown mode= popup" "$qt_log" 2>/dev/null || true)"
xdotool mousemove --window "$right_panel_id" 895 21
sleep 0.1
xdotool click 1
wait_for_log_count "[MRX-POPUP] grabs pointer=" "$((grab_attempts_before_retry + 1))"
wait_for_regex '\[MRX-POPUP\] grabs pointer=[[:space:]]+true[[:space:]]+keyboard=[[:space:]]+true'
wait_for_log_count "[MRX-POPUP] shown mode= popup" "$((shown_before_retry + 1))"
xdotool key Escape
wait_for_log "[MRX-POPUP] dismissed= escape"

echo "PASS: pointer grab succeeds, competing keyboard grab fails, and popup closes safely"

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
