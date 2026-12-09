import QtQuick
import MRX.Probe 1.0

// A scanning radar: rings, a sweeping wedge and one blip per thing found.
// It only animates while `running`, so an idle panel costs nothing.
Item {
    id: root
    property bool running: false
    property var blips: []           // { name, strength (0..100 or -1), connected }
    property string centerIcon: "wifi"
    property string title: ""        // e.g. LOOKING or the joined network
    property string subtitle: ""
    property bool joined: false      // true: the centre is the red joined disc
    property bool dim: false         // radio off: no rings animate, centre shows a power sign
    signal picked(var blip)
    signal centerClicked()

    implicitWidth: 220
    implicitHeight: 220

    function hash(text) {
        let h = 7
        for (let i = 0; i < text.length; ++i)
            h = (h * 31 + text.charCodeAt(i)) & 0xffff
        return h
    }

    // Static rings and cross hairs: painted once.
    Canvas {
        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const cx = width / 2, cy = height / 2, r = Math.min(cx, cy) - 2
            ctx.strokeStyle = Qt.alpha(DsTheme.accent, 0.35)
            ctx.setLineDash([1, 5])
            ctx.lineWidth = 1
            for (let i = 1; i <= 3; ++i) {
                ctx.beginPath()
                ctx.arc(cx, cy, r * i / 3, 0, Math.PI * 2)
                ctx.stroke()
            }
            ctx.beginPath()
            ctx.moveTo(cx, cy - r); ctx.lineTo(cx, cy + r)
            ctx.stroke()
        }
        Connections {
            target: DsTheme
            function onModeChanged() { requestPaint() }
        }
    }

    // The sweep: a wedge painted once, then simply rotated.
    Item {
        id: sweep
        anchors.fill: parent
        visible: root.running
        opacity: root.running ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }
        Canvas {
            anchors.fill: parent
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const cx = width / 2, cy = height / 2, r = Math.min(cx, cy) - 2
                const steps = 28
                for (let i = 0; i < steps; ++i) {
                    ctx.beginPath()
                    ctx.moveTo(cx, cy)
                    ctx.arc(cx, cy, r, -Math.PI / 2 - (i + 1) * 0.022, -Math.PI / 2 - i * 0.022)
                    ctx.closePath()
                    ctx.fillStyle = Qt.alpha(DsTheme.accent, 0.34 * (1 - i / steps))
                    ctx.fill()
                }
                ctx.strokeStyle = DsTheme.accent
                ctx.lineWidth = 1.5
                ctx.beginPath()
                ctx.moveTo(cx, cy)
                ctx.lineTo(cx, cy - r)
                ctx.stroke()
            }
        }
        RotationAnimator on rotation {
            from: 0
            to: 360
            duration: 1800
            loops: Animation.Infinite
            running: root.running && root.visible
        }
    }

    // Blips: angle from the name, distance from the signal (stronger is nearer).
    Repeater {
        model: root.blips
        delegate: Item {
            id: blip
            required property var modelData
            readonly property real radius: Math.min(root.width, root.height) / 2 - 14
            readonly property real angle: (root.hash(modelData.name) % 360) * Math.PI / 180
            readonly property real dist: modelData.strength >= 0
                ? 0.22 + (1 - modelData.strength / 100) * 0.7
                : 0.3 + (root.hash(modelData.name + "x") % 60) / 100
            x: root.width / 2 + Math.cos(angle) * dist * radius - width / 2
            y: root.height / 2 + Math.sin(angle) * dist * radius - height / 2
            width: 14
            height: 14
            scale: 0
            Component.onCompleted: scale = 1
            Behavior on scale { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }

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
                    running: root.running && root.visible
                    loops: Animation.Infinite
                    ParallelAnimation {
                        NumberAnimation { target: ring; property: "scale"; from: 1; to: 2.4; duration: 900 }
                        NumberAnimation { target: ring; property: "opacity"; from: 0.8; to: 0; duration: 900 }
                    }
                    PauseAnimation { duration: 400 + (root.hash(blip.modelData.name) % 900) }
                }
            }
            // The name sits outside the disc. A joined device or network adds a second
            // line (battery or signal) under its name, so nothing crowds the disc.
            Rectangle {
                id: pill
                readonly property string detail: blip.modelData.detail !== undefined ? String(blip.modelData.detail) : ""
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                height: detail.length > 0 ? 30 : 18
                width: Math.max(label.implicitWidth, detailText.implicitWidth) + 14
                radius: 9
                color: DsTheme.surface3
                border.width: 1
                border.color: blip.modelData.connected ? DsTheme.accent : DsTheme.outline
                visible: blip.modelData.name.length > 0
                Column {
                    anchors.centerIn: parent
                    spacing: 1
                    Text {
                        id: label
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: blip.modelData.name
                        color: DsTheme.ink
                        font.pixelSize: 9
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, 120)
                    }
                    Text {
                        id: detailText
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: pill.detail.length > 0
                        text: pill.detail
                        color: DsTheme.accent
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
