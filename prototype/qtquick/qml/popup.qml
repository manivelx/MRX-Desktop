pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

Item {
    id: root
    required property var mrxIpc
    required property bool compositingAvailable
    required property string monitorName
    readonly property var workspaceList: root.mrxIpc.sequence > 0
                                         ? root.mrxIpc.workspacesForMonitor(root.monitorName) : []
    readonly property int monitorActiveWorkspace: {
        for (let i = 0; i < workspaceList.length; ++i) {
            if (workspaceList[i].active)
                return workspaceList[i].id
        }
        return 1
    }
    width: 360
    height: 280

    MRXSurface {
        anchors.fill: parent
        anchors.margins: 6
        surfaceRadius: MRXTheme.radiusPopup
        surfaceColor: root.compositingAvailable ? MRXTheme.elevatedTranslucent : MRXTheme.elevated
        surfaceBorderWidth: 1
        surfaceBorderColor: MRXTheme.borderStrong

        Column {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 6

            Row {
                width: parent.width
                height: 28
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "System Center"
                    color: MRXTheme.textPrimary
                    font.pixelSize: MRXTheme.textSection
                    font.weight: Font.DemiBold
                }

                Item { width: 1; height: 1 }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mrxIpc.connected ? "● CONNECTED" : "● OFFLINE"
                    color: root.mrxIpc.connected ? MRXTheme.positive : MRXTheme.warning
                    font.pixelSize: MRXTheme.textMeta
                    font.weight: Font.DemiBold
                }
            }

            Text {
                width: parent.width
                height: 16
                text: root.mrxIpc.connected
                      ? root.mrxIpc.activeMonitor + "  ·  " + root.mrxIpc.compositor
                      : root.mrxIpc.status
                color: MRXTheme.textSecondary
                font.pixelSize: MRXTheme.textSmall
                elide: Text.ElideRight
            }

            Rectangle {
                width: parent.width
                height: 1
                color: MRXTheme.borderSubtle
            }

            Row {
                width: parent.width
                height: 14

                Text {
                    text: "WORKSPACES"
                    color: MRXTheme.textMuted
                    font.pixelSize: MRXTheme.textMeta
                    font.weight: Font.DemiBold
                }

                Item { width: 1; height: 1 }

                Text {
                    anchors.right: parent.right
                    text: root.mrxIpc.connected ? root.monitorName : "Waiting for WM"
                    color: MRXTheme.textMuted
                    font.pixelSize: MRXTheme.textMeta
                }
            }

            Flow {
                width: parent.width
                height: 68
                spacing: 8
                flow: Flow.LeftToRight

                Repeater {
                    model: root.workspaceList

                    delegate: MRXButton {
                        required property var modelData
                        objectName: "mrxSystemCenterWorkspace"
                        width: 88
                        height: 30
                        label: modelData.name
                        enabled: root.mrxIpc.connected
                        cornerRadius: MRXTheme.radiusSmall
                        horizontalPadding: 8
                        buttonColor: modelData.active ? MRXTheme.accent : MRXTheme.interactive
                        hoverColor: modelData.active ? MRXTheme.accent : MRXTheme.interactiveHover
                        pressedColor: MRXTheme.accent
                        outlineColor: modelData.active ? MRXTheme.accent : MRXTheme.borderStrong
                        foregroundColor: modelData.active ? MRXTheme.background : MRXTheme.textPrimary
                        onClicked: root.mrxIpc.switchWorkspaceOnMonitor(root.monitorName, modelData.id)
                    }
                }
            }

            Row {
                width: parent.width
                height: 48
                spacing: 8

                MRXSurface {
                    width: (parent.width - 8) / 2
                    height: parent.height
                    surfaceRadius: MRXTheme.radiusMedium
                    surfaceColor: MRXTheme.interactive
                    surfaceBorderColor: MRXTheme.borderSubtle

                    Column {
                        anchors.centerIn: parent
                        spacing: 2

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.mrxIpc.connected ? String(root.mrxIpc.windowCount) : "—"
                            color: MRXTheme.textPrimary
                            font.pixelSize: MRXTheme.textTitle
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "OPEN WINDOWS"
                            color: MRXTheme.textMuted
                            font.pixelSize: MRXTheme.textMeta
                        }
                    }
                }

                MRXSurface {
                    width: (parent.width - 8) / 2
                    height: parent.height
                    surfaceRadius: MRXTheme.radiusMedium
                    surfaceColor: MRXTheme.interactive
                    surfaceBorderColor: MRXTheme.borderSubtle

                    Column {
                        anchors.centerIn: parent
                        spacing: 2

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.mrxIpc.connected ? String(root.monitorActiveWorkspace) : "—"
                            color: MRXTheme.textPrimary
                            font.pixelSize: MRXTheme.textTitle
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "ACTIVE WORKSPACE"
                            color: MRXTheme.textMuted
                            font.pixelSize: MRXTheme.textMeta
                        }
                    }
                }
            }

            Text {
                width: parent.width
                height: 14
                text: "Choose a workspace · Esc to close"
                color: MRXTheme.textMuted
                font.pixelSize: MRXTheme.textMeta
            }
        }
    }
}
