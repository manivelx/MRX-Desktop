pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Connected screens as MRX sees them, with the active one marked.
Item {
    id: root
    required property var mrxIpc

    DsDotText { x: 16; y: 18; pitch: 2.6; text: "DISPLAYS" }
    Column {
        x: 16
        y: 60
        width: parent.width - 32
        spacing: 8
        Repeater {
            model: root.mrxIpc.monitors
            delegate: Rectangle {
                id: card
                required property var modelData
                readonly property bool active: modelData.name === root.mrxIpc.activeMonitor
                width: parent.width
                height: 64
                radius: DsTheme.radiusChip
                color: DsTheme.surface2
                border.width: active ? 1 : 0
                border.color: DsTheme.accent
                Rectangle {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: 28
                    radius: 4
                    color: "transparent"
                    border.width: 2
                    border.color: card.active ? DsTheme.accent : DsTheme.inkDim
                }
                Column {
                    x: 72
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        text: card.modelData.name
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                    }
                    Text {
                        text: card.modelData.width + " × " + card.modelData.height
                              + (card.active ? "  ·  ACTIVE" : "")
                        color: DsTheme.inkDim
                        font.pixelSize: DsTheme.textMicro
                        font.letterSpacing: 1.2
                    }
                }
            }
        }
    }
    Text {
        x: 16
        y: parent.height - 34
        width: parent.width - 32
        text: "Layout is read from X11. Arrange screens with xrandr or arandr."
        color: DsTheme.inkFaint
        font.pixelSize: DsTheme.textMicro
        wrapMode: Text.Wrap
    }
}
