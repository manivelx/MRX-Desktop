import QtQuick
import MRX.Probe 1.0

// Right-rail player, after the original's NOW PLAYING module: the cover blurred
// across the whole module, a large rounded cover, track and artist, previous /
// red play / next, the tick ruler, and the music as columns of dots along the
// bottom, one per cava bar. The dots rest as a ghost grid when nothing plays.
Item {
    id: root
    required property var mpris
    property var audio: null
    // Set by the rail: false while the panel is slid away.
    property bool shown: true
    readonly property bool wantsAudio: shown && visible && present && m.playing === true
    onWantsAudioChanged: if (audio) audio.listen(root, wantsAudio)
    onAudioChanged: if (audio) audio.listen(root, wantsAudio)
    readonly property var m: mpris ? mpris.media : ({})
    readonly property bool present: m.title !== undefined

    Rectangle {
        anchors.fill: parent
        radius: DsTheme.radiusChip
        color: DsTheme.surface2
        DsRoundArt {
            id: backdrop
            anchors.fill: parent
            radius: DsTheme.radiusChip
            blurred: true
            opacity: 0.65
            visible: root.present
            source: root.present && root.m.artUrl ? root.m.artUrl : ""
        }
        // Keeps the type readable whatever the cover is.
        Rectangle {
            anchors.fill: parent
            radius: DsTheme.radiusChip
            color: Qt.alpha(DsTheme.surface, backdrop.ready && root.present ? 0.45 : 0)
            border.width: 1
            border.color: DsTheme.outline
        }
    }

    Row {
        id: head
        x: 12; y: 12
        width: parent.width - 24
        spacing: 12
        Item {
            id: cover
            width: 82; height: 82
            Rectangle {
                anchors.fill: parent
                visible: !art.ready
                radius: 13
                color: DsTheme.surface3
                border.width: 1
                border.color: DsTheme.outline
                DsIcon { anchors.centerIn: parent; size: 26; name: "speaker"; color: DsTheme.inkFaint }
            }
            DsRoundArt {
                id: art
                anchors.fill: parent
                source: root.present && root.m.artUrl ? root.m.artUrl : ""
                radius: 13
            }
        }
        Column {
            width: head.width - cover.width - head.spacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Text {
                width: parent.width
                text: root.present ? (root.m.title || "Unknown") : "Nothing is playing"
                textFormat: Text.PlainText
                color: root.present ? DsTheme.ink : DsTheme.inkDim
                font.pixelSize: DsTheme.textBig
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.present
                text: root.m.artist || root.m.album || root.m.player || ""
                textFormat: Text.PlainText
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            Row {
                visible: root.present
                topPadding: 6
                spacing: 8
                Rectangle {
                    width: 30; height: 30; radius: 15
                    opacity: root.m.canPrevious === false ? 0.35 : 1
                    color: prevArea.containsMouse ? DsTheme.surface3 : DsTheme.surface
                    DsIcon { anchors.centerIn: parent; size: 14; name: "prev"; color: DsTheme.ink }
                    MouseArea { id: prevArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canPrevious !== false; onClicked: root.mpris.previous() }
                }
                Rectangle {
                    width: 36; height: 36; radius: 18
                    color: DsTheme.accent
                    scale: playArea.pressed ? 0.92 : 1
                    Behavior on scale { NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutCubic } }
                    DsIcon { anchors.centerIn: parent; size: 16; name: root.m.playing ? "pause" : "play"; color: DsTheme.accentInk }
                    MouseArea { id: playArea; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.mpris.playPause() }
                }
                Rectangle {
                    width: 30; height: 30; radius: 15
                    opacity: root.m.canNext === false ? 0.35 : 1
                    color: nextArea.containsMouse ? DsTheme.surface3 : DsTheme.surface
                    DsIcon { anchors.centerIn: parent; size: 14; name: "next"; color: DsTheme.ink }
                    MouseArea { id: nextArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canNext !== false; onClicked: root.mpris.next() }
                }
            }
        }
    }

    DsSeekBand {
        x: 12
        y: head.y + head.height + 12
        width: parent.width - 24
        visible: root.present && root.m.length > 0
        mpris: root.mpris
    }

    // The music in dots: one column per cava bar, lit from the bottom, top lit dot in red.
    Canvas {
        id: viz
        x: 12
        width: parent.width - 24
        y: head.y + head.height + 40
        height: parent.height - y - 12
        renderTarget: Canvas.Image
        readonly property var values: root.audio && root.wantsAudio ? root.audio.values : []
        readonly property color ink: DsTheme.ink
        readonly property color accent: DsTheme.accent
        onValuesChanged: requestPaint()
        onInkChanged: requestPaint()
        onAccentChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const g = getContext("2d")
            g.reset()
            const cols = 18, rows = 9
            const cw = width / cols, rh = height / rows
            const r = Math.max(1.2, Math.min(cw, rh) * 0.26)
            for (let i = 0; i < cols; i++) {
                const lit = Math.round(Math.min(1, viz.values[i] || 0) * rows)
                for (let k = 0; k < rows; k++) {
                    const on = k < lit
                    g.globalAlpha = on ? 1 : 0.45
                    g.fillStyle = !on ? DsTheme.inkFaint : (k === lit - 1 ? viz.accent : viz.ink)
                    g.beginPath()
                    g.arc(i * cw + cw / 2, height - (k * rh + rh / 2), r, 0, Math.PI * 2)
                    g.fill()
                }
            }
        }
    }
}
