import QtQuick
import MRX.Probe 1.0

// Glyph display: a field of dots in MRX's own style. `style` picks the shape
// (round matrix, horizontal bar, vertical strip) and `mode` what it shows.
// It only repaints while visible, and at the rate its mode needs.
Item {
    id: root

    property string mode: "clock"      // clock, face, rhythm, load
    property string style: "matrix"    // matrix, bar, strip
    property real dot: 6               // pitch of one dot in pixels
    property bool playing: false       // media is playing: rhythm moves
    property int load: 0               // CPU percent for "load"
    property bool round: style === "matrix"

    readonly property int cols: style === "strip" ? 5 : 25
    readonly property int rows: style === "bar" ? 5 : 25
    implicitWidth: cols * dot
    implicitHeight: rows * dot
    width: implicitWidth
    height: implicitHeight

    property date now: new Date()
    property real phase: 0
    property string paintedKey: ""

    readonly property var digits: [
        "111101101101111", "010110010010111", "111001111100111", "111001111001111",
        "101101111001001", "111100111001111", "111100111101111", "111001001001001",
        "111101111101111", "111101111001111"]

    // Which dots are lit, as intensity 0..1, row-major.
    function field() {
        const c = cols, r = rows
        const out = new Array(c * r).fill(0)
        const set = (x, y, v) => {
            if (x >= 0 && x < c && y >= 0 && y < r) out[y * c + x] = v === undefined ? 1 : v
        }
        const glyph = (digit, x0, y0, s, v) => {
            const bits = digits[digit]
            for (let i = 0; i < 15; ++i)
                if (bits[i] === "1")
                    for (let a = 0; a < s; ++a)
                        for (let b = 0; b < s; ++b)
                            set(x0 + (i % 3) * s + a, y0 + Math.floor(i / 3) * s + b, v)
        }
        const hh = now.getHours(), mm = now.getMinutes()
        const d = [Math.floor(hh / 10), hh % 10, Math.floor(mm / 10), mm % 10]
        if (mode === "clock") {
            if (style === "matrix") {
                glyph(d[0], 5, 2, 2); glyph(d[1], 14, 2, 2)
                glyph(d[2], 5, 13, 2); glyph(d[3], 14, 13, 2)
            } else if (style === "bar") {
                glyph(d[0], 2, 0, 1); glyph(d[1], 6, 0, 1)
                set(10, 1, now.getSeconds() % 2 ? 1 : 0.25); set(10, 3, now.getSeconds() % 2 ? 1 : 0.25)
                glyph(d[2], 12, 0, 1); glyph(d[3], 16, 0, 1)
                set(21, 2, 0.5); set(22, 2, 0.5)
            } else {
                glyph(d[0], 1, 0, 1); glyph(d[1], 1, 6, 1)
                glyph(d[2], 1, 13, 1); glyph(d[3], 1, 19, 1)
            }
        } else if (mode === "face") {
            const blink = blinking
            if (style === "matrix") {
                for (let x = 0; x < 3; ++x)
                    for (let y = 0; y < (blink ? 1 : 3); ++y) {
                        set(6 + x, 8 + y + (blink ? 1 : 0)); set(16 + x, 8 + y + (blink ? 1 : 0))
                    }
                for (let x = 7; x <= 17; ++x) {
                    const dip = Math.round(2 * Math.sin((x - 7) / 10 * Math.PI))
                    set(x, 15 + dip, 1)
                }
            } else {
                const len = style === "bar" ? c : r
                for (let i = 0; i < len; ++i) {
                    const wave = 2 + Math.round(1.6 * Math.sin(i * 0.7 - phase * 4))
                    if (style === "bar") set(i, wave); else set(wave, i)
                }
            }
        } else if (mode === "rhythm") {
            const along = style === "strip" ? r : c
            const across = style === "strip" ? c : r
            for (let i = 0; i < along; ++i) {
                const energy = playing
                    ? 0.45 + 0.45 * Math.sin(phase * 5 + i * 0.9) * Math.cos(phase * 2.3 + i * 0.37)
                    : 0.08
                const level = Math.max(1, Math.round(energy * across))
                for (let k = 0; k < level; ++k) {
                    const v = k === level - 1 && playing ? 1 : 0.7
                    if (style === "strip") set(k, i, v); else set(i, across - 1 - k, v)
                }
            }
        } else {
            const across = style === "bar" ? c : r
            const lit = Math.round(across * Math.min(100, Math.max(0, load)) / 100)
            const thick = style === "bar" ? r : c
            for (let k = 0; k < lit; ++k)
                for (let t = 0; t < thick; ++t) {
                    if (style === "bar") set(k, t); else set(t, r - 1 - k)
                }
        }
        return out
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        renderTarget: Canvas.Image
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const w = root.dot
            const cx = root.cols / 2 - 0.5, cy = root.rows / 2 - 0.5
            const radius = root.cols / 2
            const cells = root.field()
            const off = Qt.rgba(DsTheme.inkFaint.r, DsTheme.inkFaint.g, DsTheme.inkFaint.b, 0.55)
            for (let y = 0; y < root.rows; ++y)
                for (let x = 0; x < root.cols; ++x) {
                    if (root.round && Math.hypot(x - cx, y - cy) > radius - 0.3)
                        continue
                    const v = cells[y * root.cols + x]
                    ctx.beginPath()
                    ctx.arc((x + 0.5) * w, (y + 0.5) * w, w * 0.3, 0, Math.PI * 2)
                    ctx.fillStyle = v >= 1 ? DsTheme.ink : v > 0 ? DsTheme.accent : off
                    ctx.fill()
                }
        }
    }

    // The widgets' own clock (see DsDesktopWidgets) can drive the clock and load modes, so the
    // second hand and the colon change in the same frame: one full-window render a second
    // instead of two. Without it these modes keep their own one-second timer.
    property var tick: null
    readonly property bool tickDriven: tick !== null && (mode === "clock" || mode === "load")

    // Repaint the full wallpaper window only when the dot field actually changes.
    function refresh() {
        const key = root.field().join("")
        if (key !== root.paintedKey) {
            root.paintedKey = key
            canvas.requestPaint()
        }
    }
    // Repaint for changes the key cannot see (mode, style, size).
    function repaint() {
        root.paintedKey = root.field().join("")
        canvas.requestPaint()
    }
    function advance(stamp, step) {
        root.now = stamp
        root.phase += step
        root.refresh()
    }
    onTickChanged: if (tickDriven) advance(tick, 1)

    readonly property bool awake: visible && width > 0 && Window.window !== null && Window.window.visible
    readonly property bool needsFrames: (mode === "rhythm" && playing) || (mode === "face" && style !== "matrix")
    readonly property bool blinkOnly: mode === "face" && style === "matrix"
    property bool blinking: false

    Timer {
        id: blinkTimer
        interval: root.blinking ? 130 : 2850
        running: root.awake && root.blinkOnly
        repeat: true
        onTriggered: { root.blinking = !root.blinking; root.refresh() }
        onRunningChanged: if (!running && root.blinking) { root.blinking = false; root.refresh() }
    }
    Timer {
        interval: root.mode === "clock" || root.mode === "load" ? 1000 : 90
        running: root.awake && !root.tickDriven && !root.blinkOnly
                 && (root.mode === "clock" || root.mode === "load" || root.needsFrames)
        repeat: true
        onTriggered: root.advance(new Date(), interval / 1000)
    }
    onModeChanged: repaint()
    onStyleChanged: repaint()
    onDotChanged: repaint()
    onPlayingChanged: refresh()
    onLoadChanged: refresh()
    Component.onCompleted: repaint()
}
