pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Every window on this monitor (all workspaces), in a rounded pill. Click focuses,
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
        anchors.bottomMargin: root.autoHide ? 8 : 0
        // The reference dock: a small, fully rounded near-black pill, no outline, bare icons.
        radius: height / 2
        color: Qt.rgba(0.04, 0.04, 0.04, root.compositingAvailable ? 0.96 : 1.0)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.07)

        ListView {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 0
            orientation: ListView.Horizontal
            boundsBehavior: Flickable.StopAtBounds
            clip: false
            visible: root.height > 20
            model: root.items

            delegate: Item {
                id: cell
                required property var modelData
                width: 46
                height: ListView.view.height

                Accessible.role: Accessible.Button
                Accessible.name: modelData.title

                // No tile behind the icon: the original dock shows bare icons.
                DsAppIcon {
                    id: tile
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -1
                    width: 26
                    height: 26
                    opacity: cell.modelData.minimized ? 0.45 : 1
                    scale: area.containsMouse && !cell.modelData.minimized ? 1.25 : 1
                    // The shell resolves the window class through desktop entries.
                    icon: String(cell.modelData.iconName || "")
                    fallback: String(cell.modelData.appClass || cell.modelData.title || "?")
                    ink: DsTheme.ink

                    Behavior on scale {
                        NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutBack }
                    }
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 2
                    visible: cell.modelData.id >= 0
                    width: cell.modelData.focused ? 10 : 3
                    opacity: cell.modelData.workspace === cell.modelData.activeWorkspace ? 1 : 0.4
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
                        if (cell.modelData.id < 0) {
                            if (mouse.button === Qt.LeftButton)
                                root.mrxIpc.launchApplication(String(cell.modelData.desktopId))
                        } else if (mouse.button === Qt.MiddleButton)
                            root.mrxIpc.closeWindow(cell.modelData.id)
                        else if (!cell.modelData.minimized) {
                            // An app on another workspace: go there first, then focus it.
                            if (cell.modelData.workspace !== undefined
                                    && cell.modelData.workspace !== cell.modelData.activeWorkspace)
                                root.mrxIpc.switchWorkspaceOnMonitor(String(cell.modelData.monitor), cell.modelData.workspace)
                            root.mrxIpc.focusWindow(cell.modelData.id)
                        }
                    }
                }
            }
        }
    }
}
