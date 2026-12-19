import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    readonly property var m: Backend.media
    function fmt(ms) {
        const s = Math.max(0, Math.floor(ms / 1000))
        return Math.floor(s / 60) + ":" + (s % 60 < 10 ? "0" : "") + (s % 60)
    }
    readonly property real progress: m.length > 0 ? Math.min(1, m.position / m.length) : 0
    readonly property bool hasArt: (m.art || "") !== ""

    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        // Now playing: art, soft art backdrop, dot-matrix visualizer along the bottom.
        Rectangle {
            id: hero
            width: parent.width
            height: DsTheme.px(272)
            radius: DsTheme.radiusCard
            color: DsTheme.surface2
            clip: true
            border.width: DsTheme.manga ? 1 : 0
            border.color: DsTheme.outline

            // Backdrop: the cover, faded into the card colour, clipped to the card's rounded corners on all four sides.
            CArt {
                anchors.fill: parent
                source: root.m.art || ""
                radius: DsTheme.radiusCard
                alpha: 0.2
                fadeColor: DsTheme.surface2
                fadeTop: 0.25
                fadeBottom: 1.0
                showPlaceholder: false
            }
            // Kept inside the corner radius so no dot is ever cut off or drawn outside the rounded edge.
            CVisualizer {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.leftMargin: DsTheme.radiusCard; anchors.rightMargin: DsTheme.radiusCard
                anchors.bottomMargin: DsTheme.px(14)
                height: parent.height * 0.32
                playing: root.m.isPlaying
                opacity: 0.55
            }

            Row {
                x: DsTheme.px(22); y: DsTheme.px(22)
                spacing: DsTheme.px(22)
                CArt {
                    width: DsTheme.px(170); height: width
                    source: root.m.art || ""
                }
                Column {
                    width: hero.width - DsTheme.px(22) * 2 - DsTheme.px(170) - DsTheme.px(22)
                    spacing: DsTheme.px(6)
                    Text {
                        text: root.m.player !== "" ? root.m.player : "Media"
                        color: DsTheme.inkDim
                        font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro; font.letterSpacing: 1.6
                        font.capitalization: Font.AllUppercase
                    }
                    Text { width: parent.width; text: root.m.title !== "" ? root.m.title : "Nothing playing"; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.px(26); font.weight: Font.DemiBold }
                    Text { width: parent.width; text: root.m.artist; visible: text !== ""; elide: Text.ElideRight; color: DsTheme.ink; opacity: 0.75; font.pixelSize: DsTheme.textBig }
                    Text { width: parent.width; text: root.m.album; visible: text !== ""; elide: Text.ElideRight; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                    Item { width: 1; height: DsTheme.px(4) }
                    Row {
                        spacing: DsTheme.px(3)
                        Repeater {
                            model: 40
                            Rectangle {
                                required property int index
                                width: Math.max(DsTheme.px(3), (hero.width - DsTheme.px(22) * 2 - DsTheme.px(170) - DsTheme.px(22) - 39 * DsTheme.px(3)) / 40)
                                height: DsTheme.px(5); radius: height / 2
                                color: index < Math.round(root.progress * 40) ? DsTheme.ink : DsTheme.outline
                            }
                        }
                    }
                    Text { text: root.fmt(root.m.position) + "  /  " + root.fmt(root.m.length); color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
                    Row {
                        spacing: DsTheme.px(12)
                        Rectangle {
                            width: DsTheme.px(42); height: width; radius: width / 2; color: DsTheme.surface3
                            DsIcon { anchors.centerIn: parent; name: "prev"; size: DsTheme.px(18) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Backend.mediaAction("Previous") }
                            Accessible.role: Accessible.Button; Accessible.name: "Previous"
                        }
                        Rectangle {
                            width: DsTheme.px(52); height: width; radius: width / 2; color: DsTheme.accent
                            DsIcon { anchors.centerIn: parent; name: root.m.isPlaying ? "pause" : "play"; size: DsTheme.px(22); color: DsTheme.accentInk }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Backend.mediaAction("PlayPause") }
                            Accessible.role: Accessible.Button; Accessible.name: "Play or pause"
                        }
                        Rectangle {
                            width: DsTheme.px(42); height: width; radius: width / 2; color: DsTheme.surface3
                            DsIcon { anchors.centerIn: parent; name: "next"; size: DsTheme.px(18) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Backend.mediaAction("Next") }
                            Accessible.role: Accessible.Button; Accessible.name: "Next"
                        }
                    }
                }
            }
        }

        CCard {
            width: parent.width
            title: "Player volume"; icon: "speaker"
            Row {
                width: parent.width
                spacing: DsTheme.px(16)
                CDotSlider {
                    width: parent.width - DsTheme.px(80) - parent.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    value: root.m.volume / 100
                    label: "Player volume"
                    onMoved: (v) => Backend.setMediaVolume(Math.round(v * 100))
                }
                DsDotText { text: root.m.volume + "%"; pitch: DsTheme.px(3); color: DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
            }
        }

        CCard {
            width: parent.width
            visible: root.m.playerList.length > 0
            title: "Player"; icon: "play"
            Flow {
                width: parent.width
                spacing: DsTheme.px(8)
                Repeater {
                    model: root.m.playerList
                    delegate: DsChip {
                        required property var modelData
                        height: DsTheme.px(30)
                        width: pl.implicitWidth + DsTheme.px(26)
                        label: modelData
                        selected: root.m.player === modelData
                        onClicked: Backend.setMediaPlayer(modelData)
                        Text { id: pl; visible: false; text: modelData; font.pixelSize: DsTheme.textSmall; font.weight: Font.DemiBold }
                    }
                }
            }
        }
    }
}
