import QtQuick

// A picture with smooth rounded corners and no GPU mask: the image is painted by a Canvas
// into a 3x CPU surface and the corners are cut with an antialiased "destination-in" fill, so the
// edge is built from many samples and is shown scaled down (no stair steps, no flicker).
Item {
    id: root
    property url source: ""
    property real radius: 10
    property color fallback: "transparent"
    readonly property bool ready: img.status === Image.Ready
    readonly property int ss: 3

    Image {
        id: img
        visible: false
        source: root.source
        asynchronous: true
        cache: true
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(Math.max(2, Math.ceil(root.width * root.ss)), Math.max(2, Math.ceil(root.height * root.ss)))
        onStatusChanged: if (status === Image.Ready) canvas.requestPaint()
    }
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: root.fallback
        visible: !root.ready
    }
    Canvas {
        id: canvas
        anchors.fill: parent
        visible: root.ready
        smooth: true
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Cooperative
        canvasSize: Qt.size(Math.max(1, root.width * root.ss), Math.max(1, root.height * root.ss))
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            const W = canvasSize.width, H = canvasSize.height
            ctx.reset()
            ctx.clearRect(0, 0, W, H)
            if (img.status !== Image.Ready) return
            ctx.globalCompositeOperation = "source-over"
            // The image was loaded at canvas size with a centred crop, so it fills the surface.
            ctx.drawImage(img, 0, 0, W, H)
            const r = Math.min(root.radius * root.ss, W / 2, H / 2)
            ctx.globalCompositeOperation = "destination-in"
            ctx.fillStyle = "#ffffff"
            ctx.beginPath()
            ctx.moveTo(r, 0)
            ctx.lineTo(W - r, 0)
            ctx.arcTo(W, 0, W, r, r)
            ctx.lineTo(W, H - r)
            ctx.arcTo(W, H, W - r, H, r)
            ctx.lineTo(r, H)
            ctx.arcTo(0, H, 0, H - r, r)
            ctx.lineTo(0, r)
            ctx.arcTo(0, 0, r, 0, r)
            ctx.closePath()
            ctx.fill()
        }
    }
    onWidthChanged: canvas.requestPaint()
    onHeightChanged: canvas.requestPaint()
}
