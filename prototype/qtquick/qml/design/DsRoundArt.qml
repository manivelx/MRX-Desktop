import QtQuick

// A cover picture with smooth rounded corners. The Image is plain and square; four
// antialiased corner pieces in the colour of whatever sits behind it (`corner`) cut the corners,
// so no mask texture is involved and the edge is drawn by the vector rasteriser.
Item {
    id: root
    property url source: ""
    property real radius: 10
    property color corner: DsTheme.surface2     // the solid colour behind the picture
    property color fallback: DsTheme.surface3
    readonly property bool ready: img.status === Image.Ready

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: root.fallback
        visible: !root.ready
    }
    Image {
        id: img
        anchors.fill: parent
        source: root.source
        visible: root.ready
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(Math.max(2, Math.ceil(root.width * 2)), Math.max(2, Math.ceil(root.height * 2)))
    }
    Canvas {
        id: wedges
        // One pixel wider on every side so the corner pieces overlap the picture's edge.
        x: -1; y: -1
        width: root.width + 2
        height: root.height + 2
        smooth: true
        renderTarget: Canvas.Image
        canvasSize: Qt.size(width * 4, height * 4)
        property color tint: root.corner
        property real r: root.radius
        onTintChanged: requestPaint()
        onRChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Component.onCompleted: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            const k = 4
            const W = canvasSize.width, H = canvasSize.height
            const rr = Math.max(0, r) * k
            const o = k            // the one-pixel overlap, in canvas units
            ctx.reset()
            ctx.clearRect(0, 0, W, H)
            if (rr <= 0) return
            ctx.fillStyle = tint
            const x0 = o, y0 = o, x1 = W - o, y1 = H - o
            const PI = Math.PI
            // Each piece: the square corner area minus the quarter circle, drawn as one path.
            ctx.beginPath()                                  // top left
            ctx.moveTo(0, 0); ctx.lineTo(x0 + rr, 0); ctx.lineTo(x0 + rr, y0)
            ctx.arc(x0 + rr, y0 + rr, rr, -PI / 2, PI, true)
            ctx.lineTo(0, y0 + rr); ctx.closePath(); ctx.fill()
            ctx.beginPath()                                  // top right
            ctx.moveTo(W, 0); ctx.lineTo(W, y0 + rr); ctx.lineTo(x1, y0 + rr)
            ctx.arc(x1 - rr, y0 + rr, rr, 0, -PI / 2, true)
            ctx.lineTo(x1 - rr, 0); ctx.closePath(); ctx.fill()
            ctx.beginPath()                                  // bottom right
            ctx.moveTo(W, H); ctx.lineTo(x1 - rr, H); ctx.lineTo(x1 - rr, y1)
            ctx.arc(x1 - rr, y1 - rr, rr, PI / 2, 0, true)
            ctx.lineTo(W, y1 - rr); ctx.closePath(); ctx.fill()
            ctx.beginPath()                                  // bottom left
            ctx.moveTo(0, H); ctx.lineTo(0, y1 - rr); ctx.lineTo(x0, y1 - rr)
            ctx.arc(x0 + rr, y1 - rr, rr, PI, PI / 2, true)
            ctx.lineTo(x0 + rr, H); ctx.closePath(); ctx.fill()
        }
    }
}
