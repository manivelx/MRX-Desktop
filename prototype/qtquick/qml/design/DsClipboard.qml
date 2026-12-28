pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

Item {
    id: root

    required property var history

    DsDotText {
        x: 12
        y: 16
        text: "CLIPBOARD"
        pitch: 2.6
    }
    DsChip {
        anchors.right: parent.right
        anchors.rightMargin: 14
        y: 12
        width: 70
        height: 26
        label: "CLEAR"
        enabled: list.count > 0
        onClicked: root.history.clear()
    }
    Text {
        x: 12
        y: 56
        visible: list.count === 0
        text: "Nothing copied yet. Copies are kept here, newest first."
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textSmall
    }
    ListView {
        id: list
        x: 12
        y: 52
        width: parent.width - 24
        height: parent.height - 64
        clip: true
        spacing: 6
        model: root.history.entries
        delegate: Rectangle {
            id: entry
            required property int index
            required property string modelData
            width: list.width
            height: 44
            radius: DsTheme.radiusChip
            color: area.containsMouse ? DsTheme.surface3 : DsTheme.surface2

            Text {
                anchors.fill: parent
                anchors.margins: 10
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                elide: Text.ElideRight
                maximumLineCount: 1
                text: entry.modelData.slice(0, 200).replace(/\s+/g, " ")
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.history.copy(entry.index)
            }
        }
    }
}
