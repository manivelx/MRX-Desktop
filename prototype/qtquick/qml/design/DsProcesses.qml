pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// The busiest processes of this user, refreshed while the panel is open.
Item {
    id: root
    required property var tools

    Timer {
        interval: 2000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tools.refreshProcesses()
    }
    DsDotText { x: 16; y: 18; pitch: 2.6; text: "PROCESSES" }

    ListView {
        id: list
        x: 12
        y: 56
        width: parent.width - 24
        height: parent.height - 56 - 12
        clip: true
        spacing: 4
        model: root.tools.processes
        delegate: Rectangle {
            id: row
            required property var modelData
            width: list.width
            height: 38
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Text {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 170
                text: row.modelData.name
                textFormat: Text.PlainText
                color: DsTheme.ink
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            Text {
                x: parent.width - 150
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.cpu.toFixed(1) + "% CPU"
                color: row.modelData.cpu > 50 ? DsTheme.accent : DsTheme.inkDim
                font.pixelSize: DsTheme.textMicro
            }
            Text {
                x: parent.width - 90
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.mem.toFixed(1) + "% MEM"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textMicro
            }
            DsChip {
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                height: 26
                label: "×"
                onClicked: root.tools.terminate(row.modelData.pid)
            }
        }
    }
}
