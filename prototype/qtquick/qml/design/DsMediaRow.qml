import QtQuick
import QtQuick.Effects
import MRX.Probe 1.0

// Control-centre player, after the original's PlayerRow: one compact card with
// the cover behind it under a dark scrim (a surface-to-red gradient without a
// cover), a small cover, title, "player · artist", the tick ruler and a round
// play button. The card grows by the ruler's height only when the track has a length.
Item {
    id: root
    required property var mpris
    readonly property var m: mpris ? mpris.media : ({})
    readonly property bool present: m.title !== undefined
    // The cover also fills the card behind a dark scrim. It is masked with a rounded shape
    // (a clipped Rectangle would keep square corners).
    readonly property bool hasArt: present && bgArt.status === Image.Ready
    readonly property bool seekable: present && m.length > 0
    // The control centre decides the height (the page has no spare room), so the
    // card is the same size whether or not something plays.
    property int wantedHeight: 104
    height: wantedHeight
    readonly property int coverSize: Math.min(height - 24, 76)

    Rectangle {
        anchors.fill: parent
        radius: 14
        color: DsTheme.surface3
        clip: true

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            visible: !root.hasArt
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: DsTheme.surface3 }
                GradientStop { position: 0.55; color: DsTheme.surface2 }
                GradientStop { position: 1.0; color: Qt.rgba(DsTheme.accent.r, DsTheme.accent.g, DsTheme.accent.b, 0.32) }
            }
        }

        Image {
            id: bgArt
            anchors.fill: parent
            visible: false
            source: root.present && root.m.artUrl ? root.m.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize: Qt.size(320, 320)
        }
        Item {
            id: roundMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            layer.smooth: true
            layer.textureSize: Qt.size(Math.max(1, width) * 4, Math.max(1, height) * 4)
            layer.mipmap: true
            Rectangle { anchors.fill: parent; radius: 14 }
        }
        MultiEffect {
            anchors.fill: parent
            source: bgArt
            visible: root.hasArt
            opacity: root.hasArt ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
            autoPaddingEnabled: false
            blurEnabled: true
            blurMax: 24
            blur: 0.55
            brightness: -0.1
            maskEnabled: true
            maskSource: roundMask
        }
        Rectangle {
            anchors.fill: parent
            radius: 14
            visible: root.hasArt
            color: Qt.rgba(0, 0, 0, 0.5)
        }

        // Nothing playing: one quiet line.
        Row {
            visible: !root.present
            anchors.verticalCenter: parent.verticalCenter
            x: 12
            spacing: 12
            Rectangle {
                width: root.coverSize; height: root.coverSize; radius: 10; color: DsTheme.surface3
                DsIcon { anchors.centerIn: parent; size: 22; name: "speaker"; color: DsTheme.inkFaint }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Text { text: "Nothing is playing"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
                Text { text: "Start music in any player"; color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall }
            }
        }

        Item {
            visible: root.present
            anchors.fill: parent
            anchors.margins: 12

            Rectangle {
                id: cover
                anchors.verticalCenter: parent.verticalCenter
                width: root.coverSize; height: root.coverSize
                radius: 10
                color: Qt.rgba(0, 0, 0, 0.35)
                DsIcon { anchors.centerIn: parent; size: 22; name: "speaker"; color: DsTheme.inkFaint; visible: art.status !== Image.Ready }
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
                // Masked rather than clipped: a clipped Rectangle keeps square corners.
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
                x: cover.width + 12
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - cover.width - 12 - controls.width - 10
                spacing: 2
                Text {
                    width: parent.width
                    text: root.m.title || root.m.player || "Player"
                    textFormat: Text.PlainText
                    color: root.hasArt ? "#f2f2f2" : DsTheme.ink
                    font.pixelSize: DsTheme.textBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: root.m.artist ? root.m.player + " · " + root.m.artist : (root.m.player || "")
                    textFormat: Text.PlainText
                    color: root.hasArt ? "#c8c8c8" : DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                    elide: Text.ElideRight
                }
                DsSeekBand {
                    width: parent.width
                    visible: root.seekable
                    mpris: root.mpris
                    tickHeight: 5
                    inkOn: root.hasArt ? "#f2f2f2" : DsTheme.ink
                    inkOff: root.hasArt ? Qt.rgba(1, 1, 1, 0.28) : DsTheme.inkFaint
                    inkText: root.hasArt ? "#c8c8c8" : DsTheme.inkDim
                }
            }
            Row {
                id: controls
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28; height: 28; radius: 14
                    opacity: root.m.canPrevious === false ? 0.35 : 1
                    color: prevArea.containsMouse ? DsTheme.surface3 : Qt.rgba(0, 0, 0, 0.35)
                    DsIcon { anchors.centerIn: parent; size: 12; name: "prev"; color: "#f2f2f2" }
                    MouseArea { id: prevArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canPrevious !== false; onClicked: root.mpris.previous() }
                }
                Rectangle {
                    id: play
                    anchors.verticalCenter: parent.verticalCenter
                    width: 38; height: 38; radius: 19
                    color: root.m.playing ? DsTheme.accent : (playArea.containsMouse ? DsTheme.surface3 : Qt.rgba(0, 0, 0, 0.35))
                    scale: playArea.pressed ? 0.92 : 1
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                    Behavior on scale { NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutCubic } }
                    DsIcon {
                        anchors.centerIn: parent
                        size: 15
                        name: root.m.playing ? "pause" : "play"
                        color: root.m.playing ? DsTheme.accentInk : "#f2f2f2"
                    }
                    MouseArea {
                        id: playArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.mpris.playPause()
                    }
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28; height: 28; radius: 14
                    opacity: root.m.canNext === false ? 0.35 : 1
                    color: nextArea.containsMouse ? DsTheme.surface3 : Qt.rgba(0, 0, 0, 0.35)
                    DsIcon { anchors.centerIn: parent; size: 12; name: "next"; color: "#f2f2f2" }
                    MouseArea { id: nextArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canNext !== false; onClicked: root.mpris.next() }
                }
            }
        }
    }
}
