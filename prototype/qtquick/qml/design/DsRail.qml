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

        Column {
            x: 14
            y: 14
            width: parent.width - 28
            spacing: 2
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
            y: 62
            spacing: 8
            DsChip { width: 34; height: 34; label: "‹‹"; onClicked: root.mrxIpc.control("previous_track") }
            DsChip {
                width: 40; height: 34
                label: root.media && root.media.playing ? "❚❚" : "▶"
                selected: true
                onClicked: root.mrxIpc.control("play_pause")
            }
            DsChip { width: 34; height: 34; label: "››"; onClicked: root.mrxIpc.control("next_track") }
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
                { letter: "A", action: "essential", name: "Essential" },
                { letter: "N", action: "notifications", name: "Alerts" },
                { letter: "V", action: "clipboard", name: "Clipboard" },
                { letter: "G", action: "glyph", name: "Glyph" },
                { letter: "C", action: "control", name: "Control" },
                { letter: "S", action: "settings", name: "Settings" }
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
                Text {
                    anchors.centerIn: parent
                    text: button.modelData.letter
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textSmall
                    font.weight: Font.DemiBold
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
