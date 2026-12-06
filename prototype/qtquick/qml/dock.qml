pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Windows on this monitor's active workspace, in a rounded pill. Click focuses,
// middle click closes. Icons grow under the pointer; the focused one gets a red bar.
Item {
    id: root

    required property var mrxIpc
    required property bool compositingAvailable
    property var items: []
    property var dockHost: null
    property bool autoHide: false

    HoverHandler {
        onHoveredChanged: if (root.dockHost) root.dockHost.setWide(hovered)
    }

    Rectangle {
        objectName: "mrxSurface"
        anchors.fill: parent
        radius: height / 2.4
        color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.88 : 1.0)
        border.width: 1
        border.color: DsTheme.outline

        ListView {
            anchors.fill: parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            orientation: ListView.Horizontal
            boundsBehavior: Flickable.StopAtBounds
            clip: false
            visible: root.height > 20
            model: root.items

            delegate: Item {
                id: cell
                required property var modelData
                width: 40
                height: ListView.view.height

                Accessible.role: Accessible.Button
                Accessible.name: modelData.title

                Rectangle {
                    id: tile
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -2
                    width: 30
                    height: 30
                    radius: 10
                    color: cell.modelData.focused ? DsTheme.ink
                           : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                    opacity: cell.modelData.minimized ? 0.45 : 1
                    scale: area.containsMouse && !cell.modelData.minimized ? 1.12 : 1

                    Behavior on scale {
                        NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutBack }
                    }
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

                    DsAppIcon {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        // The shell resolves the window class through desktop entries.
                        icon: String(cell.modelData.iconName || "")
                        fallback: String(cell.modelData.appClass || cell.modelData.title || "?")
                        ink: cell.modelData.focused ? DsTheme.surface : DsTheme.ink
                    }
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 3
                    width: cell.modelData.focused ? 10 : 3
                    height: 2
                    radius: 1
                    color: cell.modelData.focused ? DsTheme.accent : DsTheme.inkFaint

                    Behavior on width {
                        NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo }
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
