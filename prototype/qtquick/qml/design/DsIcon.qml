import QtQuick
import MRX.Probe 1.0

// Line icons drawn in code, so they need no icon font or image files.
// Names: wifi, bluetooth (also -off, -connected), speaker, mute, sun, bell, bell-off, moon, bolt,
// focus, update, check, cup, gear, refresh, keyboard, lock, power, cloud, panel.
Item {
    id: root
    property string name: ""
    property color color: DsTheme.ink
    property real size: 18
    width: size
    height: size

    onNameChanged: canvas.requestPaint()
    onColorChanged: canvas.requestPaint()
    onSizeChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        renderTarget: Canvas.Image
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const s = width / 24
            ctx.scale(s, s)
            ctx.strokeStyle = root.color
            ctx.fillStyle = root.color
            ctx.lineWidth = 1.8
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            const arc = (x, y, r, a0, a1) => { ctx.beginPath(); ctx.arc(x, y, r, a0, a1); ctx.stroke() }
            const line = pts => {
                ctx.beginPath(); ctx.moveTo(pts[0], pts[1])
                for (let i = 2; i < pts.length; i += 2) ctx.lineTo(pts[i], pts[i + 1])
                ctx.stroke()
            }
            const dot = (x, y, r) => { ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill() }
            const round = (x, y, w, h, r) => {
                ctx.beginPath(); ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + h, r)
                ctx.arcTo(x + w, y + h, x, y + h, r); ctx.arcTo(x, y + h, x, y, r)
                ctx.arcTo(x, y, x + w, y, r); ctx.closePath(); ctx.stroke()
            }
            switch (root.name) {
            case "wifi":
                arc(12, 19, 14, -2.45, -0.69); arc(12, 19, 9.5, -2.45, -0.69)
                arc(12, 19, 5, -2.45, -0.69); dot(12, 19, 1.4); break
            case "bluetooth": case "bluetooth-off": case "bluetooth-connected":
                line([7, 7, 17, 16, 12, 21, 12, 3, 17, 8, 7, 17])
                // Three states: plain (on), crossed out (off), a dot each side (connected).
                if (root.name === "bluetooth-off") line([4, 4, 20, 20])
                if (root.name === "bluetooth-connected") { dot(3.2, 12, 1.5); dot(20.8, 12, 1.5) }
                break
            case "speaker":
                line([4, 9.5, 8, 9.5, 13, 5, 13, 19, 8, 14.5, 4, 14.5, 4, 9.5])
                arc(13, 12, 4.5, -0.9, 0.9); arc(13, 12, 8, -0.9, 0.9); break
            case "mute":
                line([4, 9.5, 8, 9.5, 13, 5, 13, 19, 8, 14.5, 4, 14.5, 4, 9.5])
                line([16, 9.5, 21, 14.5]); line([21, 9.5, 16, 14.5]); break
            case "sun":
                arc(12, 12, 4, 0, Math.PI * 2)
                for (let i = 0; i < 8; ++i) {
                    const a = i * Math.PI / 4
                    line([12 + Math.cos(a) * 7, 12 + Math.sin(a) * 7, 12 + Math.cos(a) * 9.5, 12 + Math.sin(a) * 9.5])
                }
                break
            case "bell": case "bell-off":
                ctx.beginPath(); ctx.moveTo(6, 17); ctx.lineTo(6, 11); ctx.arc(12, 11, 6, Math.PI, 0)
                ctx.lineTo(18, 17); ctx.closePath(); ctx.stroke()
                line([4.5, 17, 19.5, 17]); arc(12, 19.5, 1.8, 0, Math.PI)
                if (root.name === "bell-off") line([4, 4, 20, 20])
                break
            case "moon":
                ctx.beginPath(); ctx.moveTo(18.5, 15.2); ctx.arc(12, 12, 7.5, 0.35, Math.PI * 1.45); ctx.arc(14.8, 9.6, 6.1, Math.PI * 1.15, 0.6, true); ctx.closePath(); ctx.stroke(); break
            case "bolt":
                line([13, 3, 6, 13.5, 11.5, 13.5, 10.5, 21, 18, 10, 12.5, 10, 13, 3]); break
            case "focus":
                arc(12, 12, 8.5, 0, Math.PI * 2); arc(12, 12, 4.5, 0, Math.PI * 2); dot(12, 12, 1.4); break
            case "update":
                arc(12, 12, 8.5, 0, Math.PI * 2); line([12, 7.5, 12, 15.5]); line([8.5, 12.5, 12, 16, 15.5, 12.5]); break
            case "check":
                arc(12, 12, 8.5, 0, Math.PI * 2); line([8, 12.3, 11, 15.2, 16.2, 9.2]); break
            case "cup":
                line([5, 9, 5, 15, 8, 19, 15, 19, 18, 15, 18, 9, 5, 9]); arc(18.5, 12, 2.6, -1.4, 1.4)
                line([8, 3, 8, 6]); line([12, 3, 12, 6]); break
            case "gear": {
                const pts = []
                for (let i = 0; i < 8; ++i) {
                    const a = i * Math.PI / 4
                    for (const [r, d] of [[6.9, -0.42], [9.3, -0.25], [9.3, 0.25], [6.9, 0.42]])
                        pts.push(12 + Math.cos(a + d) * r, 12 + Math.sin(a + d) * r)
                }
                pts.push(pts[0], pts[1])
                line(pts)
                arc(12, 12, 3, 0, Math.PI * 2); break
            }
            case "refresh":
                arc(12, 12, 7.5, 0.6, 5.5); line([18.5, 4.5, 18.5, 9, 14, 9]); break
            case "keyboard":
                round(3, 6, 18, 12, 2.5)
                for (let i = 0; i < 4; ++i) dot(7 + i * 3.4, 10, 0.9)
                for (let i = 0; i < 3; ++i) dot(8.7 + i * 3.4, 13.5, 0.9)
                line([8, 16, 16, 16]); break
            case "lock":
                round(5.5, 11, 13, 9, 2.2); arc(12, 11, 4, Math.PI, 0); break
            case "power":
                arc(12, 13, 7.5, -Math.PI / 2 + 0.7, -Math.PI / 2 - 0.7 + Math.PI * 2); line([12, 3.5, 12, 12]); break
            case "cloud":
                ctx.beginPath(); ctx.moveTo(7, 18); ctx.arc(7.5, 14, 4, Math.PI / 2, Math.PI * 1.5)
                ctx.arc(12, 9.5, 4.5, Math.PI, Math.PI * 1.9); ctx.arc(16.5, 14, 4, -Math.PI / 2, Math.PI / 2)
                ctx.closePath(); ctx.stroke(); break
            case "record":
                arc(12, 12, 7, 0, Math.PI * 2); dot(12, 12, 3); break
            case "screenshot":
                line([4, 9, 4, 4, 9, 4]); line([15, 4, 20, 4, 20, 9]); line([20, 15, 20, 20, 15, 20]); line([9, 20, 4, 20, 4, 15])
                dot(12, 12, 2.4); break
            case "logout":
                line([10, 4, 5, 4, 5, 20, 10, 20]); line([10, 12, 19, 12]); line([15.5, 8, 19.5, 12, 15.5, 16]); break
            case "chart":
                line([6, 19, 6, 12]); line([12, 19, 12, 5]); line([18, 19, 18, 9]); break
            case "panel":
                round(3.5, 5, 17, 14, 3); line([8, 16, 16, 16]); break
            case "note":
                line([6, 3.5, 14.5, 3.5, 19, 8, 19, 20.5, 6, 20.5, 6, 3.5]); line([14.5, 3.5, 14.5, 8, 19, 8])
                line([9, 12.5, 16, 12.5]); line([9, 16, 14, 16]); break
            case "timer":
                arc(12, 13.5, 7, 0, Math.PI * 2); line([12, 13.5, 12, 9.5]); line([9.5, 3.5, 14.5, 3.5]); line([12, 3.5, 12, 6.5]); break
            case "hourglass":
                line([7, 4, 17, 4]); line([7, 20, 17, 20]); line([7.5, 4, 7.5, 7.5, 12, 12, 7.5, 16.5, 7.5, 20]); line([16.5, 4, 16.5, 7.5, 12, 12, 16.5, 16.5, 16.5, 20]); break
            case "dice":
                round(4.5, 4.5, 15, 15, 3.5); dot(9, 9, 1.2); dot(15, 9, 1.2); dot(12, 12, 1.2); dot(9, 15, 1.2); dot(15, 15, 1.2); break
            case "drop":
                ctx.beginPath(); ctx.moveTo(12, 3.5); ctx.bezierCurveTo(17.5, 10, 18.5, 12, 18.5, 14.5); ctx.arc(12, 14.5, 6.5, 0, Math.PI, false)
                ctx.bezierCurveTo(5.5, 12, 6.5, 10, 12, 3.5); ctx.stroke(); break
            case "pin":
                line([9, 4, 15, 4]); line([10.5, 4, 10, 11]); line([13.5, 4, 14, 11])
                line([7, 11, 17, 11]); line([12, 11, 12, 20]); break
            case "weather":
                // A sun peeking out above a cloud.
                arc(17, 7, 2.6, 0, Math.PI * 2)
                for (const a of [-1.57, -0.79, 0, -2.36, -3.14]) {
                    line([17 + Math.cos(a) * 4.4, 7 + Math.sin(a) * 4.4, 17 + Math.cos(a) * 6, 7 + Math.sin(a) * 6])
                }
                ctx.save()
                ctx.translate(0.6, 6.2)
                ctx.scale(0.78, 0.78)
                ctx.lineWidth = 1.8 / 0.78
                ctx.beginPath()
                ctx.moveTo(16.74, 10)
                ctx.arc(9, 12, 8, -0.253, Math.PI / 2, true)
                ctx.lineTo(18, 20)
                ctx.arc(18, 15, 5, Math.PI / 2, -Math.PI / 2, true)
                ctx.closePath()
                ctx.stroke()
                ctx.restore()
                break
            case "essential":
                round(8.5, 3.5, 7, 17, 3.5); dot(12, 8, 0.9); break
            case "clipboard":
                round(5.5, 5, 13, 16, 2); round(9, 3, 6, 4, 1.5); line([8.5, 11, 15.5, 11]); line([8.5, 14.5, 13.5, 14.5]); break
            case "glyph":
                for (let gx = 0; gx < 3; gx++) for (let gy = 0; gy < 3; gy++) dot(6.5 + gx * 5.5, 6.5 + gy * 5.5, 1.3); break
            case "play":
                line([8, 5.5, 18.5, 12]); line([18.5, 12, 8, 18.5]); line([8, 18.5, 8, 5.5]); break
            case "pause":
                line([9, 6, 9, 18]); line([15, 6, 15, 18]); break
            case "next":
                line([6, 6, 14, 12]); line([14, 12, 6, 18]); line([6, 18, 6, 6]); line([17.5, 6, 17.5, 18]); break
            case "prev":
                line([18, 6, 10, 12]); line([10, 12, 18, 18]); line([18, 18, 18, 6]); line([6.5, 6, 6.5, 18]); break
            case "cpu":
                round(6.5, 6.5, 11, 11, 2.5); round(9.5, 9.5, 5, 5, 1)
                line([9.5, 3, 9.5, 6.5]); line([14.5, 3, 14.5, 6.5]); line([9.5, 17.5, 9.5, 21]); line([14.5, 17.5, 14.5, 21])
                line([3, 9.5, 6.5, 9.5]); line([3, 14.5, 6.5, 14.5]); line([17.5, 9.5, 21, 9.5]); line([17.5, 14.5, 21, 14.5]); break
            case "ram":
                round(2.5, 7, 19, 8, 1.5); line([6, 15, 6, 18]); line([10, 15, 10, 18]); line([14, 15, 14, 18]); line([18, 15, 18, 18])
                line([6.5, 10, 6.5, 12]); line([10.5, 10, 10.5, 12]); break
            case "gpu":
                round(2.5, 6.5, 19, 10, 2); arc(9.5, 11.5, 3, 0, Math.PI * 2); line([9.5, 8.5, 9.5, 14.5]); line([6.5, 11.5, 12.5, 11.5])
                line([16, 9.5, 19, 9.5]); line([16, 13.5, 19, 13.5]); line([5, 16.5, 5, 19]); break
            case "disk":
                round(3, 6, 18, 12, 2.5); line([3, 14, 21, 14]); dot(17.5, 16, 0.9); line([6.5, 16, 10.5, 16]); break
            case "phone":
                round(7, 2.5, 10, 19, 2.5); line([10.5, 18.5, 13.5, 18.5]); break
            case "laptop":
                round(5, 5.5, 14, 9.5, 1.5); line([2.5, 18.5, 21.5, 18.5]); break
            case "tablet":
                round(5, 3, 14, 18, 2); dot(12, 18, 0.9); break
            case "tv":
                round(3, 5, 18, 12, 2); line([8, 20, 16, 20]); break
            case "send":
                line([3.5, 11, 20.5, 3.5, 14, 20.5, 11.5, 13, 3.5, 11]); line([11.5, 13, 20.5, 3.5]); break
            case "folder":
                line([3, 7, 3, 18.5, 21, 18.5, 21, 8.5, 11, 8.5, 9, 5.5, 3, 5.5, 3, 7]); break
            case "download":
                line([12, 4, 12, 15]); line([7, 10.5, 12, 15.5, 17, 10.5]); line([5, 20, 19, 20]); break
            case "mouse":
                round(6.5, 3, 11, 18, 5.5); line([12, 3, 12, 10]); break
            case "terminal":
                round(3, 5, 18, 14, 2.5); line([7, 10, 10, 12.5, 7, 15]); line([12, 15.5, 16.5, 15.5]); break
            case "message":
                round(3, 4.5, 18, 12.5, 3); line([8, 17, 8, 21, 12.5, 17]); break
            case "find":
                arc(10.5, 10.5, 6, 0, Math.PI * 2); line([15, 15, 20.5, 20.5]); break
            case "unlink":
                line([9.5, 14.5, 14.5, 9.5]); line([7, 11, 4.5, 13.5, 4.5, 17.5, 6.5, 19.5, 10.5, 19.5, 13, 17]); line([17, 13, 19.5, 10.5, 19.5, 6.5, 17.5, 4.5, 13.5, 4.5, 11, 7]); line([3, 3, 21, 21]); break
            case "link":
                line([9.5, 14.5, 14.5, 9.5]); line([7, 11, 4.5, 13.5, 4.5, 17.5, 6.5, 19.5, 10.5, 19.5, 13, 17]); line([17, 13, 19.5, 10.5, 19.5, 6.5, 17.5, 4.5, 13.5, 4.5, 11, 7]); break
            case "trash":
                line([4.5, 7, 19.5, 7]); line([9, 7, 9, 4.5, 15, 4.5, 15, 7]); line([6.5, 7, 7.5, 20, 16.5, 20, 17.5, 7]); break
            case "plus":
                line([12, 5, 12, 19]); line([5, 12, 19, 12]); break
            case "close":
                line([6, 6, 18, 18]); line([18, 6, 6, 18]); break
            case "signal":
                line([5, 19, 5, 16]); line([10, 19, 10, 12]); line([15, 19, 15, 8]); line([20, 19, 20, 4]); break
            case "batt":
                round(3, 7.5, 16, 9, 2); line([21, 10.5, 21, 13.5]); break
            case "home":
                line([3.5, 11, 12, 4, 20.5, 11]); line([6, 9.5, 6, 20, 18, 20, 18, 9.5]); break
            case "reply":
                line([10, 6, 4, 12, 10, 18]); line([4, 12, 14, 12, 20, 15, 20, 19]); break
            case "tick":
                line([5, 12.5, 10, 17.5, 19, 7]); break
            case "up":
                line([12, 19, 12, 5]); line([6, 11, 12, 5, 18, 11]); break
            case "file":
                line([6.5, 3, 6.5, 21, 17.5, 21, 17.5, 8, 12.5, 3, 6.5, 3]); line([12.5, 3, 12.5, 8, 17.5, 8]); break
            case "chev":
                line([9, 6, 15, 12, 9, 18]); break
            default: break
            }
        }
    }
}
