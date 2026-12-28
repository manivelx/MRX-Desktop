#!/usr/bin/env bash
# IPC v3 negative-path and concurrency smoke tests against an isolated MRX WM.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WM="$ROOT/target/debug/mrx-wm"
CTL="$ROOT/target/debug/mrxctl"
for file in "$WM" "$CTL"; do
  [[ -x "$file" ]] || { echo "Missing $file; run cargo build --workspace first." >&2; exit 2; }
done
for command_name in xvfb-run python3; do
  command -v "$command_name" >/dev/null || { echo "Missing test dependency: $command_name" >&2; exit 2; }
done

RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/mrx-ipc-protocol.XXXXXX")"
trap 'rm -rf "$RUNTIME"' EXIT INT TERM
export XDG_RUNTIME_DIR="$RUNTIME/runtime"
export MRX_CONFIG_HOME="$RUNTIME/config"
export MRX_TEST_WM="$WM"
export MRX_TEST_CTL="$CTL"
export MRX_TEST_RUNTIME="$RUNTIME"
export XDG_DATA_HOME="$RUNTIME/data"
export XDG_DATA_DIRS="$RUNTIME/system-data"
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME" "$XDG_DATA_HOME/applications"
chmod 700 "$XDG_RUNTIME_DIR"

cat > "$XDG_DATA_HOME/applications/mrx-smoke-editor.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=MRX Smoke Editor
GenericName=Text Editor
Comment=Fixture application for IPC catalog tests
Exec=/usr/bin/true
Icon=accessories-text-editor
Categories=Utility;TextEditor;
Keywords=notes;code;
DESKTOP

# Leave a stale socket inode behind. The WM must safely replace it at startup.
python3 - "$XDG_RUNTIME_DIR/mrx.sock" <<'PY'
import socket, sys
sock=socket.socket(socket.AF_UNIX)
sock.bind(sys.argv[1])
sock.close()
PY

xvfb-run -a -s "-screen 0 1280x1024x24" bash -Eeuo pipefail <<'MRX_TEST'
WM="$MRX_TEST_WM"
CTL="$MRX_TEST_CTL"
RUNTIME="$MRX_TEST_RUNTIME"
"$WM" >"$RUNTIME/wm.log" 2>&1 &
wm_pid=$!
cleanup() {
  kill "$wm_pid" 2>/dev/null || true
  wait "$wm_pid" 2>/dev/null || true
}
trap cleanup EXIT
ready=0
for _ in $(seq 1 100); do
  if "$CTL" ping >/dev/null 2>&1; then ready=1; break; fi
  if ! kill -0 "$wm_pid" 2>/dev/null; then cat "$RUNTIME/wm.log" >&2; exit 1; fi
  sleep 0.1
done
[[ "$ready" == 1 ]] || { cat "$RUNTIME/wm.log" >&2; echo "WM IPC did not become ready" >&2; exit 1; }
[[ -S "$XDG_RUNTIME_DIR/mrx.sock" ]] || { echo "Stale socket was not replaced" >&2; exit 1; }
"$CTL" snapshot >/dev/null

python3 - "$XDG_RUNTIME_DIR/mrx.sock" <<'PY'
import json, os, socket, subprocess, sys, time
path=sys.argv[1]
NL=bytes([10])

def exchange(payload, timeout=3.0):
    client=socket.socket(socket.AF_UNIX)
    client.settimeout(timeout)
    client.connect(path)
    client.sendall(payload)
    data=bytearray()
    while NL not in data:
        chunk=client.recv(4096)
        if not chunk:
            break
        data.extend(chunk)
        if len(data)>65536:
            raise AssertionError("server response exceeded 64 KiB")
    client.close()
    assert data.endswith(NL), data
    return json.loads(data.split(NL,1)[0])

def envelope(version, request_id, command="ping"):
    return json.dumps({
        "protocol_version":version,
        "request_id":request_id,
        "request":{"command":command}
    },separators=(",",":")).encode()+NL

# Partial writes must be reassembled into one complete newline-delimited frame.
client=socket.socket(socket.AF_UNIX)
client.settimeout(3)
client.connect(path)
frame=envelope(3,4101)
client.sendall(frame[:7]); time.sleep(0.02); client.sendall(frame[7:])
response=bytearray()
while NL not in response:
    response.extend(client.recv(4096))
client.close()
parsed=json.loads(response.split(NL,1)[0])
assert parsed["ok"] and parsed["request_id"]==4101 and parsed["message"]=="pong", parsed
print("PASS: IPC v3 accepts fragmented frames and correlates request IDs")

# Subscription setup must be acknowledged before the first correlated snapshot.
client=socket.socket(socket.AF_UNIX)
client.settimeout(3)
client.connect(path)
client.sendall(envelope(3,4106,"subscribe"))
buffer=bytearray()
def read_frame():
    while NL not in buffer:
        chunk=client.recv(4096)
        if not chunk:
            raise AssertionError("subscription closed before expected frame")
        buffer.extend(chunk)
    index=buffer.index(NL)
    frame=bytes(buffer[:index])
    del buffer[:index+1]
    return json.loads(frame)
ack=read_frame()
assert ack["ok"] and ack["request_id"]==4106 and ack["message"]=="subscription started", ack
assert "snapshot" not in ack, ack
event=read_frame()
assert event["ok"] and event["request_id"]==4106 and event.get("snapshot"), event
assert event.get("sequence",0)>0, event

# An idle subscriber must not rebuild snapshots on every 100 ms disconnect probe.
health_before=json.loads(subprocess.check_output(
    [os.environ["MRX_TEST_CTL"], "health"], text=True
))["health"]
builds_before=health_before["snapshot_builds"]
timeouts_before=health_before["snapshot_wait_timeouts"]
time.sleep(0.6)
health_after=json.loads(subprocess.check_output(
    [os.environ["MRX_TEST_CTL"], "health"], text=True
))["health"]
assert health_after["snapshot_builds"]==builds_before, (builds_before,health_after)
assert health_after["snapshot_wait_timeouts"]>timeouts_before, (timeouts_before,health_after)
client.close()
print("PASS: subscription acknowledgement precedes its initial correlated snapshot")

# Two independent subscribers must both receive the latest state after a WM action.
def subscribe(request_id):
    stream=socket.socket(socket.AF_UNIX)
    stream.settimeout(3)
    stream.connect(path)
    stream.sendall(envelope(3,request_id,"subscribe"))
    pending=bytearray()
    def read():
        while NL not in pending:
            chunk=stream.recv(4096)
            if not chunk:
                raise AssertionError("subscriber disconnected before expected update")
            pending.extend(chunk)
        index=pending.index(NL)
        frame=bytes(pending[:index])
        del pending[:index+1]
        return json.loads(frame)
    acknowledgement=read()
    assert acknowledgement["ok"] and acknowledgement["request_id"]==request_id, acknowledgement
    initial=read()
    assert initial.get("snapshot") and initial.get("request_id")==request_id, initial
    return stream,read,initial,request_id

subscribers=[subscribe(4211),subscribe(4212)]
subprocess.run(
    [os.environ["MRX_TEST_CTL"],"workspace","2"],
    check=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True
)
for stream,read,initial,request_id in subscribers:
    update=read()
    assert update.get("request_id")==request_id, update
    assert update.get("sequence",0)>initial.get("sequence",0), update
    assert update.get("snapshot",{}).get("active_workspace")==2, update
    stream.close()
print("PASS: multiple IPC subscribers receive the latest event-driven workspace snapshot")

health_response=json.loads(subprocess.check_output(
    [os.environ["MRX_TEST_CTL"], "health"], text=True
))
health=health_response.get("health")
assert health is not None, health_response
for key in (
    "snapshot_signal_generation",
    "snapshot_builds",
    "snapshot_build_time_us_total",
    "snapshot_build_time_us_max",
    "snapshot_serializations",
    "snapshot_serialization_bytes",
    "snapshot_serialization_time_us_total",
    "snapshot_wait_timeouts",
):
    assert key in health, (key, health)
assert health["snapshot_builds"] >= 2, health
assert health["snapshot_serializations"] >= 2, health
assert health["snapshot_serialization_bytes"] > 0, health
print("PASS: IPC health exposes snapshot build and serialization metrics")

# A valid but unsupported protocol version receives a structured rejection.
response=exchange(envelope(999,4102))
assert not response["ok"] and response["request_id"]==4102, response
assert response.get("error",{}).get("code")=="unsupported_protocol_version", response
print("PASS: unsupported IPC protocol versions are rejected with correlated errors")

# Invalid JSON receives a bounded error response instead of crashing the WM.
response=exchange(b'{"protocol_version":3,"request_id":4103,'+NL)
assert not response["ok"] and response["protocol_version"]==3, response
print("PASS: malformed IPC JSON is rejected without terminating the WM")

# Oversized frames are closed without parsing or unbounded allocation.
client=socket.socket(socket.AF_UNIX); client.settimeout(3); client.connect(path)
client.sendall(b'{"payload":"' + b"x"*65540 + b'"}' + NL)
try:
    oversized_result=client.recv(1)
except ConnectionResetError:
    oversized_result=b""
assert oversized_result==b"", "oversized request was not closed"
client.close()
print("PASS: oversized IPC request frames are rejected")

# A client that connects but never sends a frame must not block other clients.
stalled=socket.socket(socket.AF_UNIX); stalled.settimeout(3); stalled.connect(path)
started=time.monotonic()
response=exchange(envelope(3,4104),timeout=1.0)
elapsed=time.monotonic()-started
assert response["ok"] and response["request_id"]==4104, response
assert elapsed<1.0, elapsed
time.sleep(2.2)
assert stalled.recv(1)==b"", "stalled client was not closed after the server read timeout"
stalled.close()
print("PASS: stalled IPC clients do not block healthy requests and are timed out")

# The server must remain available after every malformed/oversized/stalled client.
response=exchange(envelope(3,4105))
assert response["ok"] and response["request_id"]==4105, response
print("PASS: IPC endpoint remains healthy after negative-path requests")

# The application catalog is discovered in the WM's isolated XDG data home.
response=exchange(envelope(3,4107,"list_applications"))
assert response["ok"], response
applications=response.get("applications",[])
assert len(applications)==1, applications
assert applications[0]["desktop_file_id"]=="mrx-smoke-editor.desktop", applications
assert applications[0]["name"]=="MRX Smoke Editor", applications
print("PASS: IPC lists discovered XDG applications with stable desktop-file IDs")

search=json.dumps({
    "protocol_version":3,
    "request_id":4108,
    "request":{"command":"search_applications","query":"text editor"}
},separators=(",",":")).encode()+NL
response=exchange(search)
assert response["ok"], response
matches=response.get("applications",[])
assert len(matches)==1 and matches[0]["desktop_file_id"]=="mrx-smoke-editor.desktop", matches
print("PASS: IPC application search matches localized metadata and categories")

launch=json.dumps({
    "protocol_version":3,
    "request_id":4109,
    "request":{"command":"launch_application","desktop_file_id":"mrx-smoke-editor.desktop"}
},separators=(",",":")).encode()+NL
response=exchange(launch)
assert response["ok"] and response.get("operation"), response
operation=response["operation"]
assert operation["kind"]=="launch_application", operation
operation_id=operation["id"]
for attempt in range(40):
    poll=json.dumps({
        "protocol_version":3,
        "request_id":4110+attempt,
        "request":{"command":"get_operation","id":operation_id}
    },separators=(",",":")).encode()+NL
    operation_response=exchange(poll)
    operation=operation_response.get("operation",{})
    if operation.get("status") in ("succeeded","failed"):
        break
    time.sleep(0.05)
assert operation.get("status")=="succeeded", operation
assert "pid " in operation.get("message",""), operation
print("PASS: IPC launches a discovered application through the Rust Exec argv parser")

for attempt in range(40):
    processes=exchange(envelope(3,4200+attempt,"list_processes")).get("processes",[])
    launched=[process for process in processes if process["desktop_file_id"]=="mrx-smoke-editor.desktop"]
    if launched and launched[0]["status"]=="exited":
        break
    time.sleep(0.05)
assert launched and launched[0]["status"]=="exited", processes
assert launched[0]["exit_code"]==0, launched
print("PASS: WM supervises and reaps launched application processes")

missing=json.dumps({
    "protocol_version":3,
    "request_id":4250,
    "request":{"command":"launch_application","desktop_file_id":"missing.desktop"}
},separators=(",",":")).encode()+NL
response=exchange(missing)
assert not response["ok"] and response.get("error",{}).get("code")=="application_not_found", response
print("PASS: IPC rejects unknown application IDs without spawning a process")

# A catalog larger than one frame must arrive in pages, and mrxctl must join them.
for n in range(400):
    with open(os.path.join(os.environ["XDG_DATA_HOME"],"applications",f"bulk-{n}.desktop"),"w") as entry:
        entry.write(f"[Desktop Entry]\nType=Application\nName=Bulk {n}\nComment={'x'*120}\nExec=/usr/bin/true\n")
page=exchange(envelope(3,4300,"list_applications"))
assert page["ok"] and 0<len(page["applications"])<401 and page.get("next_offset"), page.get("message")
joined=json.loads(subprocess.check_output([os.environ["MRX_TEST_CTL"],"apps"]))
assert len({a["desktop_file_id"] for a in joined["applications"]})==401, len(joined["applications"])
assert "next_offset" not in joined
print("PASS: large application catalogs are paged and reassembled")
PY

"$CTL" ping >/dev/null
echo "PASS: IPC v3 protocol negative-path smoke complete"
MRX_TEST
