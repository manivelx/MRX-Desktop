import QtQuick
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
    readonly property bool hasArt: bg.status === Image.Ready
    readonly property bool seekable: present && m.length > 0
    implicitHeight: present ? 54 + (seekable ? 13 : 0) : 44
    height: implicitHeight
    Behavior on implicitHeight { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }

    Rectangle {
        anchors.fill: parent
        radius: DsTheme.radiusChip
        color: DsTheme.surface3
        clip: true

        Image {
            id: bg
            anchors.fill: parent
            anchors.leftMargin: root.hasArt ? -Math.round(parent.width * 0.12) : 0
            source: root.present && root.m.artUrl ? root.m.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            sourceSize: Qt.size(240, 240)
            visible: root.hasArt
        }
        Rectangle {
            anchors.fill: parent
            visible: root.hasArt
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.78) }
                GradientStop { position: 0.42; color: Qt.rgba(0, 0, 0, 0.52) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.18) }
            }
        }
        Rectangle {
            anchors.fill: parent
            visible: !root.hasArt
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: DsTheme.surface3 }
                GradientStop { position: 0.55; color: DsTheme.surface2 }
                GradientStop { position: 1.0; color: Qt.rgba(DsTheme.accent.r, DsTheme.accent.g, DsTheme.accent.b, 0.32) }
            }
        }

        // Nothing playing: one quiet line.
        Row {
            visible: !root.present
            anchors.verticalCenter: parent.verticalCenter
            x: 8
            spacing: 10
            Rectangle {
                width: 28; height: 28; radius: 8; color: DsTheme.surface3
                DsIcon { anchors.centerIn: parent; size: 14; name: "speaker"; color: DsTheme.inkFaint }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Nothing is playing"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textBody
            }
        }

        Item {
            visible: root.present
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8

            Rectangle {
                id: cover
                x: 0
                y: 10
                width: 34; height: 34
                radius: DsTheme.radiusChip
                color: Qt.rgba(0, 0, 0, 0.35)
                clip: true
                DsIcon { anchors.centerIn: parent; size: 16; name: "speaker"; color: DsTheme.inkFaint; visible: art.status !== Image.Ready }
                Image {
                    id: art
                    anchors.fill: parent
                    source: root.present && root.m.artUrl ? root.m.artUrl : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize: Qt.size(68, 68)
                    visible: status === Image.Ready
                }
            }
            Column {
                x: 43
                y: 8
                width: parent.width - 43 - 44
                spacing: 0
                Text {
                    width: parent.width
                    text: root.m.title || root.m.player || "Player"
                    textFormat: Text.PlainText
                    color: root.hasArt ? "#f2f2f2" : DsTheme.ink
                    font.pixelSize: DsTheme.textBody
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
            Rectangle {
                id: play
                anchors.right: parent.right
                y: 10
                width: 34; height: 34; radius: 17
                color: root.m.playing ? DsTheme.accent : (playArea.containsMouse ? DsTheme.surface3 : Qt.rgba(0, 0, 0, 0.35))
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                DsIcon {
                    anchors.centerIn: parent
                    size: 14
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
        }
    }
}
