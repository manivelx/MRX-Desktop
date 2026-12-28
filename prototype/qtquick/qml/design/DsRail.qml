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
    // False while the whole panel is slid off the screen edge.
    property bool open: true

    readonly property int railW: 56
    property int current: 0
    property bool expanded: true
    // Pinned: the panel stays out when the pointer leaves. Remembered between sessions.
    property bool pinned: store ? store.pref("rail_pinned", false) === true : false
    function setPinned(on) { pinned = on; if (store) store.setPref("rail_pinned", on) }

    readonly property var modules: [
        { id: "media", title: "N O W   P L A Y I N G" },
        { id: "weather", title: "W E A T H E R" },
        { id: "notify", title: "A L E R T S" },
        { id: "clip", title: "C L I P B O A R D" },
        { id: "notes", title: "N O T E S" },
        { id: "system", title: "S Y S T E M" }
    ]
    // pin (38) + divider (9) in front of the tabs, 6 between each
    readonly property int railHeight: 10 * 2 + 38 + 6 + 9 + 6 + modules.length * 38 + (modules.length - 1) * 6
    // What the edge window should measure while this is showing: every tab is exactly as tall as the tab list.
    readonly property int wantedHeight: railHeight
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
            textFormat: Text.PlainText
            x: 18
            y: 16
            visible: root.modules[root.current].id !== "notify" && root.modules[root.current].id !== "clip"
            text: root.modules[root.current].title
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1
        }

        // NOW PLAYING: its own design, see DsMediaModule.
        DsMediaModule {
            visible: root.modules[root.current].id === "media"
            x: 12
            y: 38
            width: area.width - 24
            height: area.height - 38 - 12
            mpris: root.tools ? root.tools.mpris : null
            audio: root.tools ? root.tools.audio : null
            shown: root.open && root.expanded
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
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: weatherView.w && weatherView.w.text ? weatherView.w.text : ""
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBig
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: weatherView.w && weatherView.w.place ? weatherView.w.place : ""
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                }
                Text {
                    textFormat: Text.PlainText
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
                { name: "GPU", value: m.gpuTemp !== undefined && m.gpuTemp > 0 ? m.gpuTemp : -1, unit: "°" },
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
                            textFormat: Text.PlainText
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
                            textFormat: Text.PlainText
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: statRow.modelData.value >= 0 ? Math.round(statRow.modelData.value) + (statRow.modelData.unit || "%") : "n/a"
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
        // Pin: keeps the panel open when the pointer leaves. It belongs to the options column,
        // with a divider between it and the tabs.
        Rectangle {
            id: pinButton
            width: 38
            height: 38
            radius: 19
            color: root.pinned ? DsTheme.accent : (pinArea.containsMouse ? DsTheme.surface3 : "transparent")
            border.width: 1
            border.color: root.pinned ? DsTheme.accent : (pinArea.containsMouse ? DsTheme.accent : DsTheme.outline)
            Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
            Accessible.role: Accessible.Button
            Accessible.name: root.pinned ? "Unpin panel" : "Pin panel"
            DsIcon {
                anchors.centerIn: parent
                size: 17
                name: "pin"
                rotation: root.pinned ? 0 : 35
                color: root.pinned ? DsTheme.accentInk : (pinArea.containsMouse ? DsTheme.accent : DsTheme.inkDim)
                Behavior on rotation { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }
            }
            MouseArea {
                id: pinArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.setPinned(!root.pinned)
            }
        }
        Item {
            width: 38
            height: 9
            Rectangle { anchors.centerIn: parent; width: 22; height: 1; color: DsTheme.outline }
        }
        Repeater {
            model: [
                { icon: root.tools && root.tools.mpris && root.tools.mpris.media.playing ? "pause" : "play", name: "Now playing" },
                { icon: "weather", name: "Weather" },
                { icon: "bell", name: "Alerts" },
                { icon: "clipboard", name: "Clipboard" },
                { icon: "note", name: "Notes" },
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
