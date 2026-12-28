pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// What is using the machine: processes grouped by name, sorted by CPU or memory. Your own
// programs can be ended; the session's and the system's are listed but protected.
Item {
    id: root
    readonly property bool awake: visible && Window.window !== null && Window.window.visible
    required property var tools
    property bool byMemory: true
    readonly property var table: tools.processTable
    readonly property var rows: {
        const list = (table.rows || []).slice()
        list.sort((a, b) => byMemory ? b.memMb - a.memMb : (b.cpu - a.cpu) || (b.memMb - a.memMb))
        return list.slice(0, 80)
    }
    function gb(mb) { return (mb / 1024).toFixed(1) + " GB" }

    Timer {
        interval: 2000
        running: root.awake
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tools.refreshProcessTable()
    }

    Rectangle {
        anchors.fill: parent
        radius: DsTheme.radiusCard
        color: DsTheme.surface
        border.width: 1
        border.color: DsTheme.outline

        // Header: memory in use, and what the CPU figures mean.
        Rectangle {
            id: chip
            x: 14; y: 14
            width: 38; height: 38; radius: 19
            color: DsTheme.surface3
            DsIcon { anchors.centerIn: parent; name: "chart"; size: 16; color: DsTheme.inkDim }
        }
        Text {
            textFormat: Text.PlainText
            x: 62; y: 14
            text: "Memory " + root.gb(root.table.usedMb || 0) + " of " + root.gb(root.table.totalMb || 0)
            color: DsTheme.ink
            font.family: DsTheme.sansFamily
            font.pixelSize: DsTheme.textBig
        }
        Text {
            textFormat: Text.PlainText
            x: 62; y: 36
            text: "CPU: 100 % is one full core, " + (root.table.cores || 1) + " cores in all"
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textSmall
        }

        // By CPU | By memory
        Rectangle {
            id: tabs
            x: 14; y: 66
            width: parent.width - 28; height: 34
            radius: 17
            color: DsTheme.surface2
            Rectangle {
                width: parent.width / 2; height: parent.height; radius: 17
                x: root.byMemory ? parent.width / 2 : 0
                color: DsTheme.ink
                Behavior on x { NumberAnimation { duration: DsTheme.animate ? 200 : 0; easing.type: Easing.OutCubic } }
            }
            Repeater {
                model: ["By CPU", "By memory"]
                delegate: Item {
                    id: tab
                    required property int index
                    required property string modelData
                    x: index * parent.width / 2
                    width: parent.width / 2; height: parent.height
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: tab.modelData
                        color: (tab.index === 1) === root.byMemory ? DsTheme.surface : DsTheme.inkDim
                        font.pixelSize: DsTheme.textSmall
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.byMemory = tab.index === 1
                    }
                }
            }
        }

        ListView {
            id: list
            x: 14
            y: 110
            width: parent.width - 28
            height: parent.height - 110 - 10
            clip: true
            spacing: 0
            boundsBehavior: Flickable.StopAtBounds
            model: root.rows
            delegate: Item {
                id: row
                required property var modelData
                width: list.width
                height: 38
                readonly property bool mine: modelData.kind === "user"
                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: 2
                    anchors.bottomMargin: 2
                    radius: 10
                    color: rowArea.containsMouse ? DsTheme.surface2 : "transparent"
                }
                MouseArea { id: rowArea; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                Text {
                    x: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 280
                    text: row.modelData.name + (row.modelData.count > 1 ? "  ×" + row.modelData.count : "")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: row.mine ? DsTheme.ink : DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                }
                Text {
                    textFormat: Text.PlainText
                    x: parent.width - 250
                    width: 70
                    horizontalAlignment: Text.AlignRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.cpu.toFixed(1) + " %"
                    color: row.modelData.cpu >= 50 ? DsTheme.accent : DsTheme.inkDim
                    font.family: DsTheme.monoFamily
                    font.pixelSize: DsTheme.textMicro
                }
                Text {
                    textFormat: Text.PlainText
                    x: parent.width - 170
                    width: 70
                    horizontalAlignment: Text.AlignRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: Math.round(row.modelData.memMb) + " MB"
                    color: row.mine ? DsTheme.ink : DsTheme.inkDim
                    font.family: DsTheme.monoFamily
                    font.pixelSize: DsTheme.textMicro
                }
                DsChip {
                    visible: row.mine
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    width: 54
                    height: 26
                    label: "End"
                    onClicked: root.tools.terminateAll(row.modelData.pids)
                }
                Text {
                    textFormat: Text.PlainText
                    visible: !row.mine
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.kind === "session" ? "SESSION" : "SYSTEM"
                    color: DsTheme.inkFaint
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 9
                    font.letterSpacing: 1.5
                }
            }
        }
    }
}
