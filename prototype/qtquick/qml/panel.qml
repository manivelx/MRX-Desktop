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
    property var store: null
    property var tools: null
    width: panelWidth
    height: 42

    readonly property color islandColor: compositingAvailable
        ? Qt.rgba(DsTheme.surface.r, DsTheme.surface.g, DsTheme.surface.b, 0.93)
        : DsTheme.surface

    // Workspaces are shown with kanji numerals, as in the reference.
    // Bar options live in the shell preferences; everything is on by default.
    function barOn(key) { return store ? store.prefs["bar_" + key] !== false : true }
    function numeral(name) {
        if (store && store.prefs["bar_kanji"] === false) return name
        const kanji = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        const n = parseInt(name)
        return n >= 1 && n <= 10 ? kanji[n - 1] : name
    }
    // Workspace chips: the current one and every one with windows. Rebuilt only
    // when something visible changed, so the delegates are not recreated on every
    // snapshot (that flickered and cost frames).
    property var wsModel: []
    property string wsSignature: ""
    function rebuildWorkspaces() {
        if (mrxIpc.sequence <= 0)
            return
        const all = mrxIpc.workspacesForMonitor(monitorName)
        const windows = mrxIpc.windows
        const iconMode = barOn("wsicons")
        const list = []
        for (const ws of all) {
            const classes = []
            for (const w of windows) {
                const cls = String(w.class || "")
                if (w.workspace !== ws.id || w.monitor !== monitorName || cls.indexOf("mrx-qtquick-probe") >= 0)
                    continue
                const icon = tools ? tools.iconForClass(cls) : cls.toLowerCase()
                if (classes.indexOf(icon) < 0 && classes.length < 3)
                    classes.push(icon)
            }
            if (!iconMode || ws.active || classes.length > 0)
                list.push({ id: ws.id, name: ws.name, active: ws.active, windows: ws.windows, icons: classes })
        }
        const signature = JSON.stringify(list) + iconMode
        if (signature !== wsSignature) {
            wsSignature = signature
            wsModel = list
        }
    }
    Connections {
        target: root.mrxIpc
        function onSnapshotChanged() { root.rebuildWorkspaces() }
    }
    Connections {
        target: root.store
        ignoreUnknownSignals: true
        function onChanged() { root.rebuildWorkspaces() }
    }
    Component.onCompleted: rebuildWorkspaces()
    readonly property var sys: mrxIpc.system
    // GPU and disk readings are not part of the IPC status; sample them here.
    Timer {
        interval: 4000
        running: root.tools !== null && (root.barOn("gpu") || root.barOn("disk"))
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tools.refreshMetrics()
    }
    // Links made outside the panels (a phone, AirPods) show up within a few seconds.
    Timer {
        interval: 3000
        running: root.tools !== null
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tools.refreshLinks()
    }

    // One reading in the status island. Clicking opens the matching control
    // centre page; resting the pointer on it shows a hover card with a graph.
    component Stat: Item {
        id: stat
        property string icon: ""
        property string value: ""
        property bool alert: false
        property string target: ""
        property int tab: -1
        implicitWidth: inner.width
        width: implicitWidth
        height: 24
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined

        Row {
            id: inner
            spacing: 4
            anchors.verticalCenter: parent.verticalCenter
            DsIcon {
                anchors.verticalCenter: parent.verticalCenter
                size: 11
                name: stat.icon
                color: stat.alert ? DsTheme.accent : (area.containsMouse ? DsTheme.ink : DsTheme.inkDim)
            }
            Text {
                visible: stat.value !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: stat.value
                color: stat.alert ? DsTheme.accent : DsTheme.ink
                font.family: DsTheme.monoFamily
                font.pixelSize: 10
            }
        }
        Timer {
            id: showCard
            interval: 280
            onTriggered: root.popupController.showHover(stat.target, root.monitorName)
        }
        Timer {
            id: hideCard
            interval: 220
            onTriggered: root.popupController.hideHover()
        }
        // Scrolling over the speaker changes the volume in steps of 5.
        WheelHandler {
            enabled: stat.target === "volume"
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const current = root.sys.volume_percent
                if (current === undefined || current === null) return
                const next = Math.max(0, Math.min(100, Math.round(current / 5) * 5 + (event.angleDelta.y > 0 ? 5 : -5)))
                root.mrxIpc.control("volume", next)
            }
        }
        MouseArea {
            id: area
            anchors.fill: parent
            anchors.margins: -4
            acceptedButtons: Qt.LeftButton
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: { hideCard.stop(); showCard.restart() }
            onExited: { showCard.stop(); hideCard.restart() }
            onClicked: {
                showCard.stop()
                root.popupController.hideHover()
                root.popupController.showRequested(
                    stat.tab >= 0 ? "control:" + stat.tab : stat.target, root.monitorName)
            }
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
        width: workspaces.width + 16 + (pins.width > 0 ? pins.width + 9 : 0)

        // Pinned apps, as at the left of the reference bar. Click launches,
        // right click unpins; pin from the launcher with a right click.
        Row {
            id: pins
            x: 8
            height: parent.height
            spacing: 2
            Repeater {
                model: root.store ? (root.store.prefs.pinned_apps || []) : []
                delegate: Item {
                    id: pin
                    required property var modelData
                    width: 26
                    height: pins.height
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name
                    DsAppIcon {
                        anchors.centerIn: parent
                        width: 18
                        height: 18
                        icon: pin.modelData.icon || ""
                        fallback: pin.modelData.name || "?"
                        scale: pinArea.containsMouse ? 1.18 : 1
                        Behavior on scale { NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutBack } }
                    }
                    MouseArea {
                        id: pinArea
                        objectName: "mrxPinnedApp"
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton)
                                root.store.togglePin(pin.modelData.id, "", "")
                            else
                                root.mrxIpc.launchApplication(pin.modelData.id)
                        }
                    }
                }
            }
        }
        Rectangle { // thin divider between the pins and the workspaces
            visible: pins.width > 0
            x: pins.x + pins.width + 3
            y: 9
            width: 1
            height: parent.height - 18
            color: DsTheme.outline
        }

        // One underline that slides; it lives outside the delegates, which are
        // recreated on every snapshot.
        Rectangle {
            id: underline
            property int activeIndex: -1
            readonly property Item target: chips.count > 0 && activeIndex >= 0
                                           ? chips.itemAt(activeIndex) : null
            function refresh() {
                activeIndex = root.wsModel.findIndex(entry => entry.active)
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
                target: root
                function onWsModelChanged() { underline.refresh() }
            }
        }

        Row {
            id: workspaces
            x: 8 + (pins.width > 0 ? pins.width + 9 : 0)
            height: parent.height
            spacing: 2

            Repeater {
                id: chips
                model: root.wsModel
                delegate: Item {
                    id: chip
                    required property var modelData
                    readonly property bool iconMode: root.barOn("wsicons")
                    width: iconMode ? Math.max(24, chip.modelData.icons.length * 18 + 8)
                                    : Math.max(24, chipLabel.implicitWidth + 10)
                    height: workspaces.height
                    Accessible.role: Accessible.Button
                    Accessible.name: "Workspace " + modelData.name

                    // The apps open on the workspace, as in the reference; an empty
                    // workspace shows nothing but the underline when it is current.
                    Row {
                        anchors.centerIn: parent
                        spacing: 4
                        visible: chip.iconMode
                        Repeater {
                            model: chip.modelData.icons
                            delegate: DsAppIcon {
                                required property string modelData
                                width: 14
                                height: 14
                                icon: modelData
                                fallback: modelData
                                opacity: chip.modelData.active ? 1 : 0.62
                            }
                        }
                    }
                    Text {
                        id: chipLabel
                        anchors.centerIn: parent
                        visible: !chip.iconMode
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

    // The red control-centre button beside the clock, as in the reference.
    Island {
        id: ccIsland
        x: clockIsland.x + clockIsland.width + 6
        width: 30
        Accessible.role: Accessible.Button
        Accessible.name: "Screenshot"
        // The Essential Key from the reference: a thin outlined pill with a dot near
        // the top. Grey at rest, red on hover or while a capture is pending.
        Rectangle {
            id: keyPill
            anchors.centerIn: parent
            width: 7
            height: 16
            radius: width / 2
            color: shotArea.containsMouse ? Qt.rgba(1, 0.2, 0.2, 0.18) : "transparent"
            border.width: 1.5
            border.color: DsTheme.accent
            Behavior on border.color { ColorAnimation { duration: DsTheme.motionFast } }
            scale: shotArea.pressed ? 1.2 : 1
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 3
                width: 2
                height: 2
                radius: 1
                color: keyPill.border.color
            }
        }
        MouseArea {
            id: shotArea
            objectName: "mrxScreenshotInput"
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            // Left: pick an area. Right: the whole screen.
            onClicked: mouse => root.popupController.takeScreenshot(mouse.button === Qt.LeftButton)
        }
    }

    // Live readings on the right; each hides itself when the backend has no value.
    // Clicking them opens the System Center page (workspaces and layout).
    Island {
        id: statusIsland
        x: root.width - 10 - width
        width: statusRow.width + 24
        Accessible.role: Accessible.Button
        Accessible.name: root.mrxIpc.connected ? "System Center" : "System Center, offline"

        Row {
            id: statusRow
            anchors.centerIn: parent
            spacing: 11
            Stat {
                icon: "wifi"
                target: "wifi"; tab: 2
                value: root.sys.wifi_enabled === true ? "" : root.sys.wifi_enabled === false ? "OFF" : ""
                visible: root.barOn("wifi") && root.sys.wifi_enabled !== undefined
                alert: root.sys.wifi_enabled === false
            }
            Stat {
                icon: "bluetooth"
                target: "bluetooth"; tab: 4
                value: root.sys.bluetooth_enabled === false ? "OFF" : ""
                visible: root.barOn("bluetooth") && root.sys.bluetooth_enabled !== undefined
            }
            Stat {
                icon: "cpu"
                target: "cpu"; tab: 1
                visible: root.barOn("cpu")
                value: root.sys.cpu_percent !== undefined && root.sys.cpu_percent !== null ? root.sys.cpu_percent + "%" : ""
                alert: root.sys.cpu_percent >= 90
            }
            Stat {
                icon: "ram"
                target: "memory"; tab: 1
                visible: root.barOn("memory")
                value: root.sys.memory_percent !== undefined && root.sys.memory_percent !== null ? root.sys.memory_percent + "%" : ""
                alert: root.sys.memory_percent >= 90
            }
            Stat {
                icon: "gpu"
                target: "gpu"; tab: 1
                // VRAM use first (what the NVIDIA tools report as the percentage), then load.
                readonly property int reading: !root.tools ? -1 : root.tools.metrics.vram >= 0 ? root.tools.metrics.vram
                                               : root.tools.metrics.gpu >= 0 ? root.tools.metrics.gpu : -1
                visible: root.barOn("gpu") && reading >= 0
                value: reading >= 0 ? reading + "%" + (root.tools.metrics.gpuTemp > 0 ? " " + root.tools.metrics.gpuTemp + "°" : "") : ""
                alert: reading >= 90
            }
            Stat {
                icon: "disk"
                target: "disk"; tab: 1
                // Storage reads as free space, not a third percentage like CPU and RAM.
                visible: root.barOn("disk") && root.tools && root.tools.metrics.diskFreeGb >= 0
                value: root.tools && root.tools.metrics.diskFreeGb >= 0
                       ? (root.tools.metrics.diskFreeGb >= 1000 ? (root.tools.metrics.diskFreeGb / 1000).toFixed(1) + "T"
                                                                  : root.tools.metrics.diskFreeGb + "G") + " free" : ""
                alert: root.tools && root.tools.metrics.disk >= 95
            }
            Stat {
                icon: root.sys.muted ? "mute" : "speaker"
                target: "volume"; tab: 3
                visible: root.barOn("volume")
                value: root.sys.volume_percent !== undefined && root.sys.volume_percent !== null
                       ? (root.sys.muted ? "MUTE" : root.sys.volume_percent + "%") : ""
                alert: root.sys.muted === true
            }
            Stat {
                icon: "bolt"
                target: "battery"; tab: 0
                visible: root.barOn("battery") && root.sys.battery_percent !== undefined && root.sys.battery_percent !== null
                value: root.sys.battery_percent !== undefined && root.sys.battery_percent !== null ? root.sys.battery_percent + "%" : ""
                alert: root.sys.battery_percent <= 15
            }
            Stat {
                icon: root.mrxIpc.doNotDisturb ? "bell-off" : "bell"
                target: "notifications"
                visible: root.barOn("notifications")
                value: ""
                alert: root.mrxIpc.doNotDisturb
            }
            Rectangle {
                visible: !root.mrxIpc.connected
                width: 7; height: 7; radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: DsTheme.accent
            }
        }
        MouseArea {
            objectName: "mrxSystemInput"
            anchors.fill: parent
            z: -1 // below the readings, which handle their own clicks
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: Qt.PointingHandCursor
            // Left: control centre. Middle: workspaces and layout (System Center).
            onClicked: mouse => {
                if (mouse.button === Qt.MiddleButton)
                    root.popupController.showPopup(root.monitorName)
                else
                    root.popupController.showRequested("control", root.monitorName)
            }
        }
    }
}
