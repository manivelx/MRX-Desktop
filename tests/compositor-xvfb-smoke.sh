#!/usr/bin/env bash
# Real XComposite/XDamage/XRender compositor smoke test on an isolated Xvfb.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSITOR="$ROOT/target/debug/mrx-compositor"
[[ -x "$COMPOSITOR" ]] || { echo "Missing $COMPOSITOR; run cargo build --workspace first." >&2; exit 2; }
for command_name in Xvfb xdpyinfo cc; do
  command -v "$command_name" >/dev/null 2>&1 || { echo "Missing test dependency: $command_name" >&2; exit 2; }
done

RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/mrx-compositor.XXXXXX")"
XVFB_PID=""
BACKGROUND_PID=""
CLIENT_PID=""
COMPOSITOR_PID=""
cleanup() {
  for pid in "$CLIENT_PID" "$COMPOSITOR_PID" "$BACKGROUND_PID" "$XVFB_PID"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  for pid in "$CLIENT_PID" "$COMPOSITOR_PID" "$BACKGROUND_PID" "$XVFB_PID"; do
    [[ -n "$pid" ]] && wait "$pid" 2>/dev/null || true
  done
  rm -rf "$RUNTIME"
}
trap cleanup EXIT INT TERM

cc "$ROOT/tests/x11-root-background.c" -o "$RUNTIME/x11-root-background" -lX11
cc "$ROOT/tests/x11-test-client.c" -o "$RUNTIME/x11-test-client" -lX11
cc "$ROOT/tests/x11-root-pixel-check.c" -o "$RUNTIME/x11-root-pixel-check" -lXcomposite -lX11
cc "$ROOT/tests/x11-pointer-warp.c" -o "$RUNTIME/x11-pointer-warp" -lX11
cc "$ROOT/tests/x11-window-color.c" -o "$RUNTIME/x11-window-color" -lX11

Xvfb -displayfd 3 -screen 0 1920x1080x24 -nolisten tcp -ac >"$RUNTIME/xvfb.log" 2>&1 3>"$RUNTIME/display-number" &
XVFB_PID=$!
for _ in $(seq 1 50); do [[ -s "$RUNTIME/display-number" ]] && break; sleep 0.1; done
[[ -s "$RUNTIME/display-number" ]] || { cat "$RUNTIME/xvfb.log" >&2; exit 1; }
export DISPLAY=":$(cat "$RUNTIME/display-number")"
source "$(dirname "${BASH_SOURCE[0]}")/xvfb-randr-fit.sh"
mrx_xvfb_fit_randr_mode
for _ in $(seq 1 50); do xdpyinfo >/dev/null 2>&1 && break; sleep 0.1; done
xdpyinfo >/dev/null || { cat "$RUNTIME/xvfb.log" >&2; exit 1; }

EXTENSIONS="$(xdpyinfo -queryExtensions)"
for extension in Composite DAMAGE RENDER; do
  grep -qi "$extension" <<<"$EXTENSIONS" || { echo "FAIL: Xvfb does not advertise $extension" >&2; exit 1; }
done

"$RUNTIME/x11-root-background" '#123456' >"$RUNTIME/background.log" 2>&1 &
BACKGROUND_PID=$!
for _ in $(seq 1 30); do grep -q '^READY:' "$RUNTIME/background.log" && break; sleep 0.1; done
grep -q '^READY:' "$RUNTIME/background.log" || { cat "$RUNTIME/background.log" >&2; exit 1; }

start_compositor() {
  "$COMPOSITOR" >"$RUNTIME/compositor.log" 2>&1 &
  COMPOSITOR_PID=$!
  for _ in $(seq 1 50); do
    grep -q '^READY: MRX compositor owns ' "$RUNTIME/compositor.log" && return 0
    kill -0 "$COMPOSITOR_PID" 2>/dev/null || break
    sleep 0.1
  done
  cat "$RUNTIME/compositor.log" >&2
  return 1
}
sample_until() {
  local x="$1" y="$2" r="$3" g="$4" b="$5" label="$6"
  for _ in $(seq 1 40); do
    if "$RUNTIME/x11-root-pixel-check" "$x" "$y" "$r" "$g" "$b" 4 >"$RUNTIME/$label.pixel" 2>&1; then
      cat "$RUNTIME/$label.pixel"
      return 0
    fi
    sleep 0.05
  done
  cat "$RUNTIME/$label.pixel" >&2 || true
  cat "$RUNTIME/compositor.log" >&2
  return 1
}

start_compositor
if "$COMPOSITOR" >"$RUNTIME/conflict.log" 2>&1; then
  echo "FAIL: second compositor unexpectedly acquired the manager selection" >&2
  exit 1
fi
grep -Fq 'another compositor already owns' "$RUNTIME/conflict.log" || { cat "$RUNTIME/conflict.log" >&2; exit 1; }
echo "PASS: compositor selection is exclusive and conflicting compositor startup fails closed"

sample_until 900 900 18 52 86 background-before-client
"$RUNTIME/x11-test-client" "MRX compositor smoke client" >"$RUNTIME/client-id" 2>"$RUNTIME/client.log" &
CLIENT_PID=$!
for _ in $(seq 1 30); do [[ -s "$RUNTIME/client-id" ]] && break; sleep 0.1; done
[[ -s "$RUNTIME/client-id" ]] || { cat "$RUNTIME/client.log" >&2; exit 1; }
CLIENT_ID="$(cat "$RUNTIME/client-id")"
sample_until 100 100 255 255 255 client-content

"$RUNTIME/x11-window-color" "$CLIENT_ID" red
sample_until 100 100 255 0 0 damage-updated-client

POINTER_OUTPUT="$("$RUNTIME/x11-pointer-warp" "$CLIENT_ID" center 2>&1)"
printf '%s\n' "$POINTER_OUTPUT"
printf -v CLIENT_HEX '0x%x' "$CLIENT_ID"
grep -Fq "POINTER_CHILD=$CLIENT_HEX" <<<"$POINTER_OUTPUT" || {
  echo "FAIL: compositor overlay intercepted pointer input or client was not under pointer" >&2
  exit 1
}
echo "PASS: compositor overlay does not intercept pointer input"

kill "$CLIENT_PID"
wait "$CLIENT_PID" 2>/dev/null || true
CLIENT_PID=""
sample_until 100 100 18 52 86 client-destroy-reveals-desktop

kill "$COMPOSITOR_PID"
wait "$COMPOSITOR_PID" 2>/dev/null || true
COMPOSITOR_PID=""
start_compositor
sample_until 900 900 18 52 86 compositor-restart-background
kill "$COMPOSITOR_PID"
wait "$COMPOSITOR_PID" 2>/dev/null || true
COMPOSITOR_PID=""

echo "PASS: independent MRX X11 compositor claims/releases selection, captures windows, redraws XDamage and presents XRender output"
echo "LIMIT: Xvfb/llvmpipe only; GLX acceleration, physical NVIDIA 470, frame pacing and effects remain unvalidated"
