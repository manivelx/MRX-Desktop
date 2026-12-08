pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Right edge rail, after the original's edge island: a column of round tabs
// glued to the screen edge, and the module of the lit tab beside it. Clicking
// the lit tab folds the panel back to the rail alone.
Item {
    id: root
    required property var mrxIpc
    required property var store
    required property var popupController
    required property string monitorName
    property var tools: null
    property var clipboardHistory: null
    readonly property var media: mrxIpc.system.media || null

    readonly property int railW: 56
    property int current: 0
    property bool expanded: true

    readonly property var modules: [
        { id: "media", title: "N O W   P L A Y I N G", height: 270 },
        { id: "weather", title: "W E A T H E R", height: 300 },
        { id: "notify", title: "A L E R T S", height: 450 },
        { id: "clip", title: "C L I P B O A R D", height: 450 },
        { id: "notes", title: "N O T E S", height: 340 },
        { id: "system", title: "S Y S T E M", height: 340 }
    ]
    readonly property int railHeight: 10 * 2 + modules.length * 38 + (modules.length - 1) * 6
    // What the edge window should measure while this is showing.
    readonly property int wantedHeight: expanded ? Math.max(railHeight, modules[current].height) : railHeight
    readonly property int wantedWidth: expanded ? 380 : railW
    readonly property bool wantsKeyboard: expanded && modules[current].id === "notes"

    function pick(index) {
        if (index === current && expanded) {
            expanded = false
        } else {
            current = index
            expanded = true
        }
    }

    Timer {
        interval: 4000
        running: root.visible && root.width > 100 && root.expanded && root.modules[root.current].id === "media"
        repeat: true
        triggeredOnStart: true
        onTriggered: root.mrxIpc.refreshSystem()
    }
    Timer {
        interval: 1500
        running: root.visible && root.width > 100 && root.expanded && root.modules[root.current].id === "system" && root.tools
        repeat: true
        triggeredOnStart: true
        onTriggered: { root.tools.refreshMetrics(); root.mrxIpc.refreshSystem() }
    }
    onCurrentChanged: if (modules[current].id === "weather" && tools) tools.refreshWeather()

    // The module area: everything left of the rail.
    Item {
        id: area
        visible: root.expanded
        x: 0
        y: 0
        width: root.width - root.railW
        height: root.height

        Text {
            x: 18
            y: 16
            visible: root.modules[root.current].id !== "notify" && root.modules[root.current].id !== "clip"
            text: root.modules[root.current].title
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1
        }

        // NOW PLAYING
        Rectangle {
            visible: root.modules[root.current].id === "media"
            x: 12
            y: 38
            width: area.width - 24
            height: area.height - 38 - 12
            radius: DsTheme.radiusChip
            color: DsTheme.surface2

            Rectangle {
                id: cover
                x: 12
                y: 12
                width: 64
                height: 64
                radius: 8
                color: DsTheme.surface3
                clip: true
                DsIcon {
                    anchors.centerIn: parent
                    size: 22
                    name: "speaker"
                    color: DsTheme.inkFaint
                    visible: art.status !== Image.Ready
                }
                Image {
                    id: art
                    anchors.fill: parent
                    source: root.media && root.media.art_url ? root.media.art_url : ""
                    asynchronous: true
                    cache: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(128, 128)
                    visible: status === Image.Ready
                }
            }
            Column {
                x: 88
                y: 14
                width: parent.width - 88 - 12
                spacing: 3
                Text {
                    width: parent.width
                    text: root.media ? (root.media.title || "Unknown") : "Nothing playing"
                    textFormat: Text.PlainText
                    color: root.media ? DsTheme.ink : DsTheme.inkFaint
                    font.pixelSize: DsTheme.textBig
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: root.media !== null
                    text: root.media ? root.media.artist : ""
                    textFormat: Text.PlainText
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                    elide: Text.ElideRight
                }
            }
            Row {
                x: 88
                y: 50
                spacing: 8
                Repeater {
                    model: [
                        { icon: "prev", cmd: "previous_track", wide: false },
                        { icon: root.media && root.media.playing ? "pause" : "play", cmd: "play_pause", wide: true },
                        { icon: "next", cmd: "next_track", wide: false }
                    ]
                    delegate: Rectangle {
                        id: transport
                        required property var modelData
                        width: modelData.wide ? 36 : 30
                        height: modelData.wide ? 36 : 30
                        radius: height / 2
                        color: modelData.wide ? DsTheme.accent : (transportArea.containsMouse ? DsTheme.surface3 : DsTheme.surface)
                        Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                        DsIcon {
                            anchors.centerIn: parent
                            size: 14
                            name: transport.modelData.icon
                            color: transport.modelData.wide ? DsTheme.accentInk : DsTheme.ink
                        }
                        MouseArea {
                            id: transportArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.mrxIpc.control(transport.modelData.cmd)
                        }
                    }
                }
            }
            DsGlyph {
                x: 12
                y: parent.height - height - 12
                mode: "rhythm"
                style: "bar"
                dot: Math.max(1, (parent.width - 24) / 25)
                playing: root.media !== null && root.media.playing
            }
        }

        // WEATHER
        Item {
            id: weatherView
            visible: root.modules[root.current].id === "weather"
            x: 12
            y: 38
            width: area.width - 24
            height: area.height - 38 - 12
            readonly property var w: root.tools ? root.tools.weather : ({})
            Rectangle {
                anchors.fill: parent
                radius: DsTheme.radiusChip
                color: DsTheme.surface2
            }
            Column {
                anchors.centerIn: parent
                spacing: 6
                visible: weatherView.w && weatherView.w.ok === true
                DsDotText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    pitch: 4
                    text: weatherView.w && weatherView.w.temp ? weatherView.w.temp.replace("+", "") : ""
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: weatherView.w && weatherView.w.text ? weatherView.w.text : ""
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBig
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: weatherView.w && weatherView.w.place ? weatherView.w.place : ""
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: weatherView.w && weatherView.w.ok ? ("HUMIDITY " + weatherView.w.humidity + "   WIND " + weatherView.w.wind) : ""
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textMicro
                    font.letterSpacing: 1.4
                }
            }
            Text {
                anchors.centerIn: parent
                visible: !(weatherView.w && weatherView.w.ok === true)
                text: "OFFLINE  ·  TAP TO RETRY"
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textSmall
                font.letterSpacing: 2
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -20
                    onClicked: if (root.tools) root.tools.refreshWeather()
                }
            }
        }

        DsNotifications {
            visible: root.modules[root.current].id === "notify"
            anchors.fill: parent
            mrxIpc: root.mrxIpc
        }
        DsClipboard {
            anchors.fill: parent
            visible: root.modules[root.current].id === "clip"
            history: root.clipboardHistory
        }

        // NOTES: plain text kept in ~/.local/share/mrx/rail-notes.txt.
        Rectangle {
            id: notesView
            visible: root.modules[root.current].id === "notes"
            x: 12
            y: 38
            width: area.width - 24
            height: area.height - 38 - 12
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            property bool loaded: false
            onVisibleChanged: if (visible && !loaded && root.tools) {
                notesEdit.text = root.tools.readText("rail-notes")
                loaded = true
            }
            Timer {
                id: saveTimer
                interval: 600
                onTriggered: if (root.tools) root.tools.writeText("rail-notes", notesEdit.text)
            }
            Flickable {
                anchors.fill: parent
                anchors.margins: 12
                contentHeight: notesEdit.height
                clip: true
                TextEdit {
                    id: notesEdit
                    width: parent.width
                    height: Math.max(implicitHeight, notesView.height - 24)
                    color: DsTheme.ink
                    selectionColor: DsTheme.accent
                    selectedTextColor: DsTheme.accentInk
                    font.pixelSize: DsTheme.textBody
                    wrapMode: TextEdit.Wrap
                    onTextChanged: if (notesView.loaded) saveTimer.restart()
                }
            }
            Text {
                x: 14
                y: 12
                visible: notesEdit.text.length === 0
                text: "Type a note. It is saved as you go."
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textBody
            }
        }

        // SYSTEM
        Rectangle {
            visible: root.modules[root.current].id === "system"
            x: 12
            y: 38
            width: area.width - 24
            height: area.height - 38 - 12
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            readonly property var m: root.tools ? root.tools.metrics : ({})
            readonly property var rows: [
                { name: "CPU", value: root.mrxIpc.system.cpu_percent !== undefined && root.mrxIpc.system.cpu_percent !== null ? root.mrxIpc.system.cpu_percent : -1 },
                { name: "RAM", value: m.ram !== undefined ? m.ram : -1 },
                { name: "GPU", value: m.gpu !== undefined ? m.gpu : -1 },
                { name: "SSD", value: m.disk !== undefined ? m.disk : -1 }
            ]
            Column {
                x: 14
                y: 14
                width: parent.width - 28
                spacing: 10
                Repeater {
                    model: parent.parent.rows
                    delegate: Item {
                        id: statRow
                        required property var modelData
                        width: parent.width
                        height: 22
                        Text {
                            width: 36
                            anchors.verticalCenter: parent.verticalCenter
                            text: statRow.modelData.name
                            color: DsTheme.inkDim
                            font.pixelSize: DsTheme.textMicro
                            font.letterSpacing: 1.4
                        }
                        Rectangle {
                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 40 - 44
                            height: 6
                            radius: 3
                            color: DsTheme.surface3
                            Rectangle {
                                width: parent.width * Math.max(0, Math.min(100, statRow.modelData.value)) / 100
                                height: parent.height
                                radius: 3
                                color: statRow.modelData.value > 85 ? DsTheme.accent : DsTheme.ink
                            }
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: statRow.modelData.value >= 0 ? Math.round(statRow.modelData.value) + "%" : "n/a"
                            color: DsTheme.ink
                            font.pixelSize: DsTheme.textSmall
                        }
                    }
                }
            }
            Row {
                x: 14
                y: parent.height - 44
                spacing: 8
                DsChip {
                    width: 88; height: 30; label: "CONTROL"
                    onClicked: root.popupController.showRequested("control", root.monitorName)
                }
                DsChip {
                    width: 88; height: 30; label: "PROCESSES"
                    onClicked: root.popupController.showRequested("processes", root.monitorName)
                }
                DsChip {
                    width: 80; height: 30; label: "SETTINGS"
                    onClicked: root.popupController.showRequested("settings", root.monitorName)
                }
            }
        }
    }

    // The tab column, glued to the screen edge.
    Column {
        x: root.width - root.railW + (root.railW - 38) / 2
        y: 10
        spacing: 6
        Repeater {
            model: [
                { icon: root.media && root.media.playing ? "pause" : "play", name: "Now playing" },
                { icon: "sun", name: "Weather" },
                { icon: "bell", name: "Alerts" },
                { icon: "clipboard", name: "Clipboard" },
                { icon: "essential", name: "Notes" },
                { icon: "gear", name: "System" }
            ]
            delegate: Rectangle {
                id: tab
                required property var modelData
                required property int index
                readonly property bool lit: root.expanded && root.current === index
                width: 38
                height: 38
                radius: 19
                color: lit ? DsTheme.accent : (area2.containsMouse ? DsTheme.surface3 : DsTheme.surface2)
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name
                DsIcon {
                    anchors.centerIn: parent
                    size: 17
                    name: tab.modelData.icon
                    color: tab.lit ? DsTheme.accentInk : (area2.containsMouse ? DsTheme.accent : DsTheme.ink)
                }
                MouseArea {
                    id: area2
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pick(tab.index)
                }
            }
        }
    }
}
