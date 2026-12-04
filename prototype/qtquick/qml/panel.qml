pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Top bar: separate islands on a transparent window. Items named "mrxSurface"
// define the window shape when it cannot be alpha-composited.
Item {
    id: root
    required property var mrxIpc
    required property bool compositingAvailable
    required property var popupController
    required property int panelWidth
    required property string monitorName
    width: panelWidth
    height: 42

    readonly property color islandColor: compositingAvailable
        ? Qt.rgba(DsTheme.surface.r, DsTheme.surface.g, DsTheme.surface.b, 0.93)
        : DsTheme.surface

    component Island: Rectangle {
        objectName: "mrxSurface"
        y: 6
        height: 30
        radius: DsTheme.radiusPanel
        color: root.islandColor
    }

    Island {
        x: 10
        width: workspaces.width + 16

        Row {
            id: workspaces
            x: 8
            height: parent.height
            spacing: 2

            Repeater {
                model: root.mrxIpc.sequence > 0 ? root.mrxIpc.workspacesForMonitor(root.monitorName) : []
                delegate: Item {
                    id: chip
                    required property var modelData
                    width: Math.max(24, chipLabel.implicitWidth + 10)
                    height: workspaces.height
                    Accessible.role: Accessible.Button
                    Accessible.name: "Workspace " + modelData.name

                    Text {
                        id: chipLabel
                        anchors.centerIn: parent
                        text: chip.modelData.name
                        color: chip.modelData.active || chip.modelData.windows > 0
                               ? DsTheme.ink : DsTheme.inkFaint
                        font.pixelSize: DsTheme.textSmall
                        font.weight: chip.modelData.active ? Font.DemiBold : Font.Normal
                    }
                    Rectangle {
                        visible: chip.modelData.active
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 3
                        width: 14
                        height: 2
                        color: DsTheme.accent
                    }
                    MouseArea {
                        objectName: "mrxWorkspaceInput"
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.mrxIpc.switchWorkspaceOnMonitor(root.monitorName, chip.modelData.id)
                    }
                }
            }
        }
    }

    Island {
        id: clockIsland
        x: Math.round((root.width - width) / 2)
        width: 90

        DsDotText {
            id: clock
            anchors.centerIn: parent
            pitch: 2.2
            text: Qt.formatTime(new Date(), "HH:mm")
        }
        Timer {
            interval: 1000
            running: true
            repeat: true
            onTriggered: clock.text = Qt.formatTime(new Date(), "HH:mm")
        }
    }

    Island {
        x: clockIsland.x - width - 6
        width: 30
        Accessible.role: Accessible.Button
        Accessible.name: "Applications"

        Grid {
            anchors.centerIn: parent
            columns: 2
            spacing: 3
            Repeater {
                model: 4
                Rectangle { width: 4; height: 4; radius: 2; color: DsTheme.inkDim }
            }
        }
        MouseArea {
            objectName: "mrxLauncherInput"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.popupController.showLauncher(root.monitorName)
        }
    }

    // Hardware readings from the reference are absent: MRX has no backend for them yet.
    Island {
        x: root.width - width - 10
        width: 110
        Accessible.role: Accessible.Button
        Accessible.name: root.mrxIpc.connected ? "System Center" : "System Center, offline"

        Row {
            anchors.centerIn: parent
            spacing: 8
            Rectangle {
                width: 7
                height: 7
                radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: root.mrxIpc.connected ? DsTheme.inkDim : DsTheme.accent
            }
            Text {
                text: root.mrxIpc.connected ? "SYSTEM" : "OFFLINE"
                color: DsTheme.ink
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.4
            }
        }
        MouseArea {
            objectName: "mrxSystemInput"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.popupController.showPopup(root.monitorName)
        }
    }
}
