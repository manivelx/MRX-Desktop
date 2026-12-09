pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Notification centre: what arrived, newest first, plus Do Not Disturb.
Item {
    id: root
    required property var mrxIpc
    readonly property var entries: mrxIpc.notificationHistory.slice().reverse()

    DsDotText {
        x: 14
        y: 16
        pitch: 2.6
        text: "ALERTS"
    }
    Text {
        anchors.right: parent.right
        anchors.rightMargin: 104
        y: 20
        text: "QUIET"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }
    DsToggle {
        anchors.right: parent.right
        anchors.rightMargin: 48
        y: 16
        label: "Do not disturb"
        checked: root.mrxIpc.doNotDisturb
        onToggled: requested => root.mrxIpc.doNotDisturb = requested
    }

    ListView {
        id: list
        x: 12
        y: 54
        width: parent.width - 24
        height: parent.height - 54 - 52
        clip: true
        spacing: 6
        model: root.entries
        delegate: Rectangle {
            id: row
            required property var modelData
            width: list.width
            height: 62
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Rectangle {
                x: 12
                y: 14
                width: 7
                height: 7
                radius: 4
                color: row.modelData.urgency >= 2 ? DsTheme.accent : DsTheme.inkDim
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 12
                y: 10
                text: row.modelData.time || ""
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textMicro
            }
            Column {
                x: 30
                y: 9
                width: parent.width - 30 - 56
                spacing: 2
                Text {
                    width: parent.width
                    text: row.modelData.summary || row.modelData.app
                    textFormat: Text.PlainText
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: row.modelData.body
                    textFormat: Text.PlainText
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                }
            }
        }
    }
    Text {
        anchors.centerIn: list
        visible: root.entries.length === 0
        text: "NOTHING NEW"
        color: DsTheme.inkFaint
        font.pixelSize: DsTheme.textSmall
        font.letterSpacing: 2.4
    }
    DsChip {
        x: 12
        y: parent.height - 42
        width: parent.width - 24
        height: 30
        label: "CLEAR ALL"
        enabled: root.entries.length > 0
        onClicked: root.mrxIpc.clearNotificationHistory()
    }
}
