pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Top bar: separate islands on a transparent window. Items named "mrxSurface"
// define the window shape when it cannot be alpha-composited.
Item {
    id: root
    property string distroLogo: ""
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

    // Workspaces are shown with kanji numerals, as in the reference.
    function numeral(name) {
        const kanji = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        const n = parseInt(name)
        return n >= 1 && n <= 10 ? kanji[n - 1] : name
    }
    readonly property var sys: mrxIpc.system

    component Stat: Row {
        id: stat
        property string icon: ""
        property string value: ""
        property bool alert: false
        visible: value !== ""
        spacing: 4
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        DsIcon {
            anchors.verticalCenter: parent.verticalCenter
            size: 11
            name: stat.icon
            color: stat.alert ? DsTheme.accent : DsTheme.inkDim
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: stat.value
            color: stat.alert ? DsTheme.accent : DsTheme.ink
            font.family: DsTheme.monoFamily
            font.pixelSize: 10
        }
    }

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

        // One underline that slides; it lives outside the delegates, which are
        // recreated on every snapshot.
        Rectangle {
            id: underline
            property int activeIndex: -1
            readonly property Item target: chips.count > 0 && activeIndex >= 0
                                           ? chips.itemAt(activeIndex) : null
            function refresh() {
                const list = root.mrxIpc.sequence > 0
                           ? root.mrxIpc.workspacesForMonitor(root.monitorName) : []
                activeIndex = list.findIndex(entry => entry.active)
            }
            z: 1
            y: parent.height - 5
            width: 14
            height: 2
            color: DsTheme.accent
            visible: target !== null
            x: target ? workspaces.x + target.x + (target.width - width) / 2 : 0
            Behavior on x {
                NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo }
            }
            Component.onCompleted: refresh()
            Connections {
                target: root.mrxIpc
                function onSnapshotChanged() { underline.refresh() }
            }
        }

        Row {
            id: workspaces
            x: 8
            height: parent.height
            spacing: 2

            Repeater {
                id: chips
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
                        text: root.numeral(chip.modelData.name)
                        color: chip.modelData.active || chip.modelData.windows > 0
                               ? DsTheme.ink : DsTheme.inkFaint
                        font.pixelSize: DsTheme.textSmall
                        font.weight: chip.modelData.active ? Font.DemiBold : Font.Normal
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
        MouseArea {
            objectName: "mrxDashboardInput"
            Accessible.role: Accessible.Button
            Accessible.name: "Dashboard"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.popupController.showRequested("control", root.monitorName)
        }
    }

    Island {
        x: clockIsland.x - width - 6
        width: 30
        Accessible.role: Accessible.Button
        Accessible.name: "Applications"

        Image {
            id: logo
            anchors.centerIn: parent
            width: 18
            height: 18
            sourceSize: Qt.size(36, 36)
            fillMode: Image.PreserveAspectFit
            source: root.distroLogo
        }
        Grid {
            visible: logo.status !== Image.Ready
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

    Timer {
        interval: 5000
        running: root.mrxIpc.connected
        repeat: true
        triggeredOnStart: true
        onTriggered: root.mrxIpc.refreshSystem()
    }

    // Live readings; each one hides itself when the backend has no value.
    Island {
        id: statusIsland
        x: root.width - 10 - 110 - 6 - width
        width: statusRow.width + 22
        Accessible.role: Accessible.Button
        Accessible.name: "Control centre"

        Row {
            id: statusRow
            anchors.centerIn: parent
            spacing: 12
            Stat {
                icon: "chart"
                value: root.sys.cpu_percent !== undefined && root.sys.cpu_percent !== null ? root.sys.cpu_percent + "%" : ""
                alert: root.sys.cpu_percent >= 90
            }
            Stat {
                icon: "panel"
                value: root.sys.memory_percent !== undefined && root.sys.memory_percent !== null ? root.sys.memory_percent + "%" : ""
                alert: root.sys.memory_percent >= 90
            }
            Stat {
                icon: root.sys.muted ? "mute" : "speaker"
                value: root.sys.volume_percent !== undefined && root.sys.volume_percent !== null
                       ? (root.sys.muted ? "MUTE" : root.sys.volume_percent + "%") : ""
                alert: root.sys.muted === true
            }
            Stat {
                icon: "wifi"
                value: root.sys.wifi_enabled === true ? "ON" : root.sys.wifi_enabled === false ? "OFF" : ""
            }
            Stat {
                icon: root.mrxIpc.doNotDisturb ? "bell-off" : "bell"
                value: root.mrxIpc.doNotDisturb ? "DND" : ""
                alert: true
            }
        }
        MouseArea {
            objectName: "mrxControlInput"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.popupController.showRequested("control", root.monitorName)
        }
    }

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
