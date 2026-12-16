import QtQuick
import MRX.Probe 1.0

// The radio views: rings, one blip per thing found and the radio in the centre.
// Wi-Fi: rings turn slowly against each other, networks orbit, a slow sweep, and a
// data link runs through the middle (in from below, out at the top) that gets
// busier with traffic. Bluetooth: ripples leave the centre, devices orbit the other
// way, and a joined device is tied to the centre by a link with data going both ways.
// Nothing moves unless the page is on screen.
Item {
    id: root
    property string kind: "wifi"
    property real upRate: 0          // bytes per second
    property real downRate: 0
    property bool running: false
    property var blips: []           // { name, strength (0..100 or -1), connected }
    property string centerIcon: "wifi"
    property string title: ""        // e.g. LOOKING or the joined network
    property string subtitle: ""
    property bool joined: false      // true: the centre is the red joined disc
    property bool dim: false         // radio off: no rings animate, centre shows a power sign
    signal picked(var blip)
    signal centerClicked()

    readonly property bool isWifi: kind === "wifi"
    readonly property bool live: running && visible && Window.window !== null && Window.window.visible
    readonly property real maxRadius: Math.min(width, height) / 2 - 2
    // Two clocks drive everything: one slow turn for the orbit, one short beat for data.
    property real orbit: 0
    property real flow: 0
    NumberAnimation on orbit {
        from: 0; to: 360; duration: root.isWifi ? 90000 : 120000
        loops: Animation.Infinite
        running: root.running
        // Devices hold still under the pointer so they can be clicked.
        paused: running && (!root.live || pointer.hovered)
    }
    NumberAnimation on flow {
        from: 0; to: 1; duration: 2200
        loops: Animation.Infinite
        running: root.running
        paused: running && !root.live
    }
    HoverHandler { id: pointer }

    // How many of a link's six packets are shown for this much traffic.
    function packets(rate) { return rate < 2000 ? 2 : rate < 50000 ? 3 : rate < 500000 ? 4 : rate < 3000000 ? 5 : 6 }

    implicitWidth: 220
    implicitHeight: 220

    function hash(text) {
        let h = 7
        for (let i = 0; i < text.length; ++i)
            h = (h * 31 + text.charCodeAt(i)) & 0xffff
        return h
    }

    // Three dotted rings, each painted once and turned by the render thread.
    Repeater {
        model: 3
        delegate: Canvas {
            id: orbitRing
            required property int index
            anchors.fill: parent
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const cx = width / 2, cy = height / 2, r = root.maxRadius * (index + 1) / 3
                ctx.strokeStyle = Qt.alpha(DsTheme.accent, 0.42)
                ctx.lineWidth = 1.2
                ctx.setLineDash(root.isWifi ? [1, 5] : [6, 7])
                ctx.beginPath()
                ctx.arc(cx, cy, r, 0, Math.PI * 2)
                ctx.stroke()
                // One brighter arc, so the turning can be seen.
                ctx.setLineDash([])
                ctx.strokeStyle = Qt.alpha(DsTheme.accent, 0.75)
                ctx.beginPath()
                ctx.arc(cx, cy, r, index * 2.1, index * 2.1 + 0.5)
                ctx.stroke()
            }
            RotationAnimator on rotation {
                from: 0
                to: orbitRing.index === 1 ? -360 : 360
                duration: 26000 + orbitRing.index * 14000
                loops: Animation.Infinite
                running: root.live
            }
            Connections {
                target: DsTheme
                function onModeChanged() { orbitRing.requestPaint() }
            }
        }
    }

    // Wi-Fi: the data link. Packets come in from below and leave at the top.
    Item {
        anchors.fill: parent
        visible: root.isWifi && !root.dim
        Rectangle {
            x: root.width / 2
            y: root.height / 2 - root.maxRadius
            width: 1
            height: root.maxRadius * 2
            color: Qt.alpha(DsTheme.accent, 0.35)
        }
        Repeater {
            model: 12
            delegate: Rectangle {
                required property int index
                readonly property bool outgoing: index >= 6
                readonly property real t: (root.flow + (index % 6) / 6) % 1
                visible: root.joined && root.running && index % 6 < root.packets(outgoing ? root.upRate : root.downRate)
                width: 3
                height: 9
                radius: 1.5
                x: root.width / 2 - 1
                // lower half: bottom edge to centre; upper half: centre to top edge
                y: root.height / 2 + (outgoing ? -t : 1 - t) * root.maxRadius - height / 2
                color: outgoing ? DsTheme.ink : DsTheme.accent
                opacity: Math.sin(t * Math.PI)
            }
        }
    }

    // Wi-Fi: a slow sweep, painted once and rotated.
    Item {
        anchors.fill: parent
        visible: root.isWifi && root.running
        Canvas {
            anchors.fill: parent
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const cx = width / 2, cy = height / 2, r = root.maxRadius
                const steps = 28
                for (let i = 0; i < steps; ++i) {
                    ctx.beginPath()
                    ctx.moveTo(cx, cy)
                    ctx.arc(cx, cy, r, -Math.PI / 2 - (i + 1) * 0.022, -Math.PI / 2 - i * 0.022)
                    ctx.closePath()
                    ctx.fillStyle = Qt.alpha(DsTheme.accent, 0.2 * (1 - i / steps))
                    ctx.fill()
                }
            }
        }
        RotationAnimator on rotation {
            from: 0
            to: 360
            duration: 7000
            loops: Animation.Infinite
            running: root.isWifi && root.live
        }
    }

    // Bluetooth: ripples leaving the centre.
    Repeater {
        model: root.isWifi ? 0 : 3
        delegate: Rectangle {
            required property int index
            readonly property real t: (root.flow + index / 3) % 1
            anchors.centerIn: parent
            visible: root.running
            width: 72 + t * (root.maxRadius * 2 - 72)
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1.5
            border.color: DsTheme.accent
            opacity: (1 - t) * 0.5
        }
    }

    // Blips: spread evenly round the circle, distance from the signal (stronger is nearer).
    Repeater {
        model: root.blips
        delegate: Item {
            id: blip
            required property var modelData
            required property int index
            readonly property real radius: Math.min(root.width, root.height) / 2 - 14
            readonly property real angle: (25 + index * 360 / Math.max(1, root.blips.length) + (root.isWifi ? root.orbit : -root.orbit)) * Math.PI / 180
            // Never inside the centre disc: the nearest a blip can sit is just outside it.
            readonly property real innerEdge: 64
            readonly property real distPx: innerEdge + (modelData.strength >= 0
                ? (1 - modelData.strength / 100) * 0.85
                : (root.hash(modelData.name + "x") % 80) / 100) * Math.max(0, radius - innerEdge)
            x: root.width / 2 + Math.cos(angle) * distPx - width / 2
            y: root.height / 2 + Math.sin(angle) * distPx - height / 2
            width: 14
            height: 14
            scale: 0
            Component.onCompleted: scale = 1
            Behavior on scale { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }

            // Bluetooth: the joined device's link to the centre, data going both ways.
            Item {
                id: link
                visible: !root.isWifi && blip.modelData.connected === true
                x: blip.width / 2
                y: blip.height / 2
                rotation: blip.angle * 180 / Math.PI + 180
                transformOrigin: Item.TopLeft
                readonly property real length: Math.max(0, blip.distPx - core.width / 2)
                Rectangle {
                    width: link.length
                    height: 1.5
                    y: -0.75
                    color: Qt.alpha(DsTheme.accent, 0.6)
                }
                Repeater {
                    model: link.visible ? 4 : 0
                    delegate: Rectangle {
                        required property int index
                        readonly property real t: (root.flow + index / 4) % 1
                        width: 5
                        height: 5
                        radius: 2.5
                        x: (index % 2 === 0 ? t : 1 - t) * link.length - 2.5
                        y: -2.5
                        color: index % 2 === 0 ? DsTheme.ink : DsTheme.accent
                    }
                }
            }
            Rectangle {
                id: ping
                anchors.centerIn: parent
                width: 8
                height: 8
                radius: 4
                color: blip.modelData.connected ? DsTheme.accent : DsTheme.ink
            }
            Rectangle {
                id: ring
                anchors.centerIn: parent
                width: 8
                height: 8
                radius: 8
                color: "transparent"
                border.width: 1
                border.color: blip.modelData.connected ? DsTheme.accent : DsTheme.inkDim
                SequentialAnimation {
                    running: root.live
                    loops: Animation.Infinite
                    ParallelAnimation {
                        NumberAnimation { target: ring; property: "scale"; from: 1; to: 2.4; duration: 900 }
                        NumberAnimation { target: ring; property: "opacity"; from: 0.8; to: 0; duration: 900 }
                    }
                    PauseAnimation { duration: 400 + (root.hash(blip.modelData.name) % 900) }
                }
            }
            // The name sits on the outer side of the dot, away from the centre disc. A joined
            // device or network is red and carries its battery or signal after the name.
            Rectangle {
                id: pill
                readonly property string detail: blip.modelData.detail !== undefined ? String(blip.modelData.detail) : ""
                // Slides round the dot as it orbits, so the name never jumps sides.
                x: blip.width / 2 - width / 2 + Math.cos(blip.angle) * (width / 2 + 9)
                y: blip.height / 2 - height / 2 + Math.sin(blip.angle) * 13
                height: 18
                width: pillRow.implicitWidth + 14
                radius: 9
                color: blip.modelData.connected ? DsTheme.accent : DsTheme.surface3
                border.width: 1
                border.color: blip.modelData.connected ? DsTheme.accent : DsTheme.outline
                visible: blip.modelData.name.length > 0
                Row {
                    id: pillRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        id: label
                        anchors.verticalCenter: parent.verticalCenter
                        text: blip.modelData.name
                        color: blip.modelData.connected ? "#ffffff" : DsTheme.ink
                        font.pixelSize: 9
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, 96)
                    }
                    Text {
                        id: detailText
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pill.detail.length > 0
                        text: pill.detail
                        color: blip.modelData.connected ? "#ffd9d9" : DsTheme.accent
                        font.family: DsTheme.monoFamily
                        font.pixelSize: 8
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -6
                cursorShape: Qt.PointingHandCursor
                onClicked: root.picked(blip.modelData)
            }
        }
    }

    // Centre: a dark disc while looking, the red joined disc once connected.
    Rectangle {
        id: core
        anchors.centerIn: parent
        width: root.joined ? 88 : 72
        height: width
        radius: width / 2
        color: root.joined ? DsTheme.accent : DsTheme.surface2
        border.width: 1
        border.color: root.joined ? DsTheme.accent : DsTheme.outline
        Behavior on width { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.centerClicked()
        }
        Column {
            anchors.centerIn: parent
            spacing: 3
            DsIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                size: 18
                name: root.dim ? "power" : root.centerIcon
                color: root.joined ? "#ffffff" : DsTheme.ink
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: text.length > 0
                text: root.title
                color: root.joined ? "#ffffff" : DsTheme.inkDim
                font.family: DsTheme.monoFamily
                font.pixelSize: 8
                font.letterSpacing: 1
                elide: Text.ElideRight
                width: Math.min(implicitWidth, core.width - 10)
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: text.length > 0
                text: root.subtitle
                color: root.joined ? "#ffd9d9" : DsTheme.inkFaint
                font.family: DsTheme.monoFamily
                font.pixelSize: 8
            }
        }
    }
}
