pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

Item {
    id: root
    required property var mrxIpc
    required property var clipboardHistory
    required property var store
    required property var tools
    property var popupController: null
    property string armedPower: ""
    required property bool compositingAvailable
    required property string monitorName
    property string page: "system"
    property string statKind: "cpu"
    property int controlTab: 0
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
    width: page === "launcher" || page === "clipboard" ? 420 : page === "session" ? 460 : page === "processes" ? 420 : page === "control" ? 460 : page === "settings" ? 1240 : page === "wallpaper" ? 920 : page === "stat" ? 300 : 360
    height: page === "launcher" || page === "clipboard" ? 500
            : page === "control" ? 562 : page === "settings" ? 800
            : page === "session" ? 350 : page === "wallpaper" ? 380 : page === "notifications" ? 420
            : page === "glyph" ? 340 : page === "processes" ? 460
            : page === "displays" ? 440 : page === "game" ? 260 : page === "stat" ? (statKind === "cpu" || statKind === "memory" ? 332 : (statKind === "gpu" || statKind === "disk" ? 268 : 126)) : 356

    // Loader.item is typed QObject; this untyped handle lets the page be used without lint warnings.
    readonly property var controlItem: controlLoader.item
    // Fit the control centre's window to the page it shows.
    function fitControl() {
        const control = root.controlItem
        if (page === "control" && control && root.popupController)
            root.popupController.fitHeight(control.desiredHeight + (root.height - control.height))
    }

    // The shell's views share one engine, so this themes all of them.
    Binding {
        target: DsTheme
        property: "mode"
        value: {
            const theme = (root.mrxIpc.settings.appearance || {}).theme
            return theme === "light" || theme === "manga" ? theme : "dark"
        }
    }
    // Accent colour and interface size are chosen in Settings and stored as shell preferences.
    Binding {
        target: DsTheme
        property: "accent"
        value: {
            const hex = root.store ? String(root.store.prefs["accent_hex"] || "") : ""
            return /^#[0-9a-fA-F]{6}$/.test(hex) ? hex : "#d71921"
        }
    }
    Binding {
        target: DsTheme
        property: "scale"
        value: {
            const size = root.store ? Number(root.store.prefs["ui_scale"] || 100) : 100
            return Math.max(0.8, Math.min(1.3, size / 100))
        }
    }
    Binding {
        target: DsTheme
        property: "animate"
        value: (root.mrxIpc.settings.animation || {}).enabled !== false
    }

    // Content reveal on each show and page change. The surface itself does not
    // move, because its geometry defines the X11 shape.
    function applyControlTab() {
        const control = root.controlItem
        if (control)
            control.tab = controlTab
    }
    // The tab the person leaves the control centre on is the one it opens on next time.
    Connections {
        target: root.controlItem
        function onTabChanged() { root.controlTab = root.controlItem.tab }
    }

    function reveal() {
        armedPower = ""
        sessionPage.reset()
        if (page === "control")
            applyControlTab()
        if (page === "wallpaper")
            wallpaperPage.open()
        revealAnimation.restart()
    }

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

    // Positions are absolute: both pages have a fixed size set by the host.
    Rectangle {
        id: surface
        objectName: "mrxSurface"
        x: 6
        y: 6
        width: root.width - 12
        height: root.height - 12
        radius: DsTheme.radiusCard
        color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.93 : 1.0)
        border.width: 1
        border.color: DsTheme.outline

        Loader {
            id: settingsLoader
            anchors.fill: parent
            // Built in the background the first time Settings is opened, then kept (RAM at
            // start, not on every open).
            active: false
            asynchronous: true
            Component.onCompleted: if (root.page === "settings") active = true
            visible: root.page === "settings"
            opacity: status === Loader.Ready && root.page === "settings" ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: DsTheme.animate ? 140 : 0; easing.type: Easing.OutCubic } }
            source: "DsSettingsApp.qml"
            onLoaded: {
                const app = item as DsSettingsApp
                app.mrxIpc = Qt.binding(() => root.mrxIpc)
                app.store = Qt.binding(() => root.store)
                app.tools = Qt.binding(() => root.tools)
                app.popupController = Qt.binding(() => root.popupController)
                app.monitorName = root.monitorName
                if (root.page === "settings")
                    app.refresh()
            }
        }
        Connections {
            target: root
            function onPageChanged() {
                if (root.page === "settings")
                    settingsLoader.active = true
                const app = settingsLoader.item as DsSettingsApp
                if (root.page === "settings" && app)
                    app.refresh()
            }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        // Not asynchronous: the host sizes the window to the page right after showing it.
        Loader {
            id: controlLoader
            anchors.fill: parent
            visible: root.page === "control"
            active: false
            Component.onCompleted: if (root.page === "control") active = true
            sourceComponent: Component {
                DsControl {
                    // Shown only once the loader has finished, so the page sees the same
                    // hidden-to-shown change as on every later open.
                    visible: false
                    mrxIpc: root.mrxIpc
                    store: root.store
                    tools: root.tools
                    popupController: root.popupController
                    monitorName: root.monitorName
                    onDesiredHeightChanged: root.fitControl()
                    onVisibleChanged: if (visible) root.fitControl()
                }
            }
            onLoaded: {
                root.controlItem.tab = root.controlTab
                root.controlItem.visible = Qt.binding(() => root.page === "control")
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "control") controlLoader.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_processes
            anchors.fill: parent
            visible: root.page === "processes"
            active: false
            Component.onCompleted: if (root.page === "processes") active = true
            sourceComponent: Component {
                DsProcesses {
                tools: root.tools
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "processes") lazy_processes.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_displays
            anchors.fill: parent
            visible: root.page === "displays"
            active: false
            Component.onCompleted: if (root.page === "displays") active = true
            sourceComponent: Component {
                DsDisplays {
                mrxIpc: root.mrxIpc
                tools: root.tools
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "displays") lazy_displays.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_game
            anchors.fill: parent
            visible: root.page === "game"
            active: false
            Component.onCompleted: if (root.page === "game") active = true
            sourceComponent: Component {
                DsGame {
                mrxIpc: root.mrxIpc
                store: root.store
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "game") lazy_game.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_glyph
            anchors.fill: parent
            visible: root.page === "glyph"
            active: false
            Component.onCompleted: if (root.page === "glyph") active = true
            sourceComponent: Component {
                DsGlyphPanel {
                store: root.store
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "glyph") lazy_glyph.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_notifications
            anchors.fill: parent
            visible: root.page === "notifications"
            active: false
            Component.onCompleted: if (root.page === "notifications") active = true
            sourceComponent: Component {
                DsNotifications {
                mrxIpc: root.mrxIpc
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "notifications") lazy_notifications.active = true }
        }
        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_stat
            anchors.fill: parent
            visible: root.page === "stat"
            active: false
            Component.onCompleted: if (root.page === "stat") active = true
            sourceComponent: Component {
                DsStatCard {
                mrxIpc: root.mrxIpc
                tools: root.tools
                kind: root.statKind
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "stat") lazy_stat.active = true }
        }
        DsSession {
            id: sessionPage
            anchors.fill: parent
            visible: root.page === "session"
            mrxIpc: root.mrxIpc
            popupController: root.popupController
            monitorName: root.monitorName
        }
        DsWallpaper {
            id: wallpaperPage
            anchors.fill: parent
            visible: root.page === "wallpaper"
            active: visible
            mrxIpc: root.mrxIpc
            tools: root.tools
            onCloseRequested: root.popupController.showRequested("wallpaper", root.monitorName)
        }

        // Built the first time the page is opened, then kept (RAM at start, not on every open).
        Loader {
            id: lazy_clipboard
            anchors.fill: parent
            visible: root.page === "clipboard"
            active: false
            Component.onCompleted: if (root.page === "clipboard") active = true
            sourceComponent: Component {
                DsClipboard {
                history: root.clipboardHistory
                }
            }
        }
        Connections {
            target: root
            function onPageChanged() { if (root.page === "clipboard") lazy_clipboard.active = true }
        }

        Item {
            id: systemPage
            visible: root.page === "system"
            anchors.fill: parent

            readonly property string layoutName:
                root.mrxIpc.settings.window ? root.mrxIpc.settings.window.layout : ""

            DsDotText {
                x: 12
                y: 16
                text: "SYSTEM"
                pitch: 2.6
            }
            Rectangle {
                anchors.right: parent.right
                anchors.rightMargin: 12
                y: 21
                width: 8
                height: 8
                radius: 4
                color: root.mrxIpc.connected ? DsTheme.ink : DsTheme.accent
            }
            Text {
                textFormat: Text.PlainText
                x: 12
                y: 42
                width: parent.width - 24
                text: root.mrxIpc.connected
                      ? root.monitorName + "  ·  " + root.mrxIpc.compositor
                      : root.mrxIpc.status
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            Text {
                x: 12
                y: 66
                text: "WORKSPACES"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.4
            }
            Flow {
                x: 12
                y: 84
                width: 324
                height: 58
                spacing: 6

                Repeater {
                    model: root.workspaceList

                    delegate: DsChip {
                        required property var modelData
                        objectName: "mrxSystemCenterWorkspace"
                        width: 60
                        height: 26
                        label: modelData.name
                        selected: modelData.active
                        enabled: root.mrxIpc.connected
                        onClicked: root.mrxIpc.switchWorkspaceOnMonitor(root.monitorName, modelData.id)
                    }
                }
            }
            Row {
                x: 12
                y: 154
                spacing: 8

                Repeater {
                    model: [
                        { title: "OPEN WINDOWS",
                          value: root.mrxIpc.connected ? String(root.mrxIpc.windowCount) : "-" },
                        { title: "ACTIVE WORKSPACE",
                          value: root.mrxIpc.connected ? String(root.monitorActiveWorkspace) : "-" }
                    ]

                    delegate: Rectangle {
                        id: statCard
                        required property var modelData
                        width: 158
                        height: 52
                        radius: DsTheme.radiusChip
                        color: DsTheme.surface2

                        DsDotText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 9
                            pitch: 2.8
                            text: statCard.modelData.value
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 35
                            text: statCard.modelData.title
                            color: DsTheme.inkDim
                            font.pixelSize: DsTheme.textMicro
                            font.letterSpacing: 1.4
                        }
                    }
                }
            }
            Row {
                x: 12
                y: 222
                spacing: 8

                Repeater {
                    model: [
                        { label: "DWINDLE", value: "dwindle" },
                        { label: "MASTER", value: "master-stack" },
                        { label: "MONO", value: "monocle" },
                        { label: "COLUMNS", value: "columns" }
                    ]

                    delegate: DsChip {
                        required property var modelData
                        width: (324 - 24) / 4
                        height: 28
                        label: modelData.label
                        selected: systemPage.layoutName === modelData.value
                        enabled: root.mrxIpc.connected && !!root.mrxIpc.settings.window
                        onClicked: root.mrxIpc.setSetting("window.layout", modelData.value)
                    }
                }
            }
            Row {
                x: 12
                y: 262
                spacing: 8

                Repeater {
                    model: [
                        { label: "DARK", value: "manga-dark" },
                        { label: "LIGHT", value: "manga-light" },
                        { label: "NO WALL", value: "none" }
                    ]

                    delegate: DsChip {
                        required property var modelData
                        width: (324 - 16) / 3
                        height: 28
                        label: modelData.label
                        selected: !!root.mrxIpc.settings.appearance
                                  && root.mrxIpc.settings.appearance.wallpaper === modelData.value
                        enabled: root.mrxIpc.connected && !!root.mrxIpc.settings.appearance
                        onClicked: root.mrxIpc.setSetting("appearance.wallpaper", modelData.value)
                    }
                }
            }
            // Each of these needs a second click within a few seconds.
            Row {
                x: 12
                y: 298
                spacing: 8

                Repeater {
                    model: [
                        { label: "LOG OUT", value: "logout" },
                        { label: "SLEEP", value: "suspend" },
                        { label: "RESTART", value: "reboot" },
                        { label: "SHUT DOWN", value: "poweroff" }
                    ]

                    delegate: DsChip {
                        required property var modelData
                        width: (324 - 24) / 4
                        height: 28
                        selected: root.armedPower === modelData.value
                        label: selected ? "CONFIRM?" : modelData.label
                        enabled: root.mrxIpc.connected
                        onClicked: {
                            if (!selected) {
                                root.armedPower = modelData.value
                                disarm.restart()
                                return
                            }
                            root.armedPower = ""
                            if (modelData.value === "logout")
                                root.mrxIpc.logout()
                            else
                                root.mrxIpc.power(modelData.value)
                        }
                    }
                }
            }
            Timer {
                id: disarm
                interval: 4000
                onTriggered: root.armedPower = ""
            }
        }

        Item {
            visible: root.page === "launcher"
            anchors.fill: parent

            DsDotText {
                x: 12
                y: 16
                text: "APPS"
                pitch: 2.6
            }
            Text {
                textFormat: Text.PlainText
                anchors.right: parent.right
                anchors.rightMargin: 12
                y: 19
                text: root.mrxIpc.connected ? String(root.mrxIpc.applications.length) : "OFFLINE"
                color: root.mrxIpc.connected ? DsTheme.inkDim : DsTheme.accent
                font.pixelSize: DsTheme.textSmall
            }
            Rectangle {
                x: 12
                y: 50
                width: parent.width - 24
                height: 42
                radius: height / 2
                color: DsTheme.surface2
                border.width: searchInput.activeFocus ? 1 : 0
                border.color: DsTheme.inkFaint

                Rectangle {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8
                    height: 8
                    radius: 4
                    color: DsTheme.accent
                }
                Text {
                    x: 34
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Search applications"
                    visible: searchInput.text.length === 0
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textBody
                }
                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 34
                    anchors.rightMargin: 16
                    verticalAlignment: TextInput.AlignVCenter
                    color: DsTheme.ink
                    selectionColor: DsTheme.accent
                    selectedTextColor: DsTheme.accentInk
                    font.pixelSize: DsTheme.textBody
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
                textFormat: Text.PlainText
                x: 12
                y: 102
                width: parent.width - 24
                text: root.launcherMessage
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            ListView {
                id: applicationList
                x: 12
                y: 122
                width: parent.width - 24
                height: parent.height - 152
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

                delegate: Item {
                    id: applicationDelegate
                    required property var modelData
                    required property int index
                    readonly property bool current: ListView.isCurrentItem
                    width: applicationList.width
                    height: 52

                    Rectangle {
                        anchors.fill: parent
                        radius: DsTheme.radiusChip
                        color: DsTheme.surface3
                        opacity: applicationDelegate.current ? 1 : 0

                        Behavior on opacity { NumberAnimation { duration: DsTheme.motionFast } }
                    }
                    Rectangle {
                        x: 9
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34
                        height: 34
                        radius: 17
                        color: applicationDelegate.current ? DsTheme.ink : DsTheme.surface2

                        DsAppIcon {
                            anchors.centerIn: parent
                            icon: applicationDelegate.modelData.icon || ""
                            fallback: applicationDelegate.modelData.name || "A"
                            ink: applicationDelegate.current ? DsTheme.surface : DsTheme.ink
                        }
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 54
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: applicationDelegate.modelData.name
                            color: DsTheme.ink
                            font.pixelSize: DsTheme.textBody
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: applicationDelegate.modelData.generic_name
                                  || applicationDelegate.modelData.comment || "Application"
                            color: DsTheme.inkDim
                            font.pixelSize: DsTheme.textSmall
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
                textFormat: Text.PlainText
                y: 150
                width: parent.width
                visible: root.mrxIpc.applications.length === 0
                text: root.mrxIpc.connected ? "No matching applications" : "Waiting for MRX WM"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                horizontalAlignment: Text.AlignHCenter
            }
            Text {
                x: 12
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 10
                text: "UP DOWN  ·  ENTER  ·  ESC"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.4
            }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: surface.radius
            color: DsTheme.surface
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
