pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Control centre: five tabs (Main, Usage, Net, Sound, BT), a footer of system buttons.
Item {
    id: root
    readonly property bool awake: visible && Window.window !== null && Window.window.visible
    required property var mrxIpc
    required property var store
    required property var tools
    required property var popupController
    required property string monitorName
    property int tab: 0
    property date now: new Date()
    property var cpuHistory: []
    readonly property var info: mrxIpc.system
    readonly property var metrics: tools.metrics
    readonly property var quick: tools.quick
    readonly property var machine: tools.machine
    readonly property string mono: DsTheme.monoFamily
    readonly property real contentWidth: width - 24

    function known(key) { return info[key] !== undefined && info[key] !== null }
    function reset() { tab = 0 }
    function gb(value) { return value === undefined ? "-" : value.toFixed(1) + " GB" }
    function rate(bytes) {
        if (bytes === undefined) return "0 B/S"
        if (bytes > 1048576) return (bytes / 1048576).toFixed(1) + " MB/S"
        if (bytes > 1024) return Math.round(bytes / 1024) + " KB/S"
        return bytes + " B/S"
    }

    Timer {
        interval: 1000
        running: root.awake
        repeat: true
        onTriggered: root.now = new Date()
    }
    Timer {
        interval: 2000
        running: root.awake
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            root.mrxIpc.refreshSystem()
            root.tools.refreshMetrics()
            root.tools.refreshMachine()
            root.tools.refreshLinks()
            const next = root.cpuHistory.slice(-59)
            next.push(root.known("cpu_percent") ? root.info.cpu_percent : 0)
            root.cpuHistory = next
        }
    }
    onVisibleChanged: if (visible) { tools.refreshQuick(); tools.refreshOutputs(); tools.refreshLinks() }

    component Mono: Text {
        color: DsTheme.inkDim
        font.family: root.mono
        font.pixelSize: 9
        font.letterSpacing: 1.1
    }
    component Section: Mono {
        font.pixelSize: 8
        font.letterSpacing: 1.6
        color: DsTheme.inkFaint
    }

    // One tile. `fill` (0..1, or -1 for none) draws a thin track along the bottom edge
    // and lets a drag across the tile set the value.
    component Tile: Rectangle {
        id: tile
        property string icon: ""
        property string title: ""
        property string sub: ""
        property bool on: false
        property bool available: true
        property real fill: -1
        signal clicked()
        signal dragged(real fraction)
        signal released()
        height: 46
        radius: 12
        color: on ? DsTheme.ink : DsTheme.surface2
        opacity: available ? 1 : 0.6
        Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
        Rectangle {
            x: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 28
            height: 28
            radius: 14
            color: tile.on ? DsTheme.surface : DsTheme.surface3
            DsIcon {
                anchors.centerIn: parent
                size: 14
                name: tile.icon
                color: tile.on ? DsTheme.ink : DsTheme.inkDim
            }
        }
        Column {
            x: 44
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 50
            spacing: 1
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: tile.title
                color: tile.on ? DsTheme.surface : DsTheme.ink
                font.pixelSize: 12
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Mono {
                textFormat: Text.PlainText
                width: parent.width
                text: tile.sub
                color: tile.on ? "#555555" : DsTheme.inkFaint
                elide: Text.ElideRight
            }
        }
        Rectangle {
            visible: tile.fill >= 0
            x: 44
            y: parent.height - 7
            width: parent.width - 58
            height: 2
            radius: 1
            color: tile.on ? "#cfcfcf" : DsTheme.surface3
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, tile.fill))
                height: parent.height
                radius: 1
                color: tile.on ? DsTheme.surface : DsTheme.ink
            }
        }
        MouseArea {
            anchors.fill: parent
            enabled: tile.available
            cursorShape: Qt.PointingHandCursor
            property bool dragging: false
            onPressed: mouse => dragging = false
            onPositionChanged: mouse => {
                if (tile.fill < 0 || !pressed) return
                dragging = true
                tile.dragged(Math.max(0, Math.min(1, (mouse.x - 44) / (tile.width - 58))))
            }
            onReleased: { if (dragging) tile.released() }
            onClicked: if (!dragging) tile.clicked()
        }
    }

    component RoundButton: Rectangle {
        id: button
        property string icon: ""
        property bool on: false
        signal clicked()
        width: 30
        height: 30
        radius: 15
        color: on ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
        DsIcon { anchors.centerIn: parent; size: 15; name: button.icon; color: button.on ? DsTheme.surface : DsTheme.ink }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    // A row of dots that fills with a value (0..1).
    component Level: Item {
        id: level
        property real value: 0
        property int dots: 46
        height: 8
        Row {
            anchors.verticalCenter: parent.verticalCenter
            Repeater {
                model: level.dots
                Item {
                    required property int index
                    width: level.width / level.dots
                    height: 8
                    Rectangle {
                        anchors.centerIn: parent
                        width: 2
                        height: 2
                        radius: 1
                        color: parent.index < Math.round(level.value * level.dots) ? DsTheme.ink : DsTheme.inkFaint
                    }
                }
            }
        }
    }

    // A history graph: one dot column per sample.
    component Spark: Canvas {
        id: spark
        property var samples: []
        onSamplesChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const n = 60
            const step = width / n
            for (let i = 0; i < n; ++i) {
                const index = spark.samples.length - n + i
                const v = index >= 0 ? spark.samples[index] : 0
                const h = Math.max(1, v / 100 * (height - 4))
                ctx.fillStyle = index >= 0 ? Qt.alpha(DsTheme.ink, 0.9) : Qt.alpha(DsTheme.ink, 0.2)
                ctx.fillRect(i * step + 1, height - h - 1, Math.max(1, step - 2), h)
            }
        }
    }

    component Card: Rectangle {
        radius: 14
        color: DsTheme.surface2
    }

    // Status text for a connect attempt on this kind of radio, else the fallback.
    function connectLabel(kind, fallback) {
        const c = tools.connection || ({})
        if (c.kind !== kind)
            return fallback
        return c.state === "connecting" ? "CONNECTING"
             : c.state === "connected" ? "CONNECTED"
             : c.state === "failed" ? "FAILED"
             : c.state === "password" ? "PASSWORD" : fallback
    }

    // The panel is only as tall as the page it shows (header + page + footer);
    // the radar pages keep a fixed, roomy height.
    // One height for every tab, so switching tabs never resizes the window. The
    // usage page scrolls when it is longer than the main page.
    readonly property int pageTop: 104
    // The paired phone (through KDE Connect, the same daemon MRX Connect uses).
    property var phone: ({})
    readonly property bool hasPhone: phone.name !== undefined && phone.name !== ""
    readonly property int pageHeight: 384
    function readPhone() { tools.helperTextAsync("control-phone", "mrx-phone", ["state"]) }
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onHelperTextReady(tag, text) {
            if (tag !== "control-phone") return
            try { root.phone = JSON.parse(text || "{}") } catch (e) { root.phone = ({}) }
        }
    }
    Timer {
        interval: 6000
        repeat: true
        running: root.awake
        triggeredOnStart: true
        onTriggered: { root.tools.helper("mrx-phone", ["refresh"]); root.readPhone() }
    }
    readonly property int desiredHeight: pageTop + pageHeight + 8 + 40 + 12

    // Header: the time (no seconds) and the date.
    DsDotText {
        id: clockDots
        x: 16
        y: 16
        pitch: 3
        text: Qt.formatTime(root.now, "HH:mm")
    }
    Column {
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: clockDots.verticalCenter
        spacing: 2
        Text { anchors.right: parent.right; text: Qt.formatDate(root.now, "dddd d MMMM"); color: DsTheme.ink; font.pixelSize: 11 }
        Mono { anchors.right: parent.right; text: "CALENDAR" }
    }

    // Tabs.
    Row {
        id: tabs
        x: 12
        y: 52
        width: parent.width - 24
        Repeater {
            model: [
                { name: "Main", icon: "panel" }, { name: "Usage", icon: "chart" },
                { name: "Net", icon: "wifi" }, { name: "Sound", icon: "speaker" },
                { name: "BT", icon: "bluetooth" }
            ]
            delegate: Item {
                id: tabItem
                required property var modelData
                required property int index
                readonly property bool current: root.tab === index
                width: tabs.width / 5
                height: 48
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 11
                    color: tabItem.current ? DsTheme.surface2 : "transparent"
                }
                Column {
                    anchors.centerIn: parent
                    spacing: 4
                    DsIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: 16
                        name: tabItem.modelData.icon
                        color: tabItem.current ? DsTheme.accent : DsTheme.inkDim
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: tabItem.modelData.name
                        color: tabItem.current ? DsTheme.ink : DsTheme.inkDim
                        font.pixelSize: 9
                    }
                }
                Rectangle {
                    visible: tabItem.current
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 2
                    width: 14
                    height: 2
                    radius: 1
                    color: DsTheme.accent
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.tab = tabItem.index
                }
            }
        }
    }

    // ---------------------------------------------------------------- MAIN
    Column {
        id: mainPage
        visible: root.tab === 0
        x: 12
        y: root.pageTop
        width: root.contentWidth
        spacing: 8
        readonly property real cell: (width - 16) / 3

        Grid {
            id: tileGrid
            columns: 3
            spacing: 8
            Tile {
                width: mainPage.cell
                icon: "wifi"
                title: "Wi-Fi"
                sub: root.known("wifi_enabled")
                     ? (root.info.wifi_enabled ? (root.quick.ssid ? String(root.quick.ssid).toUpperCase() : "NOT CONNECTED") : "OFF")
                     : "UNAVAILABLE"
                on: root.info.wifi_enabled === true && !!root.quick.ssid
                available: root.known("wifi_enabled") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("wifi", root.info.wifi_enabled ? 0 : 1)
            }
            Tile {
                width: mainPage.cell
                icon: root.info.bluetooth_enabled === false ? "bluetooth-off"
                    : (root.tools && root.tools.bluetoothConnected !== "" ? "bluetooth-connected" : "bluetooth")
                title: "Bluetooth"
                sub: root.known("bluetooth_enabled") ? (root.info.bluetooth_enabled ? "ON" : "OFF") : "UNAVAILABLE"
                on: root.info.bluetooth_enabled === true
                available: root.known("bluetooth_enabled") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("bluetooth", root.info.bluetooth_enabled ? 0 : 1)
            }
            // Drag across a slider tile to change the level; click toggles mute.
            Tile {
                id: soundTile
                width: mainPage.cell
                property real pending: -1
                icon: root.info.muted ? "mute" : "speaker"
                title: "Sound"
                sub: root.info.muted ? "MUTED" : (root.known("volume_percent") ? Math.round(fill * 100) + "%" : "UNAVAILABLE")
                fill: pending >= 0 ? pending : (root.known("volume_percent") ? root.info.volume_percent / 100 : -1)
                on: root.info.muted === false
                available: root.known("volume_percent") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("toggle_mute")
                onDragged: fraction => pending = fraction
                onReleased: { root.mrxIpc.control("volume", Math.round(pending * 20) * 5); pending = -1 }
            }
            Tile {
                id: lightTile
                width: mainPage.cell
                property real pending: -1
                icon: "sun"
                title: "Light"
                sub: root.known("brightness_percent") ? Math.round(fill * 100) + "%" : "NO BACKLIGHT"
                fill: pending >= 0 ? pending : (root.known("brightness_percent") ? root.info.brightness_percent / 100 : -1)
                on: root.known("brightness_percent")
                available: root.known("brightness_percent") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("brightness", root.info.brightness_percent < 50 ? 100 : 30)
                onDragged: fraction => pending = Math.max(0.05, fraction)
                onReleased: { root.mrxIpc.control("brightness", Math.max(1, Math.round(pending * 20) * 5)); pending = -1 }
            }
            Tile {
                width: mainPage.cell
                icon: root.mrxIpc.doNotDisturb ? "bell-off" : "bell"
                title: "Notify"
                sub: root.mrxIpc.doNotDisturb ? "SILENCED" : "ON"
                on: !root.mrxIpc.doNotDisturb
                onClicked: root.mrxIpc.doNotDisturb = !root.mrxIpc.doNotDisturb
            }
            Tile {
                width: mainPage.cell
                icon: "record"
                title: "Recording"
                sub: root.quick.recording ? "STOP" : (root.quick.hasRecorder ? "SCREEN" : "NO FFMPEG")
                on: root.quick.recording === true
                available: root.quick.hasRecorder === true
                onClicked: root.tools.toggleRecording()
            }
            Tile {
                width: mainPage.cell
                icon: "moon"
                title: "Night light"
                sub: !root.quick.hasNightLight ? "NOT INSTALLED" : root.quick.nightlight ? "WARM · 3500K" : "OFF"
                on: root.quick.nightlight === true
                available: root.quick.hasNightLight === true
                onClicked: root.tools.toggleNightLight()
            }
            Tile {
                width: mainPage.cell
                icon: "panel"
                title: "Dock"
                sub: root.store.dockDisabled ? "OFF" : "ON"
                on: !root.store.dockDisabled
                onClicked: root.store.dockDisabled = !root.store.dockDisabled
            }
            Tile {
                width: mainPage.cell
                icon: root.tools.update.state === "available" ? "update" : "check"
                title: "Updates"
                sub: root.tools.update.checking ? "CHECKING..."
                     : root.tools.update.state === "error" ? "CHECK FAILED"
                     : root.tools.update.state === "available" ? root.tools.update.behind + " NEW"
                     : root.tools.update.state === "current" ? "UP TO DATE" : "NOT CHECKED"
                on: root.tools.update.state === "available"
                onClicked: root.tools.update.state === "available" ? root.tools.applyUpdate() : root.tools.checkUpdates()
            }
        }

        // Media: the compact player card of the original (the right rail has its own, larger one).
        DsMediaRow {
            id: mediaRow
            width: parent.width
            // The player takes what the tiles and the compact usage card leave.
            wantedHeight: Math.max(80, root.pageHeight - tileGrid.height - 16 - liveCard.height - 56)
            mpris: root.tools ? root.tools.mpris : null
            audio: root.tools ? root.tools.audio : null
        }

        // Live usage: four readings side by side, each with its own bar. Fixed-width
        // monospace values, so a changing number never moves its neighbours.
        Row {
            id: liveCard
            width: parent.width
            height: 64
            spacing: 6
            Repeater {
                model: [
                    { label: "CPU", value: root.info.cpu_percent, unit: "%", sub: root.metrics.cpuTemp > 0 ? root.metrics.cpuTemp + "°" : "", ratio: root.info.cpu_percent / 100 },
                    { label: "RAM", value: root.metrics.ram, unit: "%", sub: "", ratio: root.metrics.ram / 100 },
                    { label: "DISK", value: root.metrics.disk, unit: "%", sub: "", ratio: root.metrics.disk / 100 },
                    // The old NVIDIA driver reports no load, so the GPU shows its temperature only.
                    { label: "GPU", value: root.metrics.gpuTemp, unit: "°", sub: "", ratio: root.metrics.gpuTemp / 100 }
                ]
                delegate: Rectangle {
                    id: cell
                    required property var modelData
                    readonly property bool known: modelData.value !== undefined && modelData.value !== null && modelData.value > 0
                    width: (liveCard.width - 3 * liveCard.spacing) / 4
                    height: liveCard.height
                    radius: 12
                    color: DsTheme.surface2
                    border.width: 1
                    border.color: DsTheme.outline
                    Text {
                        textFormat: Text.PlainText
                        x: 12; y: 9
                        text: cell.modelData.label
                        color: DsTheme.inkFaint
                        font.family: root.mono
                        font.pixelSize: 8
                        font.letterSpacing: 1.4
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        y: 8
                        visible: cell.modelData.sub.length > 0
                        text: cell.modelData.sub
                        color: DsTheme.inkDim
                        font.family: root.mono
                        font.pixelSize: 8
                    }
                    Text {
                        textFormat: Text.PlainText
                        x: 12; y: 22
                        width: parent.width - 24
                        text: cell.known ? Math.round(cell.modelData.value) + cell.modelData.unit : "-"
                        color: DsTheme.ink
                        font.family: root.mono
                        font.pixelSize: 17
                        font.weight: Font.DemiBold
                    }
                    Rectangle {
                        x: 12; y: parent.height - 13
                        width: parent.width - 24; height: 3; radius: 1.5
                        color: DsTheme.outline
                        Rectangle {
                            height: parent.height; radius: parent.radius
                            width: parent.width * Math.max(0, Math.min(1, cell.known ? cell.modelData.ratio : 0))
                            color: cell.modelData.ratio > 0.85 ? DsTheme.accent : DsTheme.ink
                            Behavior on width { NumberAnimation { duration: DsTheme.motionSlow; easing.type: Easing.OutCubic } }
                        }
                    }
                }
            }
        }

        // MRX Connect, as in the original: one row under the usage readings with the phone's name,
        // battery and the quick actions. Always the same size; without a phone it says so.
        Rectangle {
            id: phoneRow
            width: parent.width
            height: 48
            radius: 14
            color: DsTheme.surface2
            border.width: 1
            border.color: DsTheme.outline
            DsIcon { x: 14; anchors.verticalCenter: parent.verticalCenter; size: 15; name: "phone"; color: root.hasPhone ? DsTheme.ink : DsTheme.inkFaint }
            Text {
                textFormat: Text.PlainText
                x: 38
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 38 - (root.hasPhone ? 160 : 84)
                text: root.hasPhone
                      ? root.phone.name + (root.phone.battery >= 0 ? "  \u00b7  " + root.phone.battery + " %" + (root.phone.charging === true ? "  \u26a1" : "") : "")
                      : "No device connected"
                color: root.hasPhone ? DsTheme.ink : DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            MouseArea {
                x: 0; y: 0
                width: parent.width - (root.hasPhone ? 160 : 84)
                height: parent.height
                cursorShape: Qt.PointingHandCursor
                onClicked: root.tools.helper("mrx-phone", ["open"])
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                DsChip { visible: root.hasPhone; width: 76; height: 30; label: "Clipboard"; onClicked: root.tools.helper("mrx-phone", ["clipboard"]) }
                DsChip { visible: root.hasPhone; width: 56; height: 30; label: "Ring"; onClicked: root.tools.helper("mrx-phone", ["ring"]) }
                DsChip { visible: !root.hasPhone; width: 70; height: 30; label: "Open"; selected: true; onClicked: root.tools.helper("mrx-phone", ["open"]) }
            }
        }
    }

    // --------------------------------------------------------------- USAGE
    Flickable {
        id: usageScroll
        visible: root.tab === 1
        x: 0
        y: root.pageTop
        width: root.width
        height: root.pageHeight
        contentWidth: width
        contentHeight: usagePage.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
    Column {
        id: usagePage
        x: 12
        y: 0
        width: root.contentWidth
        spacing: 6
        Section { text: "PROCESSOR" }
        Card {
            width: parent.width
            height: 94
            Mono { x: 14; y: 10; text: "CPU" }
            Text {
                textFormat: Text.PlainText
                anchors.right: parent.right
                anchors.rightMargin: 14
                y: 8
                text: (root.known("cpu_percent") ? root.info.cpu_percent : 0) + "%"
                color: DsTheme.ink
                font.family: root.mono
                font.pixelSize: 11
            }
            Spark { x: 14; y: 28; width: parent.width - 28; height: 34; samples: root.cpuHistory }
            Text {
                textFormat: Text.PlainText
                x: 14
                y: 70
                width: parent.width - 28
                text: root.machine.cpuModel || ""
                color: DsTheme.inkDim
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }
        Section { text: "MEMORY" }
        Card {
            width: parent.width
            height: 62
            Column {
                x: 14
                y: 10
                width: parent.width - 28
                spacing: 4
                Item {
                    width: parent.width; height: 18
                    Mono { y: 3; text: "RAM" }
                    Level { x: 44; width: parent.width - 44 - 40; anchors.verticalCenter: parent.verticalCenter; value: (root.metrics.ram >= 0 ? root.metrics.ram : 0) / 100 }
                    Text { anchors.right: parent.right; text: root.metrics.ram >= 0 ? root.metrics.ram + "%" : "-"; color: DsTheme.ink; font.family: root.mono; font.pixelSize: 10 }
                }
                Text {
                    textFormat: Text.PlainText
                    text: root.gb(root.machine.ramUsed) + " used · " + root.gb(root.machine.ramTotal - root.machine.ramUsed) + " free · " + root.gb(root.machine.ramTotal)
                    color: DsTheme.inkDim; font.pixelSize: 10
                }
            }
        }
        Section { text: "GRAPHICS" }
        Card {
            width: parent.width
            height: 40
            Mono { x: 14; anchors.verticalCenter: parent.verticalCenter; text: "GPU TEMPERATURE" }
            Text {
                textFormat: Text.PlainText
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                text: root.metrics.gpuTemp > 0 ? root.metrics.gpuTemp + "°C" : "-"
                color: DsTheme.ink; font.family: root.mono; font.pixelSize: 11
            }
        }
        Section { text: "STORAGE (SSD)" }
        Card {
            width: parent.width
            height: 52
            Item {
                x: 14; y: 8; width: parent.width - 28; height: 18
                Mono { y: 3; text: "DISK" }
                Level {
                    x: 44; width: parent.width - 44 - 40; anchors.verticalCenter: parent.verticalCenter
                    value: root.machine.diskTotal > 0 ? root.machine.diskUsed / root.machine.diskTotal : 0
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    text: root.machine.diskTotal > 0 ? Math.round(100 * root.machine.diskUsed / root.machine.diskTotal) + "%" : "-"
                    color: DsTheme.ink; font.family: root.mono; font.pixelSize: 10
                }
            }
            Text {
                textFormat: Text.PlainText
                x: 14; y: 32
                text: root.gb(root.machine.diskUsed) + " used · " + root.gb(root.machine.diskTotal - root.machine.diskUsed) + " free · " + root.gb(root.machine.diskTotal)
                color: DsTheme.inkDim; font.pixelSize: 10
            }
        }
        Section { text: "MACHINE" }
        Card {
            width: parent.width
            height: 66
            Column {
                x: 14; y: 10; spacing: 3
                Text { text: root.machine.os || "Linux"; color: DsTheme.ink; font.pixelSize: 12; font.weight: Font.Medium }
                Text { text: "Kernel " + (root.machine.kernel || "-"); color: DsTheme.inkDim; font.pixelSize: 10 }
                Text { text: "Up " + (root.machine.uptime || "-"); color: DsTheme.inkDim; font.pixelSize: 10 }
            }
        }
    }
    }

    // ----------------------------------------------------------------- NET
    Item {
        id: netPage
        visible: root.tab === 2
        x: 12
        y: root.pageTop
        width: root.contentWidth
        height: 400
        onVisibleChanged: if (visible && root.info.wifi_enabled !== false) root.tools.scan("wifi")
        Row {
            width: parent.width
            height: 28
            Item {
                width: parent.width - 50
                height: 28
                DsIcon { size: 14; anchors.verticalCenter: parent.verticalCenter; name: "wifi"; color: DsTheme.ink }
                Text { x: 22; anchors.verticalCenter: parent.verticalCenter; text: "Wi-Fi"; color: DsTheme.ink; font.pixelSize: 15; font.weight: Font.Medium }
            }
            DsToggle {
                anchors.verticalCenter: parent.verticalCenter
                label: "Wi-Fi"
                enabled: root.known("wifi_enabled") && root.mrxIpc.connected
                checked: root.info.wifi_enabled === true
                onToggled: requested => root.mrxIpc.control("wifi", requested ? 1 : 0)
            }
        }
        Mono {
            textFormat: Text.PlainText
            y: 32
            text: root.info.wifi_enabled === false ? "OFF" : (root.quick.ssid ? String(root.quick.ssid).toUpperCase() : "NOT CONNECTED")
        }
        Mono { x: parent.width / 2 - width / 2; y: 52; text: "↑ " + root.rate(root.machine.up) }
        DsRadar {
            x: (parent.width - width) / 2
            y: 66
            width: 300
            height: 290
            kind: "wifi"
            upRate: root.machine.up || 0
            downRate: root.machine.down || 0
            centerIcon: "wifi"
            running: root.awake && netPage.visible && root.info.wifi_enabled !== false
            dim: root.info.wifi_enabled === false
            joined: !!root.quick.ssid && root.info.wifi_enabled !== false
            title: root.info.wifi_enabled === false ? "OFF"
                   : root.connectLabel("wifi", root.quick.ssid ? "CONNECTED" : (root.tools.wifiScanning ? "LOOKING" : "NONE"))
            subtitle: ""
            // The joined network is drawn like a joined Bluetooth device: a red dot with its
            // name outside the disc and the signal under it.
            blips: netPage.visible && root.info.wifi_enabled !== false
                   ? root.tools.wifiNearby.map(b => b.connected && b.strength >= 0 ? Object.assign({}, b, { detail: b.strength + "%" }) : b) : []
            onPicked: blip => root.tools.joinNetwork(blip.name)
            onCenterClicked: root.mrxIpc.control("wifi", root.info.wifi_enabled === false ? 1 : 0)
        }
        Mono { x: parent.width / 2 - width / 2; y: 360; text: "↓ " + root.rate(root.machine.down) }
        Mono {
            x: parent.width / 2 - width / 2
            y: 380
            font.pixelSize: 7
            text: "CLICK A DOT TO JOIN · REFRESH TO SCAN AGAIN"
            color: DsTheme.inkFaint
        }
        RoundButton {
            x: parent.width - width
            y: 62
            icon: "refresh"
            onClicked: root.tools.scan("wifi")
        }
    }

    // --------------------------------------------------------------- SOUND
    Column {
        id: soundPage
        visible: root.tab === 3
        x: 16
        y: root.pageTop
        width: parent.width - 32
        spacing: 8
        Row {
            spacing: 8
            DsIcon { size: 14; y: 3; name: "speaker"; color: DsTheme.ink }
            Text { text: "Sound"; color: DsTheme.ink; font.pixelSize: 15; font.weight: Font.Medium }
        }
        DsDotSlider {
            width: parent.width
            dots: 44
            label: "Volume"
            enabled: root.known("volume_percent") && root.mrxIpc.connected
            value: root.known("volume_percent") ? root.info.volume_percent / 100 : 0
            onMoved: requested => root.mrxIpc.control("volume", Math.round(requested * 20) * 5)
        }
        Mono { text: root.known("volume_percent") ? (root.info.muted ? "MUTED" : root.info.volume_percent + "%") : "UNAVAILABLE" }
        Section { topPadding: 6; text: "OUTPUT" }
        Repeater {
            model: root.tools.outputs
            delegate: Rectangle {
                id: device
                required property var modelData
                width: parent.width
                height: 34
                radius: 10
                color: modelData.current ? DsTheme.surface3 : DsTheme.surface2
                Text {
                    textFormat: Text.PlainText
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 60
                    text: device.modelData.name
                    color: DsTheme.ink
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
                Mono {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    visible: device.modelData.current
                    text: "ON"
                    color: DsTheme.accent
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.tools.setOutput(device.modelData.id)
                }
            }
        }
        Mono { visible: root.tools.outputs.length === 0; text: "NO OUTPUT DEVICES FOUND" }
        Section { topPadding: 6; text: "DISPLAY" }
        DsDotSlider {
            width: parent.width
            dots: 44
            label: "Brightness"
            enabled: root.known("brightness_percent") && root.mrxIpc.connected
            value: root.known("brightness_percent") ? root.info.brightness_percent / 100 : 0
            onMoved: requested => root.mrxIpc.control("brightness", Math.max(1, Math.round(requested * 20) * 5))
        }
        Mono { text: root.known("brightness_percent") ? "BRIGHTNESS " + root.info.brightness_percent + "%" : "NO BACKLIGHT · USE FN KEYS OR NIGHT LIGHT" }
        Section { topPadding: 6; text: "APPS" }
        Text { text: "Per-app volume comes later."; color: DsTheme.inkFaint; font.pixelSize: 11 }
    }

    // ------------------------------------------------------------------ BT
    Item {
        id: btPage
        visible: root.tab === 4
        x: 12
        y: root.pageTop
        width: root.contentWidth
        height: 400
        onVisibleChanged: if (visible && root.info.bluetooth_enabled === true) root.tools.scan("bluetooth", true)
        Row {
            width: parent.width
            height: 28
            Item {
                width: parent.width - 50
                height: 28
                DsIcon { size: 14; anchors.verticalCenter: parent.verticalCenter; name: "bluetooth"; color: DsTheme.ink }
                Text { x: 22; anchors.verticalCenter: parent.verticalCenter; text: "Bluetooth"; color: DsTheme.ink; font.pixelSize: 15; font.weight: Font.Medium }
            }
            DsToggle {
                anchors.verticalCenter: parent.verticalCenter
                label: "Bluetooth"
                enabled: root.known("bluetooth_enabled") && root.mrxIpc.connected
                checked: root.info.bluetooth_enabled === true
                onToggled: requested => root.mrxIpc.control("bluetooth", requested ? 1 : 0)
            }
        }
        Mono { y: 32; text: root.info.bluetooth_enabled === true ? "ON" : "OFF" }
        DsRadar {
            x: (parent.width - width) / 2
            y: 60
            width: 300
            height: 290
            kind: "bluetooth"
            // The same connected symbol as the top bar and the tile: dots either side once a device is joined.
            centerIcon: joined ? "bluetooth-connected" : "bluetooth"
            readonly property var joinedDevice: root.tools.bluetoothDevices.length > 0 ? root.tools.bluetoothDevices[0] : null
            joined: joinedDevice !== null && root.info.bluetooth_enabled === true
            subtitle: ""
            running: root.awake && btPage.visible && root.info.bluetooth_enabled === true
            dim: root.info.bluetooth_enabled !== true
            title: root.info.bluetooth_enabled === true ? root.connectLabel("bluetooth", joinedDevice ? "CONNECTED" : (root.tools.bluetoothScanning ? "LOOKING" : "")) : "OFF"
            blips: btPage.visible && root.info.bluetooth_enabled === true
                   ? root.tools.bluetoothNearby.map(b => {
                         const d = b.connected ? root.tools.bluetoothDevices.find(x => x.name === b.name) : null
                         return d && d.battery >= 0 ? Object.assign({}, b, { detail: d.battery + "%" }) : b
                     }) : []
            onPicked: blip => root.tools.connectBluetooth(blip.address || "", blip.name, blip.connected === true)
            onCenterClicked: root.mrxIpc.control("bluetooth", root.info.bluetooth_enabled === true ? 0 : 1)
        }
        RoundButton {
            x: parent.width - width
            y: 58
            icon: "refresh"
            visible: root.info.bluetooth_enabled === true
            onClicked: root.tools.scan("bluetooth")
        }
    }


    // Password prompt for a secured Wi-Fi network that is not saved yet.
    Rectangle {
        id: passwordCard
        readonly property var conn: root.tools.connection || ({})
        visible: root.tab === 2 && conn.kind === "wifi" && conn.state === "password"
        anchors.horizontalCenter: parent.horizontalCenter
        y: 190
        width: parent.width - 48
        height: 132
        radius: 18
        color: DsTheme.surface2
        border.width: 1
        border.color: DsTheme.outline
        onVisibleChanged: if (visible) { passwordInput.text = ""; passwordInput.forceActiveFocus() }
        Mono { x: 16; y: 14; text: "PASSWORD FOR " + String(passwordCard.conn.name || "").toUpperCase() }
        Rectangle {
            x: 16
            y: 40
            width: parent.width - 32
            height: 36
            radius: 18
            color: DsTheme.surface
            border.width: 1
            border.color: passwordInput.activeFocus ? DsTheme.ink : DsTheme.outline
            TextInput {
                id: passwordInput
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                verticalAlignment: TextInput.AlignVCenter
                echoMode: TextInput.Password
                color: DsTheme.ink
                font.pixelSize: 13
                clip: true
                onAccepted: if (text.length > 0) root.tools.joinNetwork(String(passwordCard.conn.name), text)
            }
        }
        Row {
            x: 16
            y: 88
            spacing: 8
            DsChip {
                width: 120
                height: 30
                label: "CONNECT"
                selected: true
                onClicked: if (passwordInput.text.length > 0) root.tools.joinNetwork(String(passwordCard.conn.name), passwordInput.text)
            }
            DsChip {
                width: 90
                height: 30
                label: "CANCEL"
                onClicked: root.tools.clearConnection()
            }
        }
    }

    // -------------------------------------------------------------- footer
    Rectangle {
        x: 12
        y: parent.height - 52
        width: parent.width - 24
        height: 40
        radius: 14
        color: DsTheme.surface2
        DsIcon { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 14; name: "cup"; color: DsTheme.inkDim }
        Mono { x: 34; anchors.verticalCenter: parent.verticalCenter; text: "CAFFEINE" }
        DsToggle {
            x: 112
            anchors.verticalCenter: parent.verticalCenter
            label: "Caffeine"
            checked: root.quick.caffeine === true
            onToggled: root.tools.toggleCaffeine()
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 5
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            RoundButton { icon: "moon"; on: root.quick.nightlight === true; onClicked: root.tools.toggleNightLight() }
            RoundButton { icon: "gear"; onClicked: root.popupController.showRequested("settings", root.monitorName) }
            RoundButton { icon: "refresh"; onClicked: root.tools.checkUpdates() }
            RoundButton { icon: "lock"; onClicked: root.mrxIpc.lockScreen() }
            RoundButton { icon: "power"; onClicked: root.popupController.showRequested("session", root.monitorName) }
        }
    }
}
