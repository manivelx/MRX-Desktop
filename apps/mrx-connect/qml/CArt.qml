import QtQuick

// Rounded picture (album art, backdrop). The file is loaded through an Image item that never caches and retries a
// few times: the phone's cover image is often still being downloaded when its URL first appears, and an
// image that fails once must not stay missing until the app is restarted.
// Optional: `alpha` for backdrops and a vertical fade into `fadeColor`.
Item {
    id: root
    property url source: ""
    property real radius: DsTheme.px(14)
    property real alpha: 1.0
    property color fadeColor: "transparent"
    property real fadeTop: 0.0
    property real fadeBottom: 1.0
    property bool showPlaceholder: true
    property int retries: 0
    readonly property bool hasArt: source.toString() !== ""
    readonly property bool ready: img.status === Image.Ready

    onSourceChanged: retries = 0
    onRadiusChanged: cv.requestPaint()
    onAlphaChanged: cv.requestPaint()
    onFadeColorChanged: cv.requestPaint()
    onWidthChanged: cv.requestPaint()
    onHeightChanged: cv.requestPaint()
    onReadyChanged: cv.requestPaint()

    Image {
        id: img
        visible: true
        opacity: 0
        width: 1; height: 1
        asynchronous: true
        cache: false
        source: root.source
        onStatusChanged: {
            if (status === Image.Ready) { cv.requestPaint(); settle.restart() }
            else if (status === Image.Error && root.hasArt && root.retries < 12) retryTimer.start()
        }
    }
    // The image item needs a moment after "Ready" before the canvas can read its pixels, so paint once more shortly after.
    Timer { id: settle; interval: 120; onTriggered: cv.requestPaint() }
    Timer {
        id: retryTimer
        interval: 700
        onTriggered: { root.retries++; const s = root.source; img.source = ""; img.source = s }
    }

    Rectangle {
        anchors.fill: parent; radius: root.radius; color: DsTheme.surface3
        visible: root.showPlaceholder && !root.ready
        DsIcon { anchors.centerIn: parent; name: "note"; size: parent.width * 0.3; color: DsTheme.inkFaint }
    }

    Canvas {
        id: cv
        anchors.fill: parent
        visible: root.ready
        renderTarget: Canvas.Image
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (!root.ready || width < 2 || height < 2) return
            const r = Math.min(root.radius, width / 2, height / 2)
            ctx.beginPath()
            ctx.moveTo(r, 0); ctx.arcTo(width, 0, width, height, r); ctx.arcTo(width, height, 0, height, r)
            ctx.arcTo(0, height, 0, 0, r); ctx.arcTo(0, 0, width, 0, r); ctx.closePath()
            ctx.clip()
            const iw = Math.max(1, img.implicitWidth), ih = Math.max(1, img.implicitHeight)
            const k = Math.max(width / iw, height / ih)          // cover the area, crop the overflow
            const dw = iw * k, dh = ih * k
            ctx.globalAlpha = root.alpha
            ctx.drawImage(img, (width - dw) / 2, (height - dh) / 2, dw, dh)
            ctx.globalAlpha = 1
            if (root.fadeColor.a > 0) {
                const g = ctx.createLinearGradient(0, 0, 0, height)
                const c = root.fadeColor
                g.addColorStop(0, Qt.rgba(c.r, c.g, c.b, root.fadeTop))
                g.addColorStop(1, Qt.rgba(c.r, c.g, c.b, root.fadeBottom))
                ctx.fillStyle = g
                ctx.fillRect(0, 0, width, height)
            }
        }
    }
}
