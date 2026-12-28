import QtQuick
import MRX.Probe 1.0

// Playback position as a fine ruler (the original's SeekBand): elapsed on the
// left, time left on the right, thin ticks between, one red playhead. Drag to
// seek; the seek is sent once, on release. The clock advances by itself once a
// second while playing and re-syncs whenever the player reports a position.
Item {
    id: root
    readonly property bool awake: visible && Window.window !== null && Window.window.visible
    required property var mpris
    property color inkOn: DsTheme.ink
    property color inkOff: DsTheme.inkFaint
    property color inkText: DsTheme.inkDim
    property real tickHeight: 6
    // Loudness from 0 to 1: the played ticks and the playhead swell and redden with it.
    property real level: 0

    readonly property var m: mpris ? mpris.media : ({})
    readonly property real len: m.length > 0 ? m.length : 0
    property real shown: 0
    property bool dragging: false
    property real dragFraction: 0
    readonly property real pos: dragging ? dragFraction * len : Math.min(shown, len)
    readonly property real fraction: len > 0 ? Math.max(0, Math.min(1, pos / len)) : 0
    readonly property bool seekable: m.canSeek === true && len > 0
    implicitHeight: 14

    // Follow the player only when what it reports changes, so an unrelated update
    // never pulls the playhead back to an older position.
    readonly property real reported: m.position || 0
    readonly property string track: m.track || ""
    onReportedChanged: if (!dragging) shown = reported
    onTrackChanged: shown = reported
    Component.onCompleted: shown = reported

    function clock(seconds) {
        const s = Math.max(0, Math.floor(seconds))
        const h = Math.floor(s / 3600), mm = Math.floor(s % 3600 / 60), ss = s % 60
        return (h > 0 ? h + ":" + (mm < 10 ? "0" : "") : "") + mm + ":" + (ss < 10 ? "0" : "") + ss
    }

    // Advance while playing and visible; ask the player for the true position now and then.
    Timer {
        interval: 1000
        repeat: true
        running: root.awake && root.m.playing === true && root.len > 0
        onTriggered: {
            root.shown = Math.min(root.len, root.shown + 1)
            if (++root.beats % 10 === 0 && root.mpris) root.mpris.refreshPosition()
        }
    }
    property int beats: 0
    onVisibleChanged: if (visible && mpris) mpris.refreshPosition()

    Text {
        id: elapsed
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: root.clock(root.pos)
        color: root.inkText
        font.family: DsTheme.monoFamily
        font.pixelSize: 9
    }
    Text {
        id: remaining
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.len > 0 ? "-" + root.clock(root.len - root.pos) : "--:--"
        color: root.inkText
        font.family: DsTheme.monoFamily
        font.pixelSize: 9
    }
    Item {
        id: band
        anchors.left: elapsed.right
        anchors.right: remaining.left
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        height: root.tickHeight
        readonly property int count: Math.max(1, Math.floor(width / 3))
        readonly property real lit: count * root.fraction

        Repeater {
            model: band.count
            delegate: Rectangle {
                required property int index
                readonly property bool played: index < band.lit
                readonly property real swell: played ? root.level : 0
                width: 1
                height: band.height * (1 + swell * 1.1)
                y: (band.height - height) / 2
                x: index * (band.width / band.count)
                color: !played ? root.inkOff
                     : Qt.rgba(root.inkOn.r + (DsTheme.accent.r - root.inkOn.r) * swell,
                               root.inkOn.g + (DsTheme.accent.g - root.inkOn.g) * swell,
                               root.inkOn.b + (DsTheme.accent.b - root.inkOn.b) * swell, 1)
            }
        }
        Rectangle {
            visible: root.len > 0
            width: 2 + root.level * 3
            height: band.height + 4 + root.level * 7
            radius: width / 2
            color: DsTheme.accent
            anchors.verticalCenter: parent.verticalCenter
            x: Math.min(band.width - width, Math.max(0, band.width * root.fraction - width / 2))
        }
        MouseArea {
            anchors.fill: parent
            anchors.topMargin: -6
            anchors.bottomMargin: -6
            enabled: root.seekable
            cursorShape: root.seekable ? Qt.PointingHandCursor : Qt.ArrowCursor
            preventStealing: true
            function at(mx) { return Math.max(0, Math.min(1, mx / Math.max(1, band.width))) }
            onPressed: mouse => { root.dragFraction = at(mouse.x); root.dragging = true }
            onPositionChanged: mouse => { if (root.dragging) root.dragFraction = at(mouse.x) }
            onReleased: mouse => {
                if (!root.dragging) return
                root.dragging = false
                root.shown = at(mouse.x) * root.len
                root.mpris.seekTo(root.shown)
            }
            onCanceled: root.dragging = false
        }
    }
}
