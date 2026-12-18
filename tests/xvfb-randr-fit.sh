# Sourced by tests that start a bare Xvfb. Requires DISPLAY to be exported.
# Xorg/Xvfb 26.1 keeps the RandR output at a default 1280x1024 mode even when
# the root framebuffer is larger (or smaller), which clamps the pointer and
# makes the WM see a wrong-sized monitor. Select an output mode that matches
# the root size. A no-op when the sizes already agree or xrandr is missing.
mrx_xvfb_fit_randr_mode() {
    command -v xrandr >/dev/null 2>&1 || return 0
    local size w h out cur mode
    size="$(xdpyinfo 2>/dev/null | awk '/dimensions:/ { print $2; exit }')"
    [[ "$size" =~ ^([0-9]+)x([0-9]+)$ ]] || return 0
    w="${BASH_REMATCH[1]}"; h="${BASH_REMATCH[2]}"
    out="$(xrandr --query 2>/dev/null | awk '/ connected/ { print $1; exit }')"
    [[ -n "$out" ]] || return 0
    cur="$(xrandr --query 2>/dev/null | awk '/\*/ { print $1; exit }')"
    [[ "$cur" == "${w}x${h}" ]] && return 0
    mode="mrx_${w}x${h}"
    local clock=$(( (w + 160) * (h + 30) * 60 / 1000000 + 1 ))
    xrandr --newmode "$mode" "$clock" "$w" $((w + 48)) $((w + 80)) $((w + 160)) \
        "$h" $((h + 3)) $((h + 8)) $((h + 30)) +HSync +VSync || echo "WARN: xrandr --newmode failed" >&2
    xrandr --addmode "$out" "$mode" || echo "WARN: xrandr --addmode failed" >&2
    xrandr --output "$out" --mode "$mode" \
        || { echo "WARN: could not select ${w}x${h} RandR mode on $out" >&2; xrandr --query >&2; }
}
