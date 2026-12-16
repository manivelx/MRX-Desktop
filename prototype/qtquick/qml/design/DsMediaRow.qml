import QtQuick
import MRX.Probe 1.0

// Control-centre player, after the original's PlayerRow: one compact card with
// the cover behind it under a dark scrim (a surface-to-red gradient without a
// cover), a small cover, title, "player · artist", the tick ruler moving with
// the music, and the transport buttons.
Item {
    id: root
    required property var mpris
    property var audio: null
    // The card is on screen: its window is open, not only its page.
    readonly property bool onScreen: visible && Window.window !== null && Window.window.visible
    readonly property bool wantsAudio: onScreen && present && m.playing === true
    onWantsAudioChanged: if (audio) audio.listen(root, wantsAudio)
    onAudioChanged: if (audio) audio.listen(root, wantsAudio)
    readonly property var m: mpris ? mpris.media : ({})
    readonly property bool present: m.title !== undefined
    readonly property bool hasArt: present && backdrop.ready
    // Over a picture the ink is fixed light, whatever the theme.
    readonly property color titleInk: hasArt ? "#f2f2f2" : DsTheme.ink
    readonly property color dimInk: hasArt ? "#c4c4c4" : DsTheme.inkDim
    readonly property bool seekable: present && m.length > 0
    // The control centre decides the height (the page has no spare room), so the
    // card is the same size whether or not something plays.
    property int wantedHeight: 104
    height: wantedHeight
    readonly property int coverSize: Math.min(height - 24, 76)

    // The card: the cover behind a left-to-right scrim, or a faint red wash without one.
    Rectangle {
        anchors.fill: parent
        radius: 14
        color: DsTheme.surface2
        border.width: 1
        border.color: DsTheme.outline

        DsRoundArt {
            id: backdrop
            anchors.fill: parent
            anchors.margins: 1
            radius: 13
            visible: root.present
            source: root.present && root.m.artUrl ? root.m.artUrl : ""
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: 13
            visible: root.hasArt
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.82) }
                GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.66) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.38) }
            }
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: 13
            visible: root.present && !root.hasArt
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.45; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(DsTheme.accent.r, DsTheme.accent.g, DsTheme.accent.b, root.m.playing ? 0.24 : 0.1) }
            }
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
                radius: 11
                color: DsTheme.surface3
                DsIcon { anchors.centerIn: parent; size: 22; name: "speaker"; color: DsTheme.inkFaint; visible: !art.ready }
                DsRoundArt {
                    id: art
                    anchors.fill: parent
                    source: root.present && root.m.artUrl ? root.m.artUrl : ""
                    radius: 11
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
                    color: root.titleInk
                    font.pixelSize: DsTheme.textBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: root.m.artist ? root.m.player + " · " + root.m.artist : (root.m.player || "")
                    textFormat: Text.PlainText
                    color: root.dimInk
                    font.pixelSize: DsTheme.textSmall
                    elide: Text.ElideRight
                }
                DsSeekBand {
                    width: parent.width
                    visible: root.seekable
                    mpris: root.mpris
                    tickHeight: 5
                    level: root.audio && root.wantsAudio ? root.audio.level : 0
                    inkOn: root.titleInk
                    inkOff: root.hasArt ? Qt.rgba(1, 1, 1, 0.3) : DsTheme.inkFaint
                    inkText: root.dimInk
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
                    color: prevArea.containsMouse ? DsTheme.surface3 : DsTheme.surface
                    DsIcon { anchors.centerIn: parent; size: 12; name: "prev"; color: DsTheme.ink }
                    MouseArea { id: prevArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canPrevious !== false; onClicked: root.mpris.previous() }
                }
                Rectangle {
                    id: play
                    anchors.verticalCenter: parent.verticalCenter
                    width: 38; height: 38; radius: 19
                    color: root.m.playing ? DsTheme.accent : (playArea.containsMouse ? DsTheme.surface3 : DsTheme.surface)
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
                    color: nextArea.containsMouse ? DsTheme.surface3 : DsTheme.surface
                    DsIcon { anchors.centerIn: parent; size: 12; name: "next"; color: DsTheme.ink }
                    MouseArea { id: nextArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: root.m.canNext !== false; onClicked: root.mpris.next() }
                }
            }
        }
    }
}
