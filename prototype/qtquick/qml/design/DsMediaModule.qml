import QtQuick
import QtQuick.Effects
import MRX.Probe 1.0

// Right-rail player, after the original's NOW PLAYING module: the cover dimmed
// across the whole module, a large rounded cover, track and artist, previous /
// red play / next, the tick ruler, and the music as columns of dots along the
// bottom that move while playing and rest as a ghost grid otherwise. The dots
// are drawn by one Canvas that repaints only while playing and visible.
Item {
    id: root
    required property var mpris
    readonly property var m: mpris ? mpris.media : ({})
    readonly property bool present: m.title !== undefined
    readonly property bool hasArt: backdrop.status === Image.Ready

    Rectangle {
        anchors.fill: parent
        radius: DsTheme.radiusChip
        color: DsTheme.surface2
        Image {
            id: backdrop
            anchors.fill: parent
            visible: false
            source: root.present && root.m.artUrl ? root.m.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            sourceSize: Qt.size(96, 96) // small and smoothed up: a cheap soft backdrop
            smooth: true
        }
        // Masked, not clipped: a clipped Rectangle keeps square corners.
        Item {
            id: cardMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            layer.smooth: true
            layer.textureSize: Qt.size(Math.max(1, width) * 4, Math.max(1, height) * 4)
            layer.mipmap: true
            Rectangle { anchors.fill: parent; radius: DsTheme.radiusChip }
        }
        MultiEffect {
            anchors.fill: parent
            source: backdrop
            visible: root.hasArt
            opacity: 0.4
            autoPaddingEnabled: false
            maskEnabled: true
            maskSource: cardMask
            maskThresholdMin: 0.4
            maskSpreadAtMin: 0.4
        }
        Rectangle { anchors.fill: parent; radius: DsTheme.radiusChip; color: DsTheme.surface; opacity: root.hasArt ? 0.5 : 0 }
    }

    Row {
        id: head
        x: 12; y: 12
        width: parent.width - 24
        spacing: 12
        Rectangle {
            id: cover
            width: 76; height: 76
            radius: 8
            color: DsTheme.surface2
            border.width: 1
            border.color: DsTheme.outline
            DsIcon { anchors.centerIn: parent; size: 26; name: "speaker"; color: DsTheme.inkFaint; visible: art.status !== Image.Ready }
            Image {
                id: art
                anchors.fill: parent
                source: root.present && root.m.artUrl ? root.m.artUrl : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize: Qt.size(228, 228)
                mipmap: true
                smooth: true
                visible: false
            }
            Item {
                id: coverMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                layer.smooth: true
                layer.textureSize: Qt.size(Math.max(1, width) * 4, Math.max(1, height) * 4)
                layer.mipmap: true
                Rectangle { anchors.fill: parent; radius: cover.radius }
            }
            MultiEffect {
                anchors.fill: parent
                source: art
                visible: art.status === Image.Ready
                autoPaddingEnabled: false
                maskEnabled: true
                maskSource: coverMask
                maskThresholdMin: 0.4
                maskSpreadAtMin: 0.4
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

    // The music in dots: 18 columns, lit from the bottom, top lit dot in red.
    Canvas {
        id: viz
        x: 12
        width: parent.width - 24
        y: head.y + head.height + 40
        height: parent.height - y - 12
        readonly property bool alive: root.visible && root.present && root.m.playing === true
        property real tick: 0
        renderTarget: Canvas.Image
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onAliveChanged: requestPaint()
        Timer { interval: 120; repeat: true; running: viz.alive; onTriggered: { viz.tick += 1; viz.requestPaint() } }
        onPaint: {
            const g = getContext("2d")
            g.reset()
            const cols = 18, rows = 9
            const cw = width / cols, rh = height / rows
            const r = Math.max(1.2, Math.min(cw, rh) * 0.26)
            for (let i = 0; i < cols; i++) {
                // No audio tap here: a layered sine pattern stands in for the spectrum while playing.
                const v = alive ? Math.min(1, Math.max(0.08, 0.5 + 0.32 * Math.sin(tick * 0.55 + i * 0.9) + 0.18 * Math.sin(tick * 0.31 + i * 2.3))) : 0
                const lit = Math.round(v * rows)
                for (let k = 0; k < rows; k++) {
                    const on = k < lit
                    g.globalAlpha = on ? 1 : 0.45
                    g.fillStyle = !on ? DsTheme.inkFaint : (k === lit - 1 ? DsTheme.accent : DsTheme.ink)
                    g.beginPath()
                    g.arc(i * cw + cw / 2, height - (k * rh + rh / 2), r, 0, Math.PI * 2)
                    g.fill()
                }
            }
        }
    }
}
