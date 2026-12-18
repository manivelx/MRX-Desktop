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
    mode="${w}x${h}_60.00"
    local timing
    case "${w}x${h}" in
        1920x1080) timing="148.50 1920 2008 2052 2200 1080 1084 1089 1125 +HSync +VSync" ;;
        1600x900)  timing="118.25 1600 1696 1856 2112 900 903 908 934 -HSync +VSync" ;;
        1280x720)  timing="74.25 1280 1390 1430 1650 720 725 730 750 +HSync +VSync" ;;
        1280x1024) timing="108.00 1280 1328 1440 1688 1024 1025 1028 1066 +HSync +VSync" ;;
        *) timing="$(( (w + 160) * (h + 30) * 60 / 1000000 + 1 )) $w $((w + 48)) $((w + 80)) $((w + 160)) $h $((h + 3)) $((h + 8)) $((h + 30)) +HSync +VSync" ;;
    esac
    # shellcheck disable=SC2086
    xrandr --newmode "$mode" $timing || echo "WARN: xrandr --newmode failed" >&2
    xrandr --addmode "$out" "$mode" || echo "WARN: xrandr --addmode failed" >&2
    xrandr --output "$out" --mode "$mode" \
        || { echo "WARN: could not select ${w}x${h} RandR mode on $out" >&2; xrandr --query >&2; }
}
