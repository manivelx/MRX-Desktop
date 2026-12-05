#!/usr/bin/env bash
set -u
missing=0
for c in cargo rustc cmake ninja; do
  if command -v "$c" >/dev/null 2>&1; then
    printf 'OK   %-14s %s\n' "$c" "$(command -v "$c")"
  else
    printf 'MISS %-14s\n' "$c"
    missing=1
  fi
done

# Required by the Quickshell AI code-block component (org.kde.syntaxhighlighting).
if command -v pacman >/dev/null 2>&1; then
  for p in qt6-declarative qt6-svg; do
    if pacman -Qq "$p" >/dev/null 2>&1; then echo "OK   $p"; else echo "MISS $p (install with: sudo pacman -S $p)"; missing=1; fi
  done
  if pacman -Qq syntax-highlighting >/dev/null 2>&1; then
    echo "OK   syntax-highlighting"
  else
    echo "MISS syntax-highlighting (install with: sudo pacman -S syntax-highlighting)"
    missing=1
  fi
fi

# Required by the isolated Xvfb/Xephyr integration and Xlib fixture tests.
for c in Xvfb Xephyr xdpyinfo xprop xwininfo xrandr python3 jq xdotool slop ffmpeg cc; do
  if command -v "$c" >/dev/null 2>&1; then
    printf 'OK   %-14s %s\n' "$c" "$(command -v "$c")"
  else
    printf 'MISS %-14s\n' "$c"
    missing=1
  fi
done

for c in picom notify-send loginctl wpctl brightnessctl nmcli bluetoothctl playerctl maim xclip; do
  if command -v "$c" >/dev/null 2>&1; then
    printf 'OPTIONAL %-10s %s\n' "$c" "$(command -v "$c")"
  else
    printf 'OPTIONAL %-10s missing\n' "$c"
  fi
done
for f in /usr/include/X11/Xlib.h /usr/include/xcb/xcb.h; do
  [[ -e "$f" ]] && echo "OK   $f" || echo "INFO optional header missing: $f"
done
exit "$missing"
