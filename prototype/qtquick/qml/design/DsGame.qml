import QtQuick
import MRX.Probe 1.0

// Game bar: quiet the desktop while you play.
Item {
    id: root
    required property var mrxIpc
    required property var store

    DsDotText { x: 16; y: 18; pitch: 2.6; text: "GAME" }

    Column {
        x: 16
        y: 60
        width: parent.width - 32
        spacing: 10
        Rectangle {
            width: parent.width
            height: 54
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Text {
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                text: "Do not disturb"
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody
            }
            DsToggle {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                label: "Do not disturb"
                checked: root.mrxIpc.doNotDisturb
                onToggled: requested => root.mrxIpc.doNotDisturb = requested
            }
        }
        Rectangle {
            width: parent.width
            height: 54
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Text {
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                text: "Hide desktop widgets"
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody
            }
            DsToggle {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                label: "Hide desktop widgets"
                checked: root.store.widgetsHidden
                onToggled: requested => root.store.widgetsHidden = requested
            }
        }
    }
    Text {
        x: 16
        y: parent.height - 40
        width: parent.width - 32
        text: "Widgets stop redrawing while hidden, which saves GPU time."
        color: DsTheme.inkFaint
        font.pixelSize: DsTheme.textMicro
        wrapMode: Text.Wrap
    }
}
