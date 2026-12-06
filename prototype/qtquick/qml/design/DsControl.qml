pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Control centre: quick tiles, media, live usage and the system buttons.
Item {
    id: root
    required property var mrxIpc
    required property var store
    required property var tools
    required property var popupController
    required property string monitorName
    property int tab: 0
    property date now: new Date()
    readonly property var info: mrxIpc.system
    readonly property var metrics: tools.metrics
    readonly property var quick: tools.quick
    readonly property var media: info.media || null
    readonly property string mono: DsTheme.monoFamily

    function known(key) { return info[key] !== undefined && info[key] !== null }
    function reset() { tab = 0 }

    Timer {
        interval: 1000
        running: root.visible
        repeat: true
        onTriggered: root.now = new Date()
    }
    Timer {
        interval: 2500
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: { root.mrxIpc.refreshSystem(); root.tools.refreshMetrics() }
    }
    onVisibleChanged: if (visible) tools.refreshQuick()

    component Mono: Text {
        color: DsTheme.inkDim
        font.family: root.mono
        font.pixelSize: 9
        font.letterSpacing: 1.1
    }

    // A tile in the quick grid. `on` gives the white, active look.
    component Tile: Rectangle {
        id: tile
        property string icon: ""
        property string title: ""
        property string sub: ""
        property bool on: false
        property bool available: true
        signal clicked()
        height: 44
        radius: 13
        color: on ? DsTheme.ink : DsTheme.surface2
        opacity: available ? 1 : 0.45
        Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
        Rectangle {
            id: badge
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
                width: parent.width
                text: tile.title
                color: tile.on ? DsTheme.surface : DsTheme.ink
                font.pixelSize: 12
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Mono {
                width: parent.width
                text: tile.sub
                color: tile.on ? "#555555" : DsTheme.inkFaint
                elide: Text.ElideRight
            }
        }
        MouseArea {
            anchors.fill: parent
            enabled: tile.available
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.clicked()
        }
    }

    // Dotted level bar for usage rows.
    component Level: Item {
        id: level
        property real value: 0      // 0..1
        property int dots: 44
        height: 8
        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0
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

    component RoundButton: Rectangle {
        id: button
        property string icon: ""
        property bool on: false
        signal clicked()
        width: 32
        height: 32
        radius: 16
        color: on ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
        DsIcon { anchors.centerIn: parent; size: 14; name: button.icon; color: button.on ? DsTheme.surface : DsTheme.ink }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    // Header: clock, seconds and the date.
    DsDotText {
        x: 14
        y: 14
        pitch: 3.2
        text: Qt.formatTime(root.now, "HH:mm")
    }
    Text {
        x: 14 + 5 * 3.2 * 5.6
        y: 38
        text: Qt.formatTime(root.now, "ss")
        color: DsTheme.inkDim
        font.family: root.mono
        font.pixelSize: 11
    }
    Column {
        anchors.right: parent.right
        anchors.rightMargin: 14
        y: 16
        spacing: 2
        Text {
            anchors.right: parent.right
            text: Qt.formatDate(root.now, "dddd d MMMM")
            color: DsTheme.ink
            font.pixelSize: 11
        }
        Mono { anchors.right: parent.right; text: "CALENDAR" }
    }

    // Tabs.
    Row {
        id: tabs
        x: 6
        y: 66
        width: parent.width - 12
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
                width: tabs.width / 5
                height: 50
                Column {
                    anchors.centerIn: parent
                    spacing: 5
                    DsIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: 18
                        name: tabItem.modelData.icon
                        color: root.tab === tabItem.index ? DsTheme.ink : DsTheme.inkDim
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: tabItem.modelData.name
                        color: root.tab === tabItem.index ? DsTheme.ink : DsTheme.inkDim
                        font.pixelSize: 9
                    }
                }
                Rectangle {
                    visible: root.tab === tabItem.index
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    width: 16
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

    // MAIN
    Item {
        visible: root.tab === 0
        x: 12
        y: 124
        width: parent.width - 24
        height: 420

        readonly property real cell: (width - 16) / 3

        Grid {
            columns: 3
            spacing: 8
            Tile {
                width: parent.parent.cell
                icon: "wifi"
                title: "Wi-Fi"
                sub: root.known("wifi_enabled")
                     ? (root.info.wifi_enabled ? (root.quick.ssid ? String(root.quick.ssid).toUpperCase() : "ON") : "OFF")
                     : "UNAVAILABLE"
                on: root.info.wifi_enabled === true
                available: root.known("wifi_enabled") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("wifi", root.info.wifi_enabled ? 0 : 1)
            }
            Tile {
                width: parent.parent.cell
                icon: "bluetooth"
                title: "Bluetooth"
                sub: root.known("bluetooth_enabled") ? (root.info.bluetooth_enabled ? "ON" : "OFF") : "UNAVAILABLE"
                on: root.info.bluetooth_enabled === true
                available: root.known("bluetooth_enabled") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control("bluetooth", root.info.bluetooth_enabled ? 0 : 1)
            }
            Tile {
                width: parent.parent.cell
                icon: "cloud"
                title: "WARP"
                sub: !root.quick.hasWarp ? "NOT INSTALLED" : root.quick.warp === "on" ? "ON" : "OFF"
                on: root.quick.warp === "on"
                available: root.quick.hasWarp === true
                onClicked: root.tools.toggleWarp()
            }
            // Mute and brightness as a pair of round buttons.
            Item {
                width: parent.parent.cell
                height: 44
                Tile {
                    width: (parent.width - 8) / 2
                    icon: root.info.muted ? "mute" : "speaker"
                    title: ""
                    on: root.info.muted === true
                    available: root.known("muted") && root.mrxIpc.connected
                    onClicked: root.mrxIpc.control("toggle_mute")
                    Column { visible: false }
                }
                Tile {
                    x: (parent.width + 8) / 2
                    width: (parent.width - 8) / 2
                    icon: "sun"
                    title: ""
                    on: root.known("brightness_percent")
                    available: root.known("brightness_percent") && root.mrxIpc.connected
                    onClicked: {
                        const now = root.info.brightness_percent
                        root.mrxIpc.control("brightness", now < 40 ? 60 : now < 80 ? 100 : 25)
                    }
                }
            }
            Tile {
                width: parent.parent.cell
                icon: root.mrxIpc.doNotDisturb ? "bell-off" : "bell"
                title: "Notify"
                sub: root.mrxIpc.doNotDisturb ? "SILENCED" : "ON"
                on: false
                onClicked: root.mrxIpc.doNotDisturb = !root.mrxIpc.doNotDisturb
            }
            Tile {
                width: parent.parent.cell
                icon: "moon"
                title: "Night light"
                sub: !root.quick.hasNightLight ? "NOT INSTALLED" : root.quick.nightlight ? "WARM · 3500K" : "OFF"
                on: root.quick.nightlight === true
                available: root.quick.hasNightLight === true
                onClicked: root.tools.toggleNightLight()
            }
            Tile {
                width: parent.parent.cell
                icon: "bolt"
                title: "Power profile"
                sub: !root.quick.hasProfiles ? "NOT INSTALLED"
                     : String(root.quick.profile || "").replace("-", " ").toUpperCase()
                available: root.quick.hasProfiles === true
                onClicked: root.tools.cycleProfile()
            }
            Tile {
                width: parent.parent.cell
                icon: "focus"
                title: "Focus"
                sub: root.store.widgetsHidden ? "WIDGETS HIDDEN" : "OFF"
                on: root.store.widgetsHidden
                onClicked: root.store.widgetsHidden = !root.store.widgetsHidden
            }
            Tile {
                width: parent.parent.cell
                icon: "panel"
                title: "Dock"
                sub: root.store.dockAutoHide ? "AUTO HIDE" : "ALWAYS SHOWN"
                on: root.store.dockAutoHide
                onClicked: root.store.dockAutoHide = !root.store.dockAutoHide
            }
            Tile {
                width: parent.parent.cell * 3 + 16
                icon: root.tools.update.state === "available" ? "update" : "check"
                title: "Updates"
                sub: root.tools.update.state === "available" ? root.tools.update.behind + " NEW"
                     : root.tools.update.state === "current" ? "UP TO DATE" : "NOT CHECKED"
                on: root.tools.update.state === "available"
                onClicked: root.tools.update.state === "available" ? root.tools.applyUpdate() : root.tools.checkUpdates()
            }
        }

        // Media.
        Rectangle {
            y: 216
            width: parent.width
            height: 76
            radius: 14
            color: DsTheme.surface2
            Rectangle {
                x: 10
                y: 10
                width: 56
                height: 56
                radius: 10
                color: DsTheme.surface3
                DsIcon { anchors.centerIn: parent; size: 22; name: "speaker"; color: DsTheme.inkFaint }
            }
            Column {
                x: 76
                y: 12
                width: parent.width - 76 - 70
                spacing: 2
                Text {
                    width: parent.width
                    text: root.media ? (root.media.title || "Unknown") : "Nothing playing"
                    textFormat: Text.PlainText
                    color: root.media ? DsTheme.ink : DsTheme.inkFaint
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: root.media !== null
                    text: root.media ? root.media.artist : ""
                    textFormat: Text.PlainText
                    color: DsTheme.inkDim
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 12
                spacing: 4
                RoundButton { width: 26; height: 26; icon: "chart"; visible: false }
            }
            Row {
                x: 76
                y: 48
                spacing: 8
                Text { text: "‹‹"; color: DsTheme.inkDim; font.pixelSize: 13
                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor
                        onClicked: root.mrxIpc.control("previous_track") } }
                Text { text: root.media && root.media.playing ? "❚❚" : "▶"; color: DsTheme.ink; font.pixelSize: 12
                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor
                        onClicked: root.mrxIpc.control("play_pause") } }
                Text { text: "››"; color: DsTheme.inkDim; font.pixelSize: 13
                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor
                        onClicked: root.mrxIpc.control("next_track") } }
            }
            DsGlyph {
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 10
                mode: "rhythm"
                style: "bar"
                dot: 3.2
                playing: root.media !== null && root.media.playing
            }
        }

        // Usage rows.
        Rectangle {
            y: 304
            width: parent.width
            height: 112
            radius: 14
            color: DsTheme.surface2
            Column {
                x: 14
                y: 10
                width: parent.width - 28
                spacing: 7
                Repeater {
                    model: [
                        { label: "CPU", value: root.info.cpu_percent, extra: root.metrics.cpuTemp },
                        { label: "RAM", value: root.metrics.ram, extra: -1 },
                        { label: "ZRAM", value: root.metrics.zram, extra: -1 },
                        { label: "GPU", value: root.metrics.gpu, extra: root.metrics.gpuTemp }
                    ]
                    delegate: Item {
                        id: usage
                        required property var modelData
                        readonly property bool known: modelData.value !== undefined && modelData.value !== null && modelData.value >= 0
                        width: parent.width
                        height: 18
                        Mono { y: 3; text: usage.modelData.label; width: 40 }
                        Level {
                            x: 44
                            width: parent.width - 44 - 90
                            anchors.verticalCenter: parent.verticalCenter
                            value: usage.known ? usage.modelData.value / 100 : 0
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: usage.modelData.extra >= 0 ? 46 : 0
                            text: usage.known ? usage.modelData.value + "%" : "-"
                            color: DsTheme.ink
                            font.family: root.mono
                            font.pixelSize: 10
                        }
                        Text {
                            anchors.right: parent.right
                            visible: usage.modelData.extra >= 0
                            text: "· " + usage.modelData.extra + "°"
                            color: DsTheme.inkDim
                            font.family: root.mono
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }
    }

    // USAGE
    Item {
        visible: root.tab === 1
        x: 12
        y: 124
        width: parent.width - 24
        height: 280
        Column {
            width: parent.width
            spacing: 6
            Mono { text: "BUSIEST PROCESSES" }
            Repeater {
                model: root.tools.processes.slice(0, 8)
                delegate: Rectangle {
                    id: proc
                    required property var modelData
                    width: parent.width
                    height: 26
                    radius: 8
                    color: DsTheme.surface2
                    Text { x: 10; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 120
                        text: proc.modelData.name; color: DsTheme.ink; font.pixelSize: 11; elide: Text.ElideRight }
                    Text { anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: proc.modelData.cpu.toFixed(1) + "% · " + proc.modelData.mem.toFixed(1) + "%"
                        color: DsTheme.inkDim; font.family: root.mono; font.pixelSize: 10 }
                }
            }
        }
        Timer { interval: 2500; running: root.visible && root.tab === 1; repeat: true; triggeredOnStart: true
            onTriggered: root.tools.refreshProcesses() }
    }

    // NET: a radar that scans for networks.
    Item {
        id: netPage
        visible: root.tab === 2
        x: 12
        y: 124
        width: parent.width - 24
        height: 400
        onVisibleChanged: if (visible) root.tools.scan("wifi")
        Rectangle {
            width: parent.width
            height: 252
            radius: 14
            color: DsTheme.surface2
            DsRadar {
                anchors.centerIn: parent
                width: 230
                height: 230
                centerIcon: "wifi"
                running: netPage.visible
                blips: netPage.visible ? root.tools.nearby : []
            }
            Mono {
                x: 14
                y: 12
                text: root.tools.scanning ? "SCANNING…" : root.tools.nearby.length + " NETWORKS"
            }
            RoundButton {
                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 8
                icon: "refresh"
                onClicked: root.tools.scan("wifi")
            }
        }
        Tile {
            y: 262
            width: parent.width
            icon: "wifi"
            title: "Wi-Fi"
            sub: root.known("wifi_enabled") ? (root.info.wifi_enabled ? (root.quick.ssid ? String(root.quick.ssid).toUpperCase() : "ON · NO NETWORK") : "OFF") : "UNAVAILABLE"
            on: root.info.wifi_enabled === true
            available: root.known("wifi_enabled") && root.mrxIpc.connected
            onClicked: root.mrxIpc.control("wifi", root.info.wifi_enabled ? 0 : 1)
        }
        Tile {
            y: 314
            width: parent.width
            icon: "cloud"
            title: "WARP"
            sub: !root.quick.hasWarp ? "NOT INSTALLED" : root.quick.warp === "on" ? "CONNECTED" : "OFF"
            on: root.quick.warp === "on"
            available: root.quick.hasWarp === true
            onClicked: root.tools.toggleWarp()
        }
    }

    // BT: the same radar, for Bluetooth devices.
    Item {
        id: btPage
        visible: root.tab === 4
        x: 12
        y: 124
        width: parent.width - 24
        height: 400
        onVisibleChanged: if (visible) root.tools.scan("bluetooth")
        Rectangle {
            width: parent.width
            height: 252
            radius: 14
            color: DsTheme.surface2
            DsRadar {
                anchors.centerIn: parent
                width: 230
                height: 230
                centerIcon: "bluetooth"
                running: btPage.visible
                blips: btPage.visible ? root.tools.nearby : []
            }
            Mono {
                x: 14
                y: 12
                text: root.tools.scanning ? "SCANNING…" : root.tools.nearby.length + " DEVICES"
            }
            RoundButton {
                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 8
                icon: "refresh"
                onClicked: root.tools.scan("bluetooth")
            }
        }
        Tile {
            y: 262
            width: parent.width
            icon: "bluetooth"
            title: "Bluetooth"
            sub: root.known("bluetooth_enabled") ? (root.info.bluetooth_enabled ? "ON" : "OFF") : "UNAVAILABLE"
            on: root.info.bluetooth_enabled === true
            available: root.known("bluetooth_enabled") && root.mrxIpc.connected
            onClicked: root.mrxIpc.control("bluetooth", root.info.bluetooth_enabled ? 0 : 1)
        }
    }

    // SOUND
    Column {
        visible: root.tab === 3
        x: 16
        y: 130
        width: parent.width - 32
        spacing: 12
        Mono { text: "VOLUME · " + (root.known("volume_percent") ? (root.info.muted ? "MUTED" : root.info.volume_percent + "%") : "UNAVAILABLE") }
        DsDotSlider {
            width: parent.width
            dots: 36
            label: "Volume"
            enabled: root.known("volume_percent") && root.mrxIpc.connected
            value: root.known("volume_percent") ? root.info.volume_percent / 100 : 0
            onMoved: requested => root.mrxIpc.control("volume", Math.round(requested * 20) * 5)
        }
        Mono { text: "BRIGHTNESS · " + (root.known("brightness_percent") ? root.info.brightness_percent + "%" : "UNAVAILABLE") }
        DsDotSlider {
            width: parent.width
            dots: 36
            label: "Brightness"
            enabled: root.known("brightness_percent") && root.mrxIpc.connected
            value: root.known("brightness_percent") ? root.info.brightness_percent / 100 : 0
            onMoved: requested => root.mrxIpc.control("brightness", Math.max(1, Math.round(requested * 20) * 5))
        }
    }

    // Footer.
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
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            RoundButton {
                icon: "moon"; on: root.quick.nightlight === true
                onClicked: root.tools.toggleNightLight()
            }
            RoundButton {
                icon: "gear"
                onClicked: root.popupController.showRequested("settings", root.monitorName)
            }
            RoundButton { icon: "refresh"; onClicked: root.tools.checkUpdates() }
            RoundButton {
                icon: "keyboard"
                onClicked: root.popupController.showRequested("clipboard", root.monitorName)
            }
            RoundButton { icon: "lock"; onClicked: root.mrxIpc.lockScreen() }
            RoundButton {
                icon: "power"
                onClicked: root.popupController.showRequested("session", root.monitorName)
            }
        }
    }
}
