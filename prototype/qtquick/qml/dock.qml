pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Windows on this monitor's active workspace. Click focuses, middle click closes.
Item {
    id: root

    required property QtObject mrxIpc
    required property bool compositingAvailable
    property var items: []

    Rectangle {
        objectName: "mrxSurface"
        anchors.fill: parent
        radius: DsTheme.radiusCard
        color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.93 : 1.0)
        border.width: 1
        border.color: DsTheme.outline

        ListView {
            anchors.fill: parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            orientation: ListView.Horizontal
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            model: root.items

            delegate: Item {
                id: cell
                required property var modelData
                width: 46
                height: ListView.view.height

                Accessible.role: Accessible.Button
                Accessible.name: modelData.title

                Rectangle {
                    anchors.centerIn: parent
                    width: 34
                    height: 34
                    radius: DsTheme.radiusChip
                    color: cell.modelData.focused ? DsTheme.ink
                           : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                    opacity: cell.modelData.minimized ? 0.45 : 1
                    scale: area.containsMouse && !cell.modelData.minimized ? 1.12 : 1

                    Behavior on scale {
                        NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutExpo }
                    }
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

                    Text {
                        anchors.centerIn: parent
                        text: String(cell.modelData.appClass || cell.modelData.title || "?")
                              .charAt(0).toUpperCase()
                        color: cell.modelData.focused ? DsTheme.surface : DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                        font.weight: Font.DemiBold
                    }
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 2
                    width: cell.modelData.focused ? 14 : 4
                    height: 3
                    radius: 2
                    color: cell.modelData.focused ? DsTheme.accent : DsTheme.inkFaint

                    Behavior on width {
                        NumberAnimation { duration: DsTheme.motionMed; easing.type: Easing.OutExpo }
                    }
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    // MRX has no unminimize command yet, so a minimized entry only closes.
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.MiddleButton)
                            root.mrxIpc.closeWindow(cell.modelData.id)
                        else if (!cell.modelData.minimized)
                            root.mrxIpc.focusWindow(cell.modelData.id)
                    }
                }
            }
        }
    }
}
