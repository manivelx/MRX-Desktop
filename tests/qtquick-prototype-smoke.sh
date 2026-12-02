#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
wm="$root/target/debug/mrx-wm"
ctl="$root/target/debug/mrxctl"
for file in "$binary" "$wm" "$ctl"; do
    [[ -x "$file" ]] || { echo "Required executable is missing: $file" >&2; exit 1; }
done
for command_name in xvfb-run xdotool xprop xwininfo python3 timeout cc; do
    command -v "$command_name" >/dev/null || {
        echo "Required test command is missing: $command_name" >&2
        exit 1
    }
done

runtime="$(mktemp -d)"
trap 'rm -rf "$runtime"' EXIT
probe="$runtime/x11-input-probe"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-input-probe.c" -lX11 -o "$probe"

xvfb-run -a -s "-screen 0 1280x1024x24" bash -s -- "$binary" "$wm" "$ctl" "$runtime" "$probe" <<'MRX_SMOKE_SCRIPT'
set -Eeuo pipefail
binary="$1"
wm="$2"
ctl="$3"
runtime="$4"
probe="$5"
export XDG_RUNTIME_DIR="$runtime/runtime"
export MRX_CONFIG_HOME="$runtime/config"
export LIBGL_ALWAYS_SOFTWARE=1
export QT_QPA_PLATFORM=xcb
export QT_DEBUG_PLUGINS=1
# Keep CI diagnostics deterministic even if the runner injects Qt logging rules.
unset QT_LOGGING_CONF
export QT_LOGGING_RULES='default.debug=true;default.info=true;default.warning=true;default.critical=true;*.debug=true;*.info=true;*.warning=true;*.critical=true'
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"

wm_log="$runtime/wm.log"
qt_log="$runtime/qt.log"
wm_pid=""
qt_pid=""
fake_ipc_pid=""
probe_pid=""

cleanup() {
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
    ps -o pid,ppid,stat,etime,args -p "$wm_pid" >&2 || true
    echo "----- MRX WM stdout/stderr: $wm_log -----" >&2
    cat "$wm_log" >&2 2>/dev/null || true
    echo "----- end Qt diagnostics -----" >&2
}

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

panel_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Panel
python3 - "$panel_id" <<'PY'
import ctypes
import ctypes.util
import sys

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
image = x11.XGetImage(display, int(sys.argv[1]), 640, 38, 1, 1,
                      ctypes.c_ulong(-1).value, 2)
if not image:
    raise SystemExit("Could not capture panel background pixel")
try:
    pixel = x11.XGetPixel(image, 0, 0)
finally:
    x11.XDestroyImage(image)
rgb = ((pixel >> 16) & 0xff, (pixel >> 8) & 0xff, pixel & 0xff)
if rgb != (0x11, 0x13, 0x18):
    raise SystemExit(f"No-compositor panel background is not opaque #111318: {rgb!r}")
print("PASS: no-compositor panel background pixel is opaque #111318")
PY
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
popup_id_after="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
[[ "$popup_id_after" == "$popup_id" ]] || {
    echo "Popup was recreated instead of reusing its pooled X11 window" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 27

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
xdotool mousemove 209 38 click 1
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
xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 29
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
xdotool mousemove 640 38 click 1
CLICK_THROUGH_READY=0
for _ in $(seq 1 30); do
    if grep -q '^CLICK 640 38
python3 - "$panel_id" <<'PY'
import ctypes
import ctypes.util
import sys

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
image = x11.XGetImage(display, int(sys.argv[1]), 640, 38, 1, 1,
                      ctypes.c_ulong(-1).value, 2)
if not image:
    raise SystemExit("Could not capture panel background pixel")
try:
    pixel = x11.XGetPixel(image, 0, 0)
finally:
    x11.XDestroyImage(image)
rgb = ((pixel >> 16) & 0xff, (pixel >> 8) & 0xff, pixel & 0xff)
if rgb != (0x11, 0x13, 0x18):
    raise SystemExit(f"No-compositor panel background is not opaque #111318: {rgb!r}")
print("PASS: no-compositor panel background pixel is opaque #111318")
PY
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
popup_id_after="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
[[ "$popup_id_after" == "$popup_id" ]] || {
    echo "Popup was recreated instead of reusing its pooled X11 window" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 27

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
xdotool mousemove 209 38 click 1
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
xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 29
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
 "$probe_log"; then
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

python3 - "$panel_id" <<'PY'
import ctypes
import ctypes.util
import sys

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
image = x11.XGetImage(display, int(sys.argv[1]), 640, 38, 1, 1,
                      ctypes.c_ulong(-1).value, 2)
if not image:
    raise SystemExit("Could not capture panel background pixel")
try:
    pixel = x11.XGetPixel(image, 0, 0)
finally:
    x11.XDestroyImage(image)
rgb = ((pixel >> 16) & 0xff, (pixel >> 8) & 0xff, pixel & 0xff)
if rgb != (0x11, 0x13, 0x18):
    raise SystemExit(f"No-compositor panel background is not opaque #111318: {rgb!r}")
print("PASS: no-compositor panel background pixel is opaque #111318")
PY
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
popup_id_after="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
[[ "$popup_id_after" == "$popup_id" ]] || {
    echo "Popup was recreated instead of reusing its pooled X11 window" >&2
    exit 1
}
xdotool key Escape
wait_for_log_count "[MRX-POPUP] dismissed= escape" 27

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
xdotool mousemove 209 38 click 1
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
xdotool mousemove 1110 38 click 1
wait_for_log_count "[MRX-POPUP] shown mode= popup" 29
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
