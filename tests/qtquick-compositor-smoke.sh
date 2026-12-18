#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/build/qtquick-probe/mrx-qtquick-probe"
wm="$root/target/debug/mrx-wm"
ctl="$root/target/debug/mrxctl"
for file in "$binary" "$wm" "$ctl"; do
    [[ -x "$file" ]] || { echo "Required executable is missing: $file" >&2; exit 1; }
done
for command_name in xvfb-run xcompmgr xdotool xwininfo xrandr timeout cc; do
    command -v "$command_name" >/dev/null || {
        echo "Required compositor visual-test command is missing: $command_name" >&2
        exit 1
    }
done

runtime="$(mktemp -d)"
trap 'rm -rf "$runtime"' EXIT
pixel_probe="$runtime/x11-root-pixel-check"
background_probe="$runtime/x11-root-background"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-root-pixel-check.c" -lXcomposite -lX11 -o "$pixel_probe"
cc -std=c11 -Wall -Wextra -Werror "$root/tests/x11-root-background.c" -lX11 -o "$background_probe"

xvfb-run -a -s "-screen 0 1920x1080x24" bash -s -- "$binary" "$wm" "$ctl" "$runtime" "$pixel_probe" "$background_probe" <<'MRX_COMPOSITOR_SCRIPT'
set -Eeuo pipefail
binary="$1"
wm="$2"
ctl="$3"
runtime="$4"
pixel_probe="$5"
background_probe="$6"

export XDG_RUNTIME_DIR="$runtime/runtime"
export XDG_DATA_HOME="$runtime/data"
export XDG_DATA_DIRS="$runtime/system-data"
export MRX_CONFIG_HOME="$runtime/config"
export LIBGL_ALWAYS_SOFTWARE=1
export QT_QPA_PLATFORM=xcb
export QT_DEBUG_PLUGINS=1
unset QT_LOGGING_CONF
export QT_LOGGING_RULES='default.debug=true;default.info=true;default.warning=true;default.critical=true;*.debug=true;*.info=true;*.warning=true;*.critical=true'
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_DATA_HOME" "$XDG_DATA_DIRS" "$MRX_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"
printf '[appearance]\nwallpaper = "none"\n' >"$MRX_CONFIG_HOME/settings.toml"

# xcompmgr reads the conventional root wallpaper pixmap properties. A solid
# root background pixel alone is not a compositor wallpaper fixture.
"$background_probe" "#123456" >"$runtime/root-background.log" 2>&1 &
background_pid=$!
for _ in $(seq 1 50); do
    if grep -Fq "READY:" "$runtime/root-background.log"; then break; fi
    if ! kill -0 "$background_pid" 2>/dev/null; then cat "$runtime/root-background.log" >&2; exit 1; fi
    sleep 0.1
done
grep -Fq "READY:" "$runtime/root-background.log" || {
    cat "$runtime/root-background.log" >&2
    echo "Root wallpaper pixmap fixture did not become ready" >&2
    exit 1
}
wm_log="$runtime/wm.log"
qt_log="$runtime/qt-compositor.log"
wm_pid=""
compositor_pid=""
qt_pid=""
cleanup() {
    for pid in "$qt_pid" "$compositor_pid" "$wm_pid" "$background_pid"; do
        if [[ -n "$pid" ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
}
trap cleanup EXIT

MRX_COMPOSITOR=off "$wm" >"$wm_log" 2>&1 &
wm_pid=$!
ready=0
for _ in $(seq 1 100); do
    if "$ctl" ping >/dev/null 2>&1; then ready=1; break; fi
    if ! kill -0 "$wm_pid" 2>/dev/null; then cat "$wm_log" >&2; exit 1; fi
    sleep 0.1
done
[[ "$ready" == 1 ]] || { cat "$wm_log" >&2; echo "MRX WM IPC did not become ready" >&2; exit 1; }

# Xorg 26.1 Xvfb exposes a 1280x1024 CRTC mode even with a 1920x1080 root
# framebuffer, which clamps the pointer. Select a matching mode first.
xrandr --newmode "1920x1080_60.00" 148.50 1920 2008 2052 2200 1080 1084 1089 1125 +HSync +VSync 2>/dev/null || true
xrandr --addmode screen "1920x1080_60.00" 2>/dev/null || true
xrandr --output screen --mode "1920x1080_60.00"
xrandr --setmonitor MRX-LEFT 960/254x1080/286+0+0 none
xrandr --setmonitor MRX-RIGHT 960/254x1080/286+960+0 none
monitors_ready=0
for _ in $(seq 1 50); do
    snapshot="$("$ctl" snapshot)"
    if grep -q 'MRX-LEFT' <<<"$snapshot" && grep -q 'MRX-RIGHT' <<<"$snapshot"; then
        monitors_ready=1
        break
    fi
    sleep 0.1
done
[[ "$monitors_ready" == 1 ]] || { cat "$wm_log" >&2; echo "Synthetic monitors were not registered" >&2; exit 1; }

# Use xcompmgr client-side mode: it paints composed output into the
# Composite Overlay Window, which is the surface sampled by the pixel probe.
xcompmgr -n >"$runtime/xcompmgr.log" 2>&1 &
compositor_pid=$!
sleep 0.3
kill -0 "$compositor_pid" 2>/dev/null || {
    cat "$runtime/xcompmgr.log" >&2
    echo "xcompmgr exited before the MRX host started" >&2
    exit 1
}

"$binary" --render-loop=basic --popup-mode=utility >"$qt_log" 2>&1 &
qt_pid=$!
wait_for_log() {
    local pattern="$1"
    for _ in $(seq 1 100); do
        if grep -Fq "$pattern" "$qt_log" 2>/dev/null; then return 0; fi
        if ! kill -0 "$qt_pid" 2>/dev/null; then
            cat "$qt_log" >&2
            echo "MRX Qt host exited while waiting for: $pattern" >&2
            exit 1
        fi
        sleep 0.1
    done
    cat "$qt_log" >&2
    echo "Timed out waiting for Qt log entry: $pattern" >&2
    exit 1
}
wait_for_log "[MRX-X11] compositor-selection-owner= true"
wait_for_log "[MRX-GL]"
wait_for_log_count() {
    local pattern="$1" expected="$2"
    for _ in $(seq 1 100); do
        local count
        count="$(grep -F -c "$pattern" "$qt_log" 2>/dev/null || true)"
        if (( count >= expected )); then return 0; fi
        sleep 0.1
    done
    cat "$qt_log" >&2
    echo "Timed out waiting for $expected occurrences of: $pattern" >&2
    exit 1
}
wait_for_log_count "[MRX-STARTUP] panel shown monitor=" 2
wait_for_log_count "has-alpha= true" 3

if grep -Fq "applied rounded opaque fallback shape" "$qt_log"; then
    cat "$qt_log" >&2
    echo "ARGB compositor path unexpectedly selected the opaque fallback" >&2
    exit 1
fi

mapfile -t panels < <(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Panel$')
[[ "${#panels[@]}" -eq 2 ]] || { echo "Expected two alpha-capable MRX panels" >&2; cat "$qt_log" >&2; exit 1; }
right_panel=""
for panel in "${panels[@]}"; do
    panel_x="$(xwininfo -id "$panel" | awk '/Absolute upper-left X:/ { print $4; exit }')"
    if [[ "$panel_x" == 960 ]]; then right_panel="$panel"; fi
done
[[ -n "$right_panel" ]] || { echo "Could not locate right-hand panel" >&2; exit 1; }

wait_for_pixel() {
    local x="$1" y="$2" r="$3" g="$4" b="$5" tolerance="$6" label="$7"
    for _ in $(seq 1 50); do
        if "$pixel_probe" "$x" "$y" "$r" "$g" "$b" "$tolerance"; then
            echo "PASS: $label"
            return 0
        fi
        sleep 0.1
    done
    "$pixel_probe" "$x" "$y" "$r" "$g" "$b" "$tolerance" >&2 || true
    cat "$qt_log" >&2
    echo "Compositor pixel regression: $label" >&2
    exit 1
}

# The corner is fully transparent and must reveal the known root colour.
# The inset surface must be alpha-blended over that root colour, not painted
# opaque and not left as a black rectangle.
wait_for_pixel 962 2 18 52 86 2 "panel rounded corner reveals the desktop"
wait_for_pixel 974 10 12 14 16 5 "panel translucent fill is alpha-composited"

# Open System Center on the right monitor and test its own transparent corner
# and translucent fill against compositor output, not QML colour assumptions.
xdotool mousemove --window "$right_panel" 895 21 click 1
wait_for_log "[MRX-POPUP] shown mode= utility"
popup_id="$(timeout 5s xdotool search --sync --onlyvisible --name '^MRX Qt Quick Prototype Popup$')"
# The popup slides in for a quarter of a second; read its place once it has settled.
sleep 0.8
popup_x="$(xwininfo -id "$popup_id" | awk '/Absolute upper-left X:/ { print $4; exit }')"
popup_y="$(xwininfo -id "$popup_id" | awk '/Absolute upper-left Y:/ { print $4; exit }')"
[[ -n "$popup_x" && -n "$popup_y" ]] || { echo "Could not determine popup root coordinates" >&2; exit 1; }
wait_for_pixel "$((popup_x + 2))" "$((popup_y + 2))" 18 52 86 2 "popup rounded corner reveals the desktop"
wait_for_pixel "$((popup_x + 12))" "$((popup_y + 140))" 12 14 16 5 "popup translucent fill is alpha-composited"

if grep -E 'ReferenceError|TypeError|Unable to assign|is not a type|QML .*Warning' "$qt_log"; then
    cat "$qt_log" >&2
    echo "QML runtime warning/error detected during compositor test" >&2
    exit 1
fi

echo "PASS: compositor-present ARGB alpha, panel/popup corner transparency and translucent fills"
MRX_COMPOSITOR_SCRIPT
