#!/usr/bin/env bash
# The shell's popup jumping to another place and size while it is open (notification panel to
# control centre) glides there on the built-in compositor and leaves nothing of the old frames
# behind. Xvfb/software only. Usage: wm-popup-glide-xvfb.sh [--observe]
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${MRX_BIN_DIR:-$ROOT/target/debug}"
for c in Xvfb cc; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 2; }; done
T="$(mktemp -d "${TMPDIR:-/tmp}/mrx-glide.XXXXXX")"; chmod 700 "$T"
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT INT TERM
cc "$ROOT/tests/x11-popup-jump.c" -o "$T/popup" -lX11
cc "$ROOT/tests/x11-root-pixel-check.c" -o "$T/pixel" -lXcomposite -lX11
Xvfb -displayfd 3 -screen 0 1280x720x24 -nolisten tcp -ac >"$T/xvfb.log" 2>&1 3>"$T/display" & PIDS+=($!)
for _ in $(seq 1 50); do [[ -s "$T/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$T/display")" XDG_RUNTIME_DIR="$T" HOME="$T" XDG_CONFIG_HOME="$T/cfg"
if command -v xdpyinfo >/dev/null 2>&1 && command -v xrandr >/dev/null 2>&1; then
  source "$(dirname "${BASH_SOURCE[0]}")/xvfb-randr-fit.sh"
  mrx_xvfb_fit_randr_mode
fi
MRX_COMPOSITOR=mrx "$BIN/mrx-wm" >"$T/wm.log" 2>&1 & PIDS+=($!)
for _ in $(seq 1 50); do "$BIN/mrxctl" ping >/dev/null 2>&1 && break; sleep 0.1; done
grep -q "compositor ready" "$T/wm.log" || { cat "$T/wm.log" >&2; echo "FAIL: built-in compositor did not start"; exit 1; }
dark() { "$T/pixel" "$1" "$2" 11 11 11 6; }
white() { "$T/pixel" "$1" "$2" 255 255 255 6 >/dev/null 2>&1; }
dark 1000 300 || { echo "FAIL: the empty desktop is not the expected dark colour"; exit 1; }
# Old place 860..1220 x 48..468; new place 300..760 x 48..628. The strip 800..1220 is only ever old.
"$T/popup" 860 48 360 420 300 48 460 580 1800 >"$T/id" 2>/dev/null & PIDS+=($!)
sleep 1.2
white 1000 300 || { echo "FAIL: popup not composited at its first place"; exit 1; }
echo "PASS: popup is composited at its first place"
sleep 0.52  # the jump happens 1.8 s after the start; watch the glide itself
if [[ "${1:-}" == "--observe" ]]; then
  for i in $(seq 1 24); do
    printf 'frame %2d: old-only 1000,300=%s  1190,300=%s  new 500,300=%s\n' "$i" \
      "$(white 1000 300 && echo white || echo other)" "$(white 1190 300 && echo white || echo other)" \
      "$(white 500 300 && echo white || echo other)"
    sleep 0.05
  done
fi
sleep 1.2   # long after the glide (and its trail) should be over
white 500 300 || { echo "FAIL: popup not at its new place"; exit 1; }
for p in "1000 300" "1190 100" "1190 440" "900 460" "850 60"; do
  dark $p || { echo "FAIL: remnant of the old popup frame left at $p"; exit 1; }
done
echo "PASS: nothing of the old popup frame is left behind"
echo "LIMIT: Xvfb only; NVIDIA 470, vsync and real Qt window paints unvalidated"
