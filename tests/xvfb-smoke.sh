#!/usr/bin/env bash
# Isolated X11 smoke test. Requires built MRX binaries and X11 test server utilities.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WM="$ROOT/target/debug/mrx-wm"
CTL="$ROOT/target/debug/mrxctl"
GRAPHICS_PROBE="$ROOT/target/debug/mrx-graphics-probe"
SUPERVISOR="$ROOT/session/mrx-wm-supervisor"
for f in "$WM" "$CTL" "$GRAPHICS_PROBE" "$SUPERVISOR"; do
  [[ -x "$f" ]] || { echo "Missing $f; run cargo build --workspace first." >&2; exit 2; }
done
for c in xdpyinfo xprop xwininfo xrandr python3 cc; do
  command -v "$c" >/dev/null 2>&1 || { echo "Missing test dependency: $c" >&2; exit 2; }
done

RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/mrx-xvfb.XXXXXX")"
export XDG_RUNTIME_DIR="$RUNTIME/runtime"
export MRX_CONFIG_HOME="$RUNTIME/config"
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"
cc "$ROOT/tests/x11-test-client.c" -o "$RUNTIME/x11-test-client" -lX11
cc "$ROOT/tests/x11-pointer-warp.c" -o "$RUNTIME/x11-pointer-warp" -lX11
XVFB_PID=""; WM_PID=""; XTERM_PID=""; DOCK_PID=""; SUB_PID=""; FIXTURE_PID=""
cleanup() {
  [[ -n "$SUB_PID" ]] && kill "$SUB_PID" 2>/dev/null || true
  [[ -n "$FIXTURE_PID" ]] && kill "$FIXTURE_PID" 2>/dev/null || true
  [[ -n "$DOCK_PID" ]] && kill "$DOCK_PID" 2>/dev/null || true
  [[ -n "$XTERM_PID" ]] && kill "$XTERM_PID" 2>/dev/null || true
  [[ -n "$WM_PID" ]] && kill "$WM_PID" 2>/dev/null || true
  [[ -n "$WM_PID" ]] && wait "$WM_PID" 2>/dev/null || true
  [[ -n "$XVFB_PID" ]] && kill "$XVFB_PID" 2>/dev/null || true
  rm -rf "$RUNTIME"
}
trap cleanup EXIT INT TERM

if [[ "${MRX_USE_EXISTING_DISPLAY:-0}" == "1" ]]; then
  [[ -n "${DISPLAY:-}" ]] || { echo "MRX_USE_EXISTING_DISPLAY requires DISPLAY" >&2; exit 2; }
  xdpyinfo >/dev/null || { echo "Cannot connect to supplied DISPLAY=$DISPLAY" >&2; exit 1; }
  echo "PASS: using supplied nested X11 display $DISPLAY"
else
  command -v Xvfb >/dev/null 2>&1 || { echo "Missing test dependency: Xvfb" >&2; exit 2; }
  Xvfb -displayfd 3 -screen 0 1920x1080x24 -nolisten tcp -ac >"$RUNTIME/xvfb.log" 2>&1 3>"$RUNTIME/display-number" &
  XVFB_PID=$!
  for _ in $(seq 1 50); do [[ -s "$RUNTIME/display-number" ]] && break; sleep 0.1; done
  [[ -s "$RUNTIME/display-number" ]] || { cat "$RUNTIME/xvfb.log" >&2; exit 1; }
  export DISPLAY=":$(cat "$RUNTIME/display-number")"
  for _ in $(seq 1 50); do
    if xdpyinfo >/dev/null 2>&1; then break; fi
    sleep 0.1
  done
  xdpyinfo >/dev/null || { cat "$RUNTIME/xvfb.log" >&2; exit 1; }
  echo "PASS: X11 test server 1920x1080 X11 server started"
fi

# Create clients before the WM claims SubstructureRedirect. Startup adoption
# must retain EWMH ABOVE/BELOW layers and an unmapped ICCCM Iconic client.
cc "$ROOT/tests/create-preexisting-clients.c" -o "$RUNTIME/create-preexisting-clients" -lX11
"$RUNTIME/create-preexisting-clients" >"$RUNTIME/preexisting-clients.txt" &
FIXTURE_PID=$!
for _ in $(seq 1 30); do [[ -s "$RUNTIME/preexisting-clients.txt" ]] && break; sleep 0.1; done
[[ -s "$RUNTIME/preexisting-clients.txt" ]] || { echo "FAIL: startup fixture did not publish window IDs" >&2; exit 1; }
read -r STARTUP_ABOVE STARTUP_BELOW STARTUP_HIDDEN STARTUP_OFFDESKTOP STARTUP_PARENT STARTUP_MODAL <"$RUNTIME/preexisting-clients.txt"

# Extensions needed for later compositing experiments. Their presence does not
# imply hardware acceleration; X11 test server is a software test server.
EXTENSIONS="$(xdpyinfo -queryExtensions)"
for ext in Composite DAMAGE RANDR XFIXES GLX RENDER; do
  if grep -qi "$ext" <<<"$EXTENSIONS"; then echo "PASS: X11 extension advertised: $ext";
  else echo "WARN: X11 extension unavailable in X11 test server: $ext"; fi
done

# Exercise Composite capture, Damage tracking and off-screen XRender composition
# against one disposable override-redirect test window. No managed clients are redirected.
"$GRAPHICS_PROBE" | tee "$RUNTIME/graphics-probe.log"
grep -Fq "PASS: XRender" "$RUNTIME/graphics-probe.log" || { echo "FAIL: XRender composition probe did not pass" >&2; exit 1; }

MRX_WM_BIN="$WM" MRX_CTL_BIN="$CTL" MRX_WM_LOG="$RUNTIME/wm.log" "$SUPERVISOR" >"$RUNTIME/supervisor.log" 2>&1 &
WM_PID=$!
for _ in $(seq 1 50); do
  if "$CTL" ping >/dev/null 2>&1; then break; fi
  sleep 0.1
done
"$CTL" ping >/dev/null || { cat "$RUNTIME/wm.log" >&2; exit 1; }
echo "PASS: MRX WM IPC responds"

HEALTH_JSON="$("$CTL" health)"
python3 - "$HEALTH_JSON" <<'PY'
import json,sys
health=json.loads(sys.argv[1])['health']
assert health['pid']>0 and health['uptime_ms']>=0, health
assert health['monitor_count']>=1 and health['active_ipc_clients']>=1, health
assert health['managed_windows']>=1, health
assert all(health[key]>=0 for key in ('operations_queued','operations_succeeded','operations_failed')), health
print('PASS: IPC health reports process, uptime, X11 clients, monitors and operation metrics')
PY

# Kill the managed child unexpectedly; the supervisor must restart it and
# restore a healthy IPC endpoint without terminating the session supervisor.
OLD_CHILD="$(cat "$XDG_RUNTIME_DIR/mrx-wm.pid")"
kill -KILL "$OLD_CHILD"
RESTARTED=0
for _ in $(seq 1 100); do
  NEW_CHILD="$(cat "$XDG_RUNTIME_DIR/mrx-wm.pid" 2>/dev/null || true)"
  if [[ -n "$NEW_CHILD" && "$NEW_CHILD" != "$OLD_CHILD" ]] && "$CTL" ping >/dev/null 2>&1; then
    RESTARTED=1
    break
  fi
  sleep 0.1
done
[[ "$RESTARTED" == 1 ]] || { echo "FAIL: WM supervisor did not recover after child crash" >&2; cat "$RUNTIME/supervisor.log" "$RUNTIME/wm.log" >&2; exit 1; }
HEALTH_AFTER_RESTART="$("$CTL" health)"
python3 - "$HEALTH_AFTER_RESTART" "$NEW_CHILD" <<'PY'
import json,sys
health=json.loads(sys.argv[1])['health']
assert health['pid']==int(sys.argv[2]), health
PY
echo "PASS: supervisor restarts crashed WM child and restores IPC health"

queue_operation() {
  local response
  response="$("$CTL" "$@")"
  python3 -c 'import json,sys; print(json.load(sys.stdin)["operation"]["id"])' <<<"$response"
}
await_operation() {
  local id="$1" expected="$2" response status
  for _ in $(seq 1 40); do
    response="$("$CTL" operation "$id")"
    status="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["operation"]["status"])' <<<"$response")"
    if [[ "$status" == "$expected" ]]; then printf '%s' "$response"; return 0; fi
    sleep 0.05
  done
  echo "FAIL: operation $id did not reach $expected" >&2
  "$CTL" operation "$id" >&2 || true
  return 1
}

OP_OK_ID="$(queue_operation workspace 1)"
OP_OK_RESULT="$(await_operation "$OP_OK_ID" succeeded)"
python3 - "$OP_OK_RESULT" <<'PY'
import json,sys
op=json.loads(sys.argv[1])['operation']
assert op['kind']=='switch_workspace' and op['status']=='succeeded', op
PY
OP_BAD_ID="$(queue_operation workspace 999)"
OP_BAD_RESULT="$(await_operation "$OP_BAD_ID" failed)"
python3 - "$OP_BAD_RESULT" <<'PY'
import json,sys
op=json.loads(sys.argv[1])['operation']
assert op['status']=='failed' and op['error']['code']=='invalid_workspace', op
PY
OP_MISSING_ID="$(queue_operation focus 4294967295)"
OP_MISSING_RESULT="$(await_operation "$OP_MISSING_ID" failed)"
python3 - "$OP_MISSING_RESULT" <<'PY'
import json,sys
op=json.loads(sys.argv[1])['operation']
assert op['status']=='failed' and op['error']['code']=='window_not_found', op
PY
echo "PASS: IPC operations expose queued/completed/failed states and structured error categories"

run_operation() {
  local id result
  id="$(queue_operation "$@")"
  result="$(await_operation "$id" succeeded)"
  printf '%s' "$result"
}
assert_gaps() {
  local expected="$1"
  python3 - "$MRX_CONFIG_HOME/settings.toml" "$expected" <<'PY'
import sys,tomllib
with open(sys.argv[1],'rb') as stream: settings=tomllib.load(stream)
assert settings['appearance']['gaps']==int(sys.argv[2]), settings
PY
}
run_operation set appearance.gaps 13 >/dev/null
assert_gaps 13
run_operation undo >/dev/null
assert_gaps 8
run_operation set appearance.gaps 14 >/dev/null
run_operation profile export baseline >/dev/null
[[ -f "$MRX_CONFIG_HOME/profiles/baseline.toml" ]] || { echo "FAIL: settings profile was not exported" >&2; exit 1; }
run_operation set appearance.gaps 16 >/dev/null
run_operation profile import baseline >/dev/null
assert_gaps 14
run_operation undo >/dev/null
assert_gaps 16
run_operation reset >/dev/null
assert_gaps 8
run_operation undo >/dev/null
assert_gaps 16
BAD_PROFILE_ID="$(queue_operation profile export ../escape)"
BAD_PROFILE_RESULT="$(await_operation "$BAD_PROFILE_ID" failed)"
python3 - "$BAD_PROFILE_RESULT" <<'PY'
import json,sys
op=json.loads(sys.argv[1])['operation']
assert op['error']['code']=='profile_export_failed', op
PY
echo "PASS: settings undo/reset, profile import/export and profile path validation"

SUBSCRIPTION_LOG="$RUNTIME/subscription.log"
"$CTL" subscribe >"$SUBSCRIPTION_LOG" 2>&1 &
SUB_PID=$!
SUB_ACTIVE=0
for _ in $(seq 1 30); do
  ACTIVE="$("$CTL" health | python3 -c 'import json,sys; print(json.load(sys.stdin)["health"]["active_subscriptions"])')"
  if [[ "$ACTIVE" -ge 1 ]]; then SUB_ACTIVE=1; break; fi
  sleep 0.1
done
[[ "$SUB_ACTIVE" == 1 ]] || { echo "FAIL: IPC snapshot subscription did not become active" >&2; exit 1; }
for workspace in 2 1 2 1 2 1; do
  run_operation workspace "$workspace" >/dev/null
  sleep 0.15
done
kill "$SUB_PID" 2>/dev/null || true
wait "$SUB_PID" 2>/dev/null || true
SUB_PID=""
SUB_HEALTH=""
for _ in $(seq 1 30); do
  SUB_HEALTH="$("$CTL" health)"
  ACTIVE="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["health"]["active_subscriptions"])' <<<"$SUB_HEALTH")"
  if [[ "$ACTIVE" == 0 ]]; then break; fi
  sleep 0.1
done
python3 - "$SUBSCRIPTION_LOG" "$SUB_HEALTH" <<'PY'
import json,sys
events=[]
for line in open(sys.argv[1],encoding='utf-8'):
    try:
        event=json.loads(line)
    except json.JSONDecodeError:
        continue
    if event.get('sequence') is not None:
        events.append(event['sequence'])
health=json.loads(sys.argv[2])['health']
assert len(events)>=2, events
assert all(a<b for a,b in zip(events,events[1:])), events
assert health['active_subscriptions']==0, health
assert health['subscription_events_sent']>=len(events), health
assert health['subscription_bytes_sent']>0 and health['subscription_disconnects']>=1, health
PY
echo "PASS: snapshot subscriptions report monotonic sequence, traffic and disconnect metrics"

STARTUP_ADOPTED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$STARTUP_ABOVE" "$STARTUP_BELOW" "$STARTUP_HIDDEN" "$STARTUP_OFFDESKTOP" "$STARTUP_PARENT" "$STARTUP_MODAL" <<'PY'
import json, sys
data=json.load(open(sys.argv[1],encoding='utf-8'))
windows={str(w['id']):w for w in data['windows']}
a,b,h,off,parent,modal=(windows.get(v) for v in sys.argv[2:])
raise SystemExit(0 if a and a.get('above') and b and b.get('below') and h and h.get('minimized')
                 and off and not off.get('minimized') and off.get('workspace')==2
                 and parent and modal and modal.get('modal') and modal.get('transient_for')==int(sys.argv[6])
                 and modal.get('floating') else 1)
PY
  then STARTUP_ADOPTED=1; break; fi
  sleep 0.1
done
[[ "$STARTUP_ADOPTED" == 1 ]] || { echo "FAIL: startup adoption lost initial EWMH/ICCCM state" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
xprop -id "$STARTUP_HIDDEN" WM_STATE | grep -Eq 'Iconic|=[[:space:]]*3([,[:space:]]|$)'
printf -v MODAL_HEX '0x%x' "$STARTUP_MODAL"
printf -v STARTUP_ABOVE_HEX '0x%x' "$STARTUP_ABOVE"
xprop -root _NET_ACTIVE_WINDOW | grep -qi "$MODAL_HEX" || { echo "FAIL: startup did not prioritize the modal dialog" >&2; exit 1; }
"$CTL" focus "$STARTUP_PARENT" >/dev/null
xprop -root _NET_ACTIVE_WINDOW | grep -qi "$MODAL_HEX" || { echo "FAIL: parent focus request escaped modal dialog" >&2; exit 1; }
echo "PASS: startup adopts ICCCM transient/modal dialogs and redirects parent focus"

# Verify the core focus-follows-pointer setting against real X11 EnterNotify
# events. The modal parent must still redirect focus to its modal descendant.
run_operation set window.focus_follows_pointer true >/dev/null
"$CTL" snapshot >"$RUNTIME/focus-follows-pointer-settings.json"
python3 - "$RUNTIME/focus-follows-pointer-settings.json" "$STARTUP_ABOVE" <<'PY' >"$RUNTIME/focus-above-point"
import json,sys
with open(sys.argv[1],encoding='utf-8') as f: data=json.load(f)
assert data['settings']['window']['focus_follows_pointer'] is True, data['settings']['window']
window=next(w for w in data['windows'] if str(w['id'])==sys.argv[2])
print(window['x']+max(2,window['width']//2), window['y']+max(2,window['height']//2))
PY
read -r FOCUS_ABOVE_X FOCUS_ABOVE_Y <"$RUNTIME/focus-above-point"
# Move outside all managed clients first so the subsequent warp always emits a crossing.
"$RUNTIME/x11-pointer-warp" 1900 1060
"$RUNTIME/x11-pointer-warp" "$FOCUS_ABOVE_X" "$FOCUS_ABOVE_Y"
POINTER_FOCUS_ABOVE=0
for _ in $(seq 1 30); do
  if xprop -root _NET_ACTIVE_WINDOW | grep -qi "$STARTUP_ABOVE_HEX"; then POINTER_FOCUS_ABOVE=1; break; fi
  sleep 0.05
done
[[ "$POINTER_FOCUS_ABOVE" == 1 ]] || { echo "FAIL: pointer entry did not focus the entered managed window" >&2; xprop -root _NET_ACTIVE_WINDOW >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
"$CTL" snapshot >"$RUNTIME/focus-parent-snapshot.json"
python3 - "$RUNTIME/focus-parent-snapshot.json" "$STARTUP_PARENT" <<'PY' >"$RUNTIME/focus-parent-point"
import json,sys
with open(sys.argv[1],encoding='utf-8') as f: data=json.load(f)
window=next(w for w in data['windows'] if str(w['id'])==sys.argv[2])
print(window['x']+5, window['y']+5)
PY
read -r FOCUS_PARENT_X FOCUS_PARENT_Y <"$RUNTIME/focus-parent-point"
"$RUNTIME/x11-pointer-warp" 1900 1060
"$RUNTIME/x11-pointer-warp" "$FOCUS_PARENT_X" "$FOCUS_PARENT_Y"
POINTER_FOCUS_MODAL=0
for _ in $(seq 1 30); do
  if xprop -root _NET_ACTIVE_WINDOW | grep -qi "$MODAL_HEX"; then POINTER_FOCUS_MODAL=1; break; fi
  sleep 0.05
done
[[ "$POINTER_FOCUS_MODAL" == 1 ]] || { echo "FAIL: pointer focus escaped the modal descendant" >&2; xprop -root _NET_ACTIVE_WINDOW >&2; exit 1; }
run_operation set window.focus_follows_pointer false >/dev/null
"$RUNTIME/x11-pointer-warp" 1900 1060
"$RUNTIME/x11-pointer-warp" "$FOCUS_ABOVE_X" "$FOCUS_ABOVE_Y"
sleep 0.1
xprop -root _NET_ACTIVE_WINDOW | grep -qi "$MODAL_HEX" || { echo "FAIL: disabled focus-follows-pointer still changed active window" >&2; exit 1; }
echo "PASS: focus-follows-pointer honors enable/disable policy and modal focus redirection"

# Exercise the live RandR monitor-object update path. X11 test server can represent
# independent RandR 1.5 monitor objects over a single virtual output; the WM
# must expose those objects in its snapshot after the resource notification.
xrandr --setmonitor MRX-LEFT 960/254x1080/286+0+0 none
xrandr --setmonitor MRX-RIGHT 960/254x1080/286+960+0 none
MONITORS_READY=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
names = {m['name'] for m in data.get('monitors', [])}
raise SystemExit(0 if names == {'MRX-LEFT', 'MRX-RIGHT'} else 1)
PY
  then MONITORS_READY=1; break; fi
  sleep 0.1
done
[[ "$MONITORS_READY" == 1 ]] || {
  echo "FAIL: RandR monitor objects were not refreshed in the WM snapshot" >&2
  xrandr --listmonitors >&2 || true
  cat "$RUNTIME/wm.log" >&2
  exit 1
}
python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
monitors = {m['name']: m for m in data['monitors']}
assert (monitors['MRX-LEFT']['x'], monitors['MRX-LEFT']['y'],
        monitors['MRX-LEFT']['width'], monitors['MRX-LEFT']['height']) == (0, 0, 960, 1080), monitors
assert (monitors['MRX-RIGHT']['x'], monitors['MRX-RIGHT']['y'],
        monitors['MRX-RIGHT']['width'], monitors['MRX-RIGHT']['height']) == (960, 0, 960, 1080), monitors
print('PASS: live RandR resource changes refresh two independent monitor geometries')
PY

# Each monitor owns its own active workspace. Switching one output must not
# change the active workspace of the other output.
"$CTL" workspace 2 MRX-LEFT >/dev/null
"$CTL" workspace 3 MRX-RIGHT >/dev/null
WORKSPACES_APPLIED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
monitors = {m['name']: m for m in data['monitors']}
ok = (monitors.get('MRX-LEFT', {}).get('active_workspace') == 2
      and monitors.get('MRX-RIGHT', {}).get('active_workspace') == 3)
raise SystemExit(0 if ok else 1)
PY
  then WORKSPACES_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$WORKSPACES_APPLIED" == 1 ]] || {
  echo "FAIL: monitor-local workspace switches were not applied" >&2
  "$CTL" snapshot >&2 || true
  cat "$RUNTIME/wm.log" >&2
  exit 1
}
python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
monitors = {m['name']: m for m in data['monitors']}
assert monitors['MRX-LEFT']['active_workspace'] == 2, monitors
assert monitors['MRX-RIGHT']['active_workspace'] == 3, monitors
workspaces = {(w['monitor'], w['id']): w for w in data['workspaces']}
assert workspaces[('MRX-LEFT', 2)]['active'] is True, workspaces
assert workspaces[('MRX-RIGHT', 3)]['active'] is True, workspaces
print('PASS: independent monitor-local workspace state is exposed through IPC')
PY
# Return both outputs to workspace one before testing window lifecycle behavior.
"$CTL" workspace 1 MRX-LEFT >/dev/null
"$CTL" workspace 1 MRX-RIGHT >/dev/null
xprop -root _NET_NUMBER_OF_DESKTOPS _NET_DESKTOP_NAMES _NET_WORKAREA _NET_CLIENT_LIST_STACKING _NET_SUPPORTED >"$RUNTIME/ewmh.txt"
grep -q '_NET_NUMBER_OF_DESKTOPS' "$RUNTIME/ewmh.txt"
grep -q '_NET_DESKTOP_NAMES' "$RUNTIME/ewmh.txt"
grep -q '_NET_WORKAREA' "$RUNTIME/ewmh.txt"
python3 - "$RUNTIME/ewmh.txt" <<'PY'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
line = next((line for line in text.splitlines() if '_NET_WORKAREA' in line), '')
values = [int(value) for value in re.findall(r'\d+', line.split('=', 1)[-1])]
assert len(values) == 36, (len(values), line)
assert values[:4] == [0, 0, 1920, 1080], values[:4]
assert all(values[i:i+4] == [0, 0, 1920, 1080] for i in range(0, 36, 4)), values
print('PASS: EWMH workarea is published for all nine desktops')
PY
grep -q '_NET_CLIENT_LIST_STACKING' "$RUNTIME/ewmh.txt"
echo "PASS: EWMH desktop and client-stacking metadata is published"

"$CTL" snapshot >"$RUNTIME/snapshot.json"
python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    data = json.load(f)
assert data['protocol_version'] == 3, data
assert data['active_workspace'] == 1, data
assert len(data['workspaces']) >= 1, data
assert data.get('monitors'), data
assert all(m['width'] > 0 and m['height'] > 0 for m in data['monitors']), data
assert any(m['focused'] for m in data['monitors']), data
print('PASS: snapshot protocol, initial workspace and RandR monitor geometry')
PY

# Open a persistent subscription before switching workspaces. The client
# must receive an initial snapshot and then a change event without polling.
"$CTL" subscribe >"$RUNTIME/events.jsonl" 2>"$RUNTIME/subscribe.log" &
SUB_PID=$!
EVENTS_READY=0
for _ in $(seq 1 30); do
  if [[ -s "$RUNTIME/events.jsonl" ]]; then EVENTS_READY=1; break; fi
  sleep 0.1
done
[[ "$EVENTS_READY" == 1 ]] || { echo "FAIL: IPC subscription did not emit its initial snapshot" >&2; cat "$RUNTIME/subscribe.log" >&2; exit 1; }

"$CTL" workspace 2 >/dev/null
EVENT_UPDATE=0
for _ in $(seq 1 30); do
  if [[ "$(wc -l <"$RUNTIME/events.jsonl")" -ge 2 ]]; then
    if python3 - "$RUNTIME/events.jsonl" <<'PY'
import json, sys
lines = [line for line in open(sys.argv[1], encoding='utf-8') if line.strip()]
snapshot = json.loads(lines[-1])
raise SystemExit(0 if snapshot['active_workspace'] == 2 else 1)
PY
    then EVENT_UPDATE=1; break; fi
  fi
  sleep 0.1
done
[[ "$EVENT_UPDATE" == 1 ]] || { echo "FAIL: IPC subscription did not emit workspace change" >&2; cat "$RUNTIME/events.jsonl" >&2; cat "$RUNTIME/subscribe.log" >&2; exit 1; }
kill "$SUB_PID" 2>/dev/null || true
wait "$SUB_PID" 2>/dev/null || true
SUB_PID=""
echo "PASS: persistent IPC subscription emits initial and changed snapshots"

"$CTL" snapshot >"$RUNTIME/snapshot.json"
python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    data = json.load(f)
assert data['active_workspace'] == 2, data
print('PASS: workspace switch command')
PY
xprop -root _NET_CURRENT_DESKTOP | grep -q '1'
echo "PASS: EWMH current desktop tracks IPC workspace switch"
python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data=json.load(f)
assert data['active_workspace'] == 2, data
print('PASS: snapshot remains valid after EWMH assertion')
PY

"$CTL" set appearance.gaps 12 >/dev/null
# IPC acknowledges that the action was queued; wait for the event loop to
# apply and persist it instead of racing the asynchronous state transition.
SETTING_APPLIED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
raise SystemExit(0 if data['settings']['appearance']['gaps'] == 12 else 1)
PY
  then SETTING_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$SETTING_APPLIED" == 1 ]] || { echo "FAIL: setting update was not applied" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
echo "PASS: live setting update and persistence"

# Start a client on the currently active workspace after the WM has completed
# workspace and settings operations. Keep it alive so ICCCM close can be tested.
"$RUNTIME/x11-test-client" "MRX X11 test server test client" >"$RUNTIME/xterm-window-id" 2>"$RUNTIME/xterm.log" &
XTERM_PID=$!
sleep 0.5

# Verify a real mapped client is tracked and can be asked to close through ICCCM.
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data=json.load(f)
raise SystemExit(0 if data.get('windows') else 1)
PY
  then break; fi
  sleep 0.1
done
WINDOW_ID="$(python3 - "$RUNTIME/snapshot.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data=json.load(f)
print(data['windows'][0]['id'] if data.get('windows') else '')
PY
)"
[[ -n "$WINDOW_ID" ]] || { echo "FAIL: xterm was not managed" >&2; echo '--- X11 client log ---' >&2; cat "$RUNTIME/xterm.log" >&2; echo '--- root tree ---' >&2; xwininfo -root -tree >&2 || true; echo '--- WM log ---' >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
window = next(w for w in data['windows'] if str(w['id']) == sys.argv[2])
assert window['monitor'] in {m['name'] for m in data['monitors']}, data
print('PASS: managed window has a live monitor assignment')
PY

# Move a live client between independent monitor-local workspaces. The move
# must update both the monitor identity and workspace assignment, and the
# reverse move must restore visibility on the original output.
MOVE_RESULT="$(run_operation move-monitor "$WINDOW_ID" MRX-RIGHT 3)"
MOVE_APPLIED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data=json.load(open(sys.argv[1],encoding='utf-8'))
window=next(w for w in data['windows'] if str(w['id'])==sys.argv[2])
raise SystemExit(0 if window['monitor']=='MRX-RIGHT' and window['workspace']==3 else 1)
PY
  then MOVE_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$MOVE_APPLIED" == 1 ]] || { echo "FAIL: cross-monitor move did not update monitor/workspace state" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
BAD_MOVE_ID="$(queue_operation move-monitor "$WINDOW_ID" MRX-MISSING 1)"
BAD_MOVE_RESULT="$(await_operation "$BAD_MOVE_ID" failed)"
python3 - "$BAD_MOVE_RESULT" <<'PY'
import json,sys
operation=json.loads(sys.argv[1])['operation']
assert operation['error']['code']=='monitor_not_found', operation
PY
run_operation move-monitor "$WINDOW_ID" MRX-LEFT 1 >/dev/null
MOVED_BACK=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json,sys
data=json.load(open(sys.argv[1],encoding='utf-8'))
window=next(w for w in data['windows'] if str(w['id'])==sys.argv[2])
raise SystemExit(0 if window['monitor']=='MRX-LEFT' and window['workspace']==1 else 1)
PY
  then MOVED_BACK=1; break; fi
  sleep 0.1
done
[[ "$MOVED_BACK" == 1 ]] || { echo "FAIL: cross-monitor reverse move did not restore assignment" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
echo "PASS: IPC moves clients across monitors/workspaces and rejects unknown monitor targets"

# Exercise EWMH horizontal+vertical maximize and restoration through real
# ClientMessage requests. The snapshot must reflect both state atoms and
# restore the pre-maximize geometry when both axes are removed.
xwininfo -id "$WINDOW_ID" >"$RUNTIME/before-maximize.txt"
cc "$ROOT/tests/send-net-wm-state.c" -o "$RUNTIME/send-net-wm-state" -lX11
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 1 both
MAXIMIZED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next(w for w in data['windows'] if str(w['id']) == sys.argv[2])
raise SystemExit(0 if window.get('maximized_horz') and window.get('maximized_vert') else 1)
PY
  then MAXIMIZED=1; break; fi
  sleep 0.1
done
[[ "$MAXIMIZED" == 1 ]] || { echo "FAIL: EWMH maximize state was not applied" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 0 both
RESTORED=0
for _ in $(seq 1 30); do
  xwininfo -id "$WINDOW_ID" >"$RUNTIME/after-maximize.txt"
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/before-maximize.txt" "$RUNTIME/after-maximize.txt" "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
def geometry(path):
    lines = open(path, encoding='utf-8').read().splitlines()
    values = {}
    for key in ('Absolute upper-left X', 'Absolute upper-left Y', 'Width', 'Height'):
        line = next((line for line in lines if line.strip().startswith(key + ':')), None)
        assert line is not None, (key, lines)
        values[key] = int(line.split(':', 1)[1].strip())
    return tuple(values[key] for key in ('Absolute upper-left X', 'Absolute upper-left Y', 'Width', 'Height'))
snapshot = json.load(open(sys.argv[3], encoding='utf-8'))
window = next(w for w in snapshot['windows'] if str(w['id']) == sys.argv[4])
if window.get('maximized_horz') or window.get('maximized_vert') or geometry(sys.argv[1]) != geometry(sys.argv[2]):
    raise SystemExit(1)
print('PASS: EWMH maximize/restore round-trip preserves original geometry')
PY
  then RESTORED=1; break; fi
  sleep 0.1
done
[[ "$RESTORED" == 1 ]] || { echo "FAIL: EWMH maximize state did not restore original geometry" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }

# Exercise EWMH hidden/minimize state. The client must remain in the managed
# client list while unmapped, report Iconic WM_STATE, and restore on removal.
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 1 hidden
MINIMIZED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next((w for w in data['windows'] if str(w['id']) == sys.argv[2]), None)
raise SystemExit(0 if window and window.get('minimized') else 1)
PY
  then MINIMIZED=1; break; fi
  sleep 0.1
done
[[ "$MINIMIZED" == 1 ]] || { echo "FAIL: EWMH hidden state did not minimize the client" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
WM_STATE_OUTPUT="$(xprop -id "$WINDOW_ID" WM_STATE || true)"
echo "$WM_STATE_OUTPUT"
grep -Eq 'Iconic|=[[:space:]]*3([,[:space:]]|$)' <<<"$WM_STATE_OUTPUT" || { echo "FAIL: WM_STATE did not become Iconic" >&2; exit 1; }
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 0 hidden
RESTORE_MINIMIZED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next((w for w in data['windows'] if str(w['id']) == sys.argv[2]), None)
raise SystemExit(0 if window and not window.get('minimized') else 1)
PY
  then RESTORE_MINIMIZED=1; break; fi
  sleep 0.1
done
[[ "$RESTORE_MINIMIZED" == 1 ]] || { echo "FAIL: EWMH hidden state did not restore the client" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
WM_STATE_OUTPUT="$(xprop -id "$WINDOW_ID" WM_STATE || true)"
echo "$WM_STATE_OUTPUT"
grep -Eq 'Normal|=[[:space:]]*1([,[:space:]]|$)' <<<"$WM_STATE_OUTPUT" || { echo "FAIL: WM_STATE did not return to Normal" >&2; exit 1; }
echo "PASS: EWMH minimize/restore retains the managed client and WM_STATE"

# Also exercise the ICCCM WM_CHANGE_STATE IconicState/NormalState messages.
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 1 icccm
ICCCM_MINIMIZED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next((w for w in data['windows'] if str(w['id']) == sys.argv[2]), None)
raise SystemExit(0 if window and window.get('minimized') else 1)
PY
  then ICCCM_MINIMIZED=1; break; fi
  sleep 0.1
done
[[ "$ICCCM_MINIMIZED" == 1 ]] || { echo "FAIL: ICCCM WM_CHANGE_STATE did not minimize the client" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 0 icccm
ICCCM_RESTORED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next((w for w in data['windows'] if str(w['id']) == sys.argv[2]), None)
raise SystemExit(0 if window and not window.get('minimized') else 1)
PY
  then ICCCM_RESTORED=1; break; fi
  sleep 0.1
done
[[ "$ICCCM_RESTORED" == 1 ]] || { echo "FAIL: ICCCM WM_CHANGE_STATE did not restore the client" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
echo "PASS: ICCCM WM_CHANGE_STATE minimize/restore lifecycle"

# ABOVE and BELOW are mutually exclusive EWMH stacking states.
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 1 above
ABOVE_SET=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next(w for w in data['windows'] if str(w['id']) == sys.argv[2])
raise SystemExit(0 if window.get('above') and not window.get('below') else 1)
PY
  then ABOVE_SET=1; break; fi
  sleep 0.1
done
[[ "$ABOVE_SET" == 1 ]] || { echo "FAIL: EWMH ABOVE state was not applied" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 1 below
BELOW_SET=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
window = next(w for w in data['windows'] if str(w['id']) == sys.argv[2])
raise SystemExit(0 if window.get('below') and not window.get('above') else 1)
PY
  then BELOW_SET=1; break; fi
  sleep 0.1
done
[[ "$BELOW_SET" == 1 ]] || { echo "FAIL: EWMH BELOW state did not replace ABOVE" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
"$RUNTIME/send-net-wm-state" "$WINDOW_ID" 0 below
echo "PASS: EWMH ABOVE/BELOW state requests are mutually exclusive"

# Reuse the live test client as a dock and reserve 48px at the top edge.

xprop -id "$WINDOW_ID" -f _NET_WM_WINDOW_TYPE 32a -set _NET_WM_WINDOW_TYPE _NET_WM_WINDOW_TYPE_DOCK
xprop -id "$WINDOW_ID" -f _NET_WM_STRUT_PARTIAL 32c -set _NET_WM_STRUT_PARTIAL '0, 0, 48, 0, 0, 0, 0, 0, 0, 1919, 0, 0'
WORKAREA_APPLIED=0
for _ in $(seq 1 30); do
  xprop -root _NET_WORKAREA >"$RUNTIME/workarea.txt"
  if python3 - "$RUNTIME/workarea.txt" <<'PY'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
payload = text.split("=", 1)[-1]
values = [int(v) for v in re.findall(r"\d+", payload)]
raise SystemExit(0 if len(values) >= 4 and values[:4] == [0, 48, 1920, 1032] else 1)
PY
  then WORKAREA_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$WORKAREA_APPLIED" == 1 ]] || {
  echo "FAIL: dock partial strut did not reduce EWMH workarea" >&2
  xprop -id "$WINDOW_ID" _NET_WM_WINDOW_TYPE _NET_WM_STRUT_PARTIAL >&2 || true
  xprop -root _NET_WORKAREA >&2 || true
  cat "$RUNTIME/wm.log" >&2
  exit 1
}
echo "PASS: EWMH dock partial strut reduces usable workarea"
"$CTL" snapshot >"$RUNTIME/snapshot.json"
python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
window = next(w for w in data['windows'] if str(w['id']) == sys.argv[2])
assert window.get('dock') is True, window
assert window.get('focused') is False, window
print('PASS: dock clients remain sticky and do not steal keyboard focus')
PY

# Add a second, vertical dock while the first top dock is active. The
# resulting workarea must reserve both edges without summing same-edge
# struts or allowing a dock to steal focus.
"$RUNTIME/x11-test-client" "MRX secondary dock" >"$RUNTIME/secondary-dock-id" 2>"$RUNTIME/secondary-dock.log" &
DOCK_PID=$!
SECOND_DOCK_ID=""
for _ in $(seq 1 40); do
  SECOND_DOCK_ID="$(cat "$RUNTIME/secondary-dock-id" 2>/dev/null || true)"
  [[ -n "$SECOND_DOCK_ID" ]] && break
  sleep 0.1
done
[[ -n "$SECOND_DOCK_ID" ]] || { echo "FAIL: secondary dock test client did not map" >&2; cat "$RUNTIME/secondary-dock.log" >&2; exit 1; }
xprop -id "$SECOND_DOCK_ID" -f _NET_WM_WINDOW_TYPE 32a -set _NET_WM_WINDOW_TYPE _NET_WM_WINDOW_TYPE_DOCK
xprop -id "$SECOND_DOCK_ID" -f _NET_WM_STRUT_PARTIAL 32c -set _NET_WM_STRUT_PARTIAL '72, 0, 0, 0, 0, 1079, 0, 0, 0, 0, 0, 0'
MULTI_DOCK_APPLIED=0
for _ in $(seq 1 40); do
  xprop -root _NET_WORKAREA >"$RUNTIME/multi-dock-workarea.txt"
  if python3 - "$RUNTIME/multi-dock-workarea.txt" <<'PY'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
values = [int(v) for v in re.findall(r"\d+", text.split("=", 1)[-1])]
raise SystemExit(0 if len(values) >= 4 and values[:4] == [72, 48, 1848, 1032] else 1)
PY
  then MULTI_DOCK_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$MULTI_DOCK_APPLIED" == 1 ]] || {
  echo "FAIL: combined top/left dock workarea was incorrect" >&2
  xprop -root _NET_WORKAREA >&2 || true
  xprop -id "$SECOND_DOCK_ID" _NET_WM_WINDOW_TYPE _NET_WM_STRUT_PARTIAL >&2 || true
  cat "$RUNTIME/wm.log" >&2
  exit 1
}
echo "PASS: simultaneous top and vertical dock struts reserve intersecting edges"

kill "$DOCK_PID" 2>/dev/null || true
wait "$DOCK_PID" 2>/dev/null || true
DOCK_PID=""
SINGLE_DOCK_RESTORED=0
for _ in $(seq 1 40); do
  xprop -root _NET_WORKAREA >"$RUNTIME/restored-dock-workarea.txt"
  if python3 - "$RUNTIME/restored-dock-workarea.txt" <<'PY'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
values = [int(v) for v in re.findall(r"\d+", text.split("=", 1)[-1])]
raise SystemExit(0 if len(values) >= 4 and values[:4] == [0, 48, 1920, 1032] else 1)
PY
  then SINGLE_DOCK_RESTORED=1; break; fi
  sleep 0.1
done
[[ "$SINGLE_DOCK_RESTORED" == 1 ]] || { echo "FAIL: workarea did not recover after vertical dock removal" >&2; xprop -root _NET_WORKAREA >&2 || true; exit 1; }
echo "PASS: removing a dock restores the remaining top-only workarea"

# Set the ICCCM urgency flag on the live client and verify PropertyNotify
# refreshes the shared snapshot rather than leaving a stale initial value.
cc "$ROOT/tests/set-wm-hints.c" -o "$RUNTIME/set-wm-hints" -lX11
"$RUNTIME/set-wm-hints" "$WINDOW_ID"
URGENCY_APPLIED=0
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data = json.load(f)
window = next((w for w in data['windows'] if str(w['id']) == sys.argv[2]), None)
raise SystemExit(0 if window and window.get('urgent') is True else 1)
PY
  then URGENCY_APPLIED=1; break; fi
  sleep 0.1
done
[[ "$URGENCY_APPLIED" == 1 ]] || { echo "FAIL: WM_HINTS urgency did not reach the IPC snapshot" >&2; xprop -id "$WINDOW_ID" WM_HINTS >&2 || true; cat "$RUNTIME/wm.log" >&2; exit 1; }
echo "PASS: ICCCM WM_HINTS urgency updates the live window snapshot"
"$CTL" close "$WINDOW_ID" >/dev/null
for _ in $(seq 1 30); do
  "$CTL" snapshot >"$RUNTIME/snapshot.json"
  if ! python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data=json.load(f)
raise SystemExit(0 if any(str(w['id']) == sys.argv[2] for w in data.get('windows', [])) else 1)
PY
  then break; fi
  sleep 0.1
done
"$CTL" snapshot >"$RUNTIME/snapshot.json"
python3 - "$RUNTIME/snapshot.json" "$WINDOW_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f: data=json.load(f)
assert all(str(w['id']) != sys.argv[2] for w in data.get('windows', [])), data
print('PASS: ICCCM close request removed the managed client')
PY

SHUTDOWN_RESPONSE="$("$CTL" shutdown)"
python3 - "$SHUTDOWN_RESPONSE" <<'PY'
import json,sys
response=json.loads(sys.argv[1])
assert response['operation']['kind']=='shutdown', response
assert response['operation']['status'] in ('queued','succeeded'), response
PY
SHUTDOWN_EXITED=0
for _ in $(seq 1 50); do
  if [[ ! -S "$XDG_RUNTIME_DIR/mrx.sock" ]]; then SHUTDOWN_EXITED=1; break; fi
  sleep 0.1
done
[[ "$SHUTDOWN_EXITED" == 1 ]] || { echo "FAIL: orderly shutdown did not remove the IPC socket" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
wait "$WM_PID"
WM_PID=""
ROOT_SUPPORTED="$(xprop -root _NET_SUPPORTED 2>&1 || true)"
ROOT_CHECK="$(xprop -root _NET_SUPPORTING_WM_CHECK 2>&1 || true)"
echo "Shutdown root-property probe: $ROOT_SUPPORTED | $ROOT_CHECK"
grep -q '_NET_SUPPORTED(ATOM)' <<<"$ROOT_SUPPORTED" && { echo "FAIL: _NET_SUPPORTED survived shutdown" >&2; exit 1; }
grep -q 'window id' <<<"$ROOT_CHECK" && { echo "FAIL: _NET_SUPPORTING_WM_CHECK survived shutdown" >&2; exit 1; }
echo "PASS: IPC shutdown exits cleanly, removes socket and clears WM-owned root properties"

echo "PASS: isolated X11 test server smoke test complete"
echo "NOTE: this does not validate Quickshell rendering, GLX acceleration or NVIDIA hardware."
