pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

Item {
    id: root
    required property var mrxIpc
    required property bool compositingAvailable
    required property string monitorName
    property string page: "system"
    property string launcherMessage: ""
    readonly property var workspaceList: root.mrxIpc.sequence > 0
                                         ? root.mrxIpc.workspacesForMonitor(root.monitorName) : []
    readonly property int monitorActiveWorkspace: {
        for (let i = 0; i < workspaceList.length; ++i) {
            if (workspaceList[i].active)
                return workspaceList[i].id
        }
        return 1
    }
    width: page === "launcher" ? 420 : 360
    height: page === "launcher" ? 500 : 280

    // Content reveal on each show and page change. The surface itself does not
    // move, because its geometry defines the X11 shape.
    function reveal() { revealAnimation.restart() }

    // Called by the host each time the launcher is shown.
    function resetLauncher() {
        searchInput.text = ""
        // Clearing the text arms the debounce; the full list is loaded here.
        searchDebounce.stop()
        launcherMessage = ""
        applicationList.currentIndex = mrxIpc.applications.length > 0 ? 0 : -1
        applicationList.positionViewAtBeginning()
        mrxIpc.loadApplications()
        searchInput.forceActiveFocus()
    }

    MRXSurface {
        objectName: "mrxSurface"
        anchors.fill: parent
        anchors.margins: 6
        surfaceRadius: MRXTheme.radiusPopup
        surfaceColor: root.compositingAvailable ? MRXTheme.elevatedTranslucent : MRXTheme.elevated
        surfaceBorderWidth: 1
        surfaceBorderColor: MRXTheme.borderStrong

        Rectangle {
            z: 10
            anchors.fill: parent
            anchors.margins: 1
            radius: MRXTheme.radiusPopup
            color: MRXTheme.elevated
            opacity: 0
            NumberAnimation on opacity {
                id: revealAnimation
                running: false
                from: 1
                to: 0
                duration: DsTheme.motionSlow
                easing.type: Easing.OutExpo
            }
        }

        Column {
            visible: root.page === "system"
            anchors.fill: parent
            anchors.margins: 18
            spacing: 5

            Item {
                width: parent.width
                height: 24

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: "System Center"
                    color: MRXTheme.textPrimary
                    font.pixelSize: MRXTheme.textSection
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mrxIpc.connected ? "● CONNECTED" : "● OFFLINE"
                    color: root.mrxIpc.connected ? MRXTheme.positive : MRXTheme.warning
                    font.pixelSize: MRXTheme.textMeta
                    font.weight: Font.DemiBold
                }
            }

            Text {
                width: parent.width
                height: 14
                text: root.mrxIpc.connected
                      ? root.monitorName + "  ·  " + root.mrxIpc.compositor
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

            Item {
                width: parent.width
                height: 14

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: "WORKSPACES"
                    color: MRXTheme.textMuted
                    font.pixelSize: MRXTheme.textMeta
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mrxIpc.connected ? root.monitorName : "Waiting for WM"
                    color: MRXTheme.textMuted
                    font.pixelSize: MRXTheme.textMeta
                }
            }

            Flow {
                width: parent.width
                height: 80
                spacing: 4
                flow: Flow.LeftToRight

                Repeater {
                    model: root.workspaceList

                    delegate: MRXButton {
                        required property var modelData
                        objectName: "mrxSystemCenterWorkspace"
                        width: 70
                        height: 24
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
                height: 42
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

            Row {
                width: parent.width
                height: 26
                spacing: 8

                MRXButton {
                    width: (parent.width - 16) / 3
                    height: 26
                    label: "MASTER"
                    enabled: root.mrxIpc.connected && !!root.mrxIpc.settings.window
                    cornerRadius: MRXTheme.radiusSmall
                    horizontalPadding: 4
                    buttonColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "master-stack" ? MRXTheme.accent : MRXTheme.interactive
                    hoverColor: MRXTheme.interactiveHover
                    outlineColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "master-stack" ? MRXTheme.accent : MRXTheme.borderStrong
                    foregroundColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "master-stack" ? MRXTheme.background : MRXTheme.textPrimary
                    onClicked: root.mrxIpc.setSetting("window.layout", "master-stack")
                }

                MRXButton {
                    width: (parent.width - 16) / 3
                    height: 26
                    label: "MONO"
                    enabled: root.mrxIpc.connected && !!root.mrxIpc.settings.window
                    cornerRadius: MRXTheme.radiusSmall
                    horizontalPadding: 4
                    buttonColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "monocle" ? MRXTheme.accent : MRXTheme.interactive
                    hoverColor: MRXTheme.interactiveHover
                    outlineColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "monocle" ? MRXTheme.accent : MRXTheme.borderStrong
                    foregroundColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "monocle" ? MRXTheme.background : MRXTheme.textPrimary
                    onClicked: root.mrxIpc.setSetting("window.layout", "monocle")
                }

                MRXButton {
                    width: (parent.width - 16) / 3
                    height: 26
                    label: "COLUMNS"
                    enabled: root.mrxIpc.connected && !!root.mrxIpc.settings.window
                    cornerRadius: MRXTheme.radiusSmall
                    horizontalPadding: 4
                    buttonColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "columns" ? MRXTheme.accent : MRXTheme.interactive
                    hoverColor: MRXTheme.interactiveHover
                    outlineColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "columns" ? MRXTheme.accent : MRXTheme.borderStrong
                    foregroundColor: root.mrxIpc.settings.window && root.mrxIpc.settings.window.layout === "columns" ? MRXTheme.background : MRXTheme.textPrimary
                    onClicked: root.mrxIpc.setSetting("window.layout", "columns")
                }
            }
        }

        Column {
            id: launcherColumn
            visible: root.page === "launcher"
            anchors.fill: parent
            anchors.margins: 18
            spacing: 8

            Row {
                width: parent.width
                height: 24
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Application Launcher"
                    color: MRXTheme.textPrimary
                    font.pixelSize: MRXTheme.textSection
                    font.weight: Font.DemiBold
                }

                Item { width: 1; height: 1 }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mrxIpc.connected ? "● READY" : "● OFFLINE"
                    color: root.mrxIpc.connected ? MRXTheme.positive : MRXTheme.warning
                    font.pixelSize: MRXTheme.textMeta
                    font.weight: Font.DemiBold
                }
            }

            Rectangle {
                width: parent.width
                height: 42
                radius: MRXTheme.radiusMedium
                color: MRXTheme.interactive
                border.width: 1
                border.color: MRXTheme.borderStrong

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Search installed applications…"
                    visible: searchInput.text.length === 0
                    color: MRXTheme.textMuted
                    font.pixelSize: MRXTheme.textBody
                }

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    verticalAlignment: TextInput.AlignVCenter
                    color: MRXTheme.textPrimary
                    selectionColor: MRXTheme.accent
                    selectedTextColor: MRXTheme.background
                    font.pixelSize: MRXTheme.textBody
                    clip: true
                    focus: root.page === "launcher"
                    activeFocusOnTab: true
                    selectByMouse: true
                    onTextChanged: searchDebounce.restart()
                    Keys.onDownPressed: {
                        if (applicationList.count > 0) {
                            applicationList.currentIndex = 0
                            applicationList.forceActiveFocus()
                        }
                    }
                    Keys.onReturnPressed: {
                        if (applicationList.count > 0) {
                            const app = root.mrxIpc.applications[applicationList.currentIndex]
                            if (app)
                                root.mrxIpc.launchApplication(app.desktop_file_id)
                        }
                    }
                }
            }

            Text {
                width: parent.width
                height: 14
                text: root.launcherMessage.length > 0
                      ? root.launcherMessage
                      : String(root.mrxIpc.applications.length) + " applications · XDG desktop entries"
                color: MRXTheme.textSecondary
                font.pixelSize: MRXTheme.textMeta
                elide: Text.ElideRight
            }

            ListView {
                id: applicationList
                width: parent.width
                height: parent.height - 124
                clip: true
                spacing: 4
                model: root.mrxIpc.applications
                currentIndex: -1
                Component.onCompleted: currentIndex = root.mrxIpc.applications.length > 0 ? 0 : -1
                keyNavigationEnabled: true
                boundsBehavior: Flickable.StopAtBounds
                Keys.onUpPressed: {
                    if (currentIndex <= 0)
                        searchInput.forceActiveFocus()
                    else
                        currentIndex -= 1
                }
                Keys.onReturnPressed: {
                    const app = root.mrxIpc.applications[currentIndex]
                    if (app)
                        root.mrxIpc.launchApplication(app.desktop_file_id)
                }

                delegate: Rectangle {
                    id: applicationDelegate
                    required property var modelData
                    required property int index
                    width: applicationList.width
                    height: 54
                    radius: MRXTheme.radiusMedium
                    color: applicationList.currentIndex === applicationDelegate.index
                           ? MRXTheme.interactiveHover : MRXTheme.interactive
                    border.width: 1
                    border.color: applicationList.currentIndex === index
                                  ? MRXTheme.borderStrong : MRXTheme.borderSubtle

                    Rectangle {
                        width: 34
                        height: 34
                        radius: 11
                        anchors.left: parent.left
                        anchors.leftMargin: 9
                        anchors.verticalCenter: parent.verticalCenter
                        color: MRXTheme.elevated
                        border.width: 1
                        border.color: MRXTheme.borderSubtle

                        Text {
                            anchors.centerIn: parent
                            text: String(applicationDelegate.modelData.name || "A").charAt(0).toUpperCase()
                            color: MRXTheme.textPrimary
                            font.pixelSize: MRXTheme.textBody
                            font.weight: Font.DemiBold
                        }
                    }

                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 54
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Text {
                            width: parent.width
                            text: applicationDelegate.modelData.name
                            color: MRXTheme.textPrimary
                            font.pixelSize: MRXTheme.textBody
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: applicationDelegate.modelData.generic_name
                                  || applicationDelegate.modelData.comment || "Application"
                            color: MRXTheme.textMuted
                            font.pixelSize: MRXTheme.textMeta
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: applicationList.currentIndex = applicationDelegate.index
                        onClicked: {
                            root.launcherMessage = "Starting " + applicationDelegate.modelData.name
                            root.mrxIpc.launchApplication(applicationDelegate.modelData.desktop_file_id)
                        }
                    }
                }
            }

            Text {
                width: parent.width
                height: 14
                visible: root.mrxIpc.applications.length === 0
                text: root.mrxIpc.connected ? "No matching applications" : "Waiting for MRX WM"
                color: MRXTheme.textMuted
                font.pixelSize: MRXTheme.textMeta
                horizontalAlignment: Text.AlignHCenter
            }

            Text {
                width: parent.width
                height: 12
                text: "Type to search · ↑ ↓ to navigate · Enter to launch"
                color: MRXTheme.textMuted
                font.pixelSize: MRXTheme.textMeta
            }
        }

        Timer {
            id: searchDebounce
            interval: 140
            repeat: false
            onTriggered: root.mrxIpc.searchApplications(searchInput.text)
        }

        Connections {
            target: root.mrxIpc
            function onActionCompleted(message) {
                root.launcherMessage = message
            }
            function onActionFailed(message) {
                root.launcherMessage = message
            }
            function onApplicationsChanged() {
                applicationList.currentIndex = root.mrxIpc.applications.length > 0 ? 0 : -1
            }
        }
    }
}
