pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Right edge rail: what is playing, with the shortcuts to the other panels.
Item {
    id: root
    required property var mrxIpc
    required property var store
    required property var popupController
    required property string monitorName
    readonly property var media: mrxIpc.system.media || null

    Timer {
        interval: 4000
        running: root.visible && root.width > 100
        repeat: true
        triggeredOnStart: true
        onTriggered: root.mrxIpc.refreshSystem()
    }

    Text {
        x: 18
        y: 16
        text: "N O W   P L A Y I N G"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1
    }

    Rectangle {
        x: 12
        y: 38
        width: root.width - 12 - 64
        height: parent.height - 38 - 12
        radius: DsTheme.radiusChip
        color: DsTheme.surface2

        Rectangle {
            id: cover
            x: 14
            y: 14
            width: 64
            height: 64
            radius: 12
            color: DsTheme.surface3
            clip: true
            DsIcon {
                anchors.centerIn: parent
                size: 22
                name: "speaker"
                color: DsTheme.inkFaint
                visible: art.status !== Image.Ready
            }
            Image {
                id: art
                anchors.fill: parent
                source: root.media && root.media.art_url ? root.media.art_url : ""
                asynchronous: true
                cache: true
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(128, 128)
                visible: status === Image.Ready
            }
        }
        Column {
            x: 90
            y: 18
            width: parent.width - 90 - 14
            spacing: 3
            Text {
                width: parent.width
                text: root.media ? (root.media.title || "Unknown") : "Nothing playing"
                textFormat: Text.PlainText
                color: root.media ? DsTheme.ink : DsTheme.inkFaint
                font.pixelSize: DsTheme.textBig
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.media !== null
                text: root.media ? root.media.artist : ""
                textFormat: Text.PlainText
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
        }
        Row {
            x: 14
            y: 92
            spacing: 8
            Repeater {
                model: [
                    { icon: "prev", cmd: "previous_track", wide: false },
                    { icon: root.media && root.media.playing ? "pause" : "play", cmd: "play_pause", wide: true },
                    { icon: "next", cmd: "next_track", wide: false }
                ]
                delegate: Rectangle {
                    id: transport
                    required property var modelData
                    width: modelData.wide ? 48 : 38
                    height: 36
                    radius: 18
                    color: modelData.wide ? DsTheme.ink : (transportArea.containsMouse ? DsTheme.surface3 : DsTheme.surface)
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                    DsIcon {
                        anchors.centerIn: parent
                        size: 16
                        name: transport.modelData.icon
                        color: transport.modelData.wide ? DsTheme.surface : DsTheme.ink
                    }
                    MouseArea {
                        id: transportArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.mrxIpc.control(transport.modelData.cmd)
                    }
                }
            }
        }
        DsGlyph {
            x: 12
            y: parent.height - height - 12
            mode: "rhythm"
            style: "bar"
            dot: (parent.width - 24) / 25
            playing: root.media !== null && root.media.playing
        }
    }

    // Shortcuts, top to bottom.
    Column {
        x: root.width - 52
        y: 38
        spacing: 12
        Repeater {
            model: [
                { icon: "essential", action: "essential", name: "Essential" },
                { icon: "bell", action: "notifications", name: "Alerts" },
                { icon: "clipboard", action: "clipboard", name: "Clipboard" },
                { icon: "glyph", action: "glyph", name: "Glyph" },
                { icon: "sun", action: "control", name: "Control" },
                { icon: "gear", action: "settings", name: "Settings" }
            ]
            delegate: Rectangle {
                id: button
                required property var modelData
                width: 36
                height: 36
                radius: 18
                color: area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name
                DsIcon {
                    anchors.centerIn: parent
                    size: 17
                    name: button.modelData.icon
                    color: area.containsMouse ? DsTheme.accent : DsTheme.ink
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.popupController.showRequested(button.modelData.action, root.monitorName)
                }
            }
        }
    }
}
