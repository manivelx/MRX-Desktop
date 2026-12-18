# Sourced by tests that start a bare Xvfb. Requires DISPLAY to be exported.
# Xorg/Xvfb 26.1 keeps the RandR output at a default 1280x1024 mode even when
# the root framebuffer is a different size, which clamps the pointer and makes
# the WM see a wrong-sized monitor. tests/xrandr-fit.c creates, attaches and
# applies a matching output mode in a single X connection. A no-op when the
# sizes already agree; a warning (not a failure) when it cannot be applied.
mrx_xvfb_fit_randr_mode() {
    local here size out cur dir
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    size="$(xdpyinfo 2>/dev/null | awk '/dimensions:/ && !s { s=$2 } END { print s }' || true)"
    cur="$(xrandr --query 2>/dev/null | awk '/\*/ && !s { s=$1 } END { print s }' || true)"
    if [[ -n "$size" && "$cur" == "$size" ]]; then return 0; fi
    dir="$(mktemp -d)"
    if cc "$here/xrandr-fit.c" -o "$dir/xrandr-fit" -lX11 -lXrandr 2>"$dir/cc.log" \
        && "$dir/xrandr-fit"; then
        :
    else
        echo "WARN: could not fit RandR output mode to $size" >&2
        cat "$dir/cc.log" >&2 2>/dev/null || true
    fi
    echo "RandR after fit: $(xrandr --query 2>/dev/null | awk '/ connected/ { print $1, $3 }' || true)" >&2
    rm -rf "$dir"
}
