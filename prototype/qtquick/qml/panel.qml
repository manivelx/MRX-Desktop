pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

Item {
    id: root
    required property var mrxIpc
    required property bool compositingAvailable
    required property var popupController
    required property int panelWidth
    required property string monitorName
    width: panelWidth
    height: 76

    Rectangle {
        anchors.fill: parent
        anchors.margins: 8
        radius: MRXTheme.radiusPanel
        color: root.compositingAvailable ? MRXTheme.panelTranslucent : MRXTheme.panel
        border.width: 1
        border.color: MRXTheme.borderStrong

        Row {
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            spacing: 18

            Text {
                width: 44
                anchors.verticalCenter: parent.verticalCenter
                text: "MRX"
                color: MRXTheme.textPrimary
                font.pixelSize: MRXTheme.textSection
                font.weight: Font.DemiBold
            }

            Rectangle {
                width: 1
                height: 28
                anchors.verticalCenter: parent.verticalCenter
                color: MRXTheme.borderSubtle
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    width: 76
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Workspaces"
                    color: MRXTheme.textSecondary
                    font.pixelSize: MRXTheme.textBody
                }

                Repeater {
                    model: root.mrxIpc.sequence > 0 ? root.mrxIpc.workspacesForMonitor(root.monitorName) : []
                    delegate: Rectangle {
                        id: workspaceDelegate
                        required property var modelData
                        property bool isActive: modelData.active
                        width: Math.max(28, workspaceLabel.implicitWidth + 16)
                        height: 30
                        radius: 10
                        color: isActive ? MRXTheme.warning : MRXTheme.interactive
                        border.width: 1
                        border.color: isActive ? MRXTheme.warning : MRXTheme.borderStrong

                        Text {
                            id: workspaceLabel
                            anchors.centerIn: parent
                            text: workspaceDelegate.modelData.name
                            color: workspaceDelegate.modelData.active ? MRXTheme.background : MRXTheme.textSecondary
                            font.pixelSize: MRXTheme.textSmall
                            font.weight: workspaceDelegate.modelData.active ? Font.DemiBold : Font.Normal
                        }

                        MouseArea {
                            objectName: "mrxWorkspaceInput"
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.mrxIpc.switchWorkspaceOnMonitor(root.monitorName, workspaceDelegate.modelData.id)
                        }
                    }
                }
            }

            Item { width: Math.max(80, parent.width - 720); height: 1 }

            Rectangle {
                width: 10
                height: 10
                radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: root.mrxIpc.connected ? MRXTheme.positive : MRXTheme.warning
            }

            Rectangle {
                radius: 15
                color: MRXTheme.interactive
                border.color: "#36ffffff"
                width: 112
                height: 38
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    anchors.centerIn: parent
                    text: "System  ⌄"
                    color: "#f4f4f5"
                    font.pixelSize: 13
                }
                MouseArea {
                    objectName: "mrxSystemInput"
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.popupController.showPopup(root.monitorName)
                }
            }
        }
    }
}
