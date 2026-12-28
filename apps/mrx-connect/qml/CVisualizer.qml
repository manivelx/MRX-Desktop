import QtQuick
import QtQuick.Window

// Dot-matrix level display for the media card. It is decorative: KDE Connect carries no audio data,
// so the bars move with the play state, not with the sound. Repaints only while playing or settling.
Canvas {
    id: c
    property bool playing: false
    property color dotColor: DsTheme.ink
    property color peakColor: DsTheme.accent
    property real pitch: DsTheme.px(10)
    property real t: 0
    property var level: []
    property bool settling: false

    renderTarget: Canvas.Image
    onPlayingChanged: { settling = true; requestPaint() }
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onDotColorChanged: requestPaint()
    onPeakColorChanged: requestPaint()

    Timer {
        interval: 80; repeat: true
        // Hiding the window leaves items "visible", so the window is asked as well.
        running: (c.playing || c.settling) && c.visible && c.Window.visibility !== Window.Hidden && DsTheme.animate
        onTriggered: { c.t += 0.08; c.requestPaint() }
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const cols = Math.floor(width / pitch), rows = Math.max(1, Math.floor(height / pitch))
        if (cols < 2) return
        if (level.length !== cols) level = new Array(cols).fill(0)
        let peak = 0
        for (let i = 0; i < cols; ++i) {
            const env = 1 - 0.45 * Math.abs(i / cols - 0.4)
            const wave = Math.abs(Math.sin(t * 1.7 + i * 0.55) * 0.6 + Math.sin(t * 2.9 + i * 1.3) * 0.4)
            const target = playing ? (0.18 + 0.82 * wave) * env : 0.04
            level[i] += (target - level[i]) * 0.35
            peak = Math.max(peak, level[i])
            const h = Math.round(level[i] * rows)
            const x = (i + 0.5) * pitch
            for (let r = 0; r < rows; ++r) {
                const y = height - (r + 0.5) * pitch
                if (r < h) {
                    ctx.globalAlpha = r === h - 1 ? 0.95 : 0.4
                    ctx.fillStyle = r === h - 1 ? peakColor : dotColor
                    ctx.beginPath(); ctx.arc(x, y, pitch * 0.27, 0, Math.PI * 2); ctx.fill()
                } else {
                    ctx.globalAlpha = 0.08
                    ctx.fillStyle = dotColor
                    ctx.fillRect(x - 1, y - 1, 2, 2)
                }
            }
        }
        settling = peak > 0.09
    }
}
