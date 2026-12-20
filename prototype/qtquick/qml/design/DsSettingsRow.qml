pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// One row of the settings app. Every row uses the same columns, so controls line up on
// every page: icon at the left, title and note in the middle, and the control (with its
// value) against a fixed right margin. Only the control a row needs is created.
Rectangle {
    id: row

    // The settings app (DsSettingsApp) that owns the data and the actions.
    required property var app
    // The row description: kind, title, src, key, ...
    required property var rowData
    // Inactive rows (on a page that is not showing) stop re-reading their value.
    property bool active: true

    readonly property string kind: rowData.kind
    readonly property bool isHeader: kind === "header"
    readonly property bool isPercent: kind === "stepper" && rowData.unit === "%"
    readonly property string desc: rowData.note || app.descs[rowData.title] || ""
    readonly property string iconName: (app.pages.find(p => p.id === rowData.page) || app.currentPage).icon
    readonly property int sideMargin: 16
    readonly property int controlWidth: control.width

    property var value: null
    Binding on value {
        when: row.active
        value: row.app.read(row.rowData)
        restoreMode: Binding.RestoreNone
    }

    height: isHeader ? 34 : (kind === "updater" ? (app.upd.state === "idle" ? 66 : 118) : 66)
    radius: DsTheme.px(16)
    color: isHeader ? "transparent" : DsTheme.surface2
    // Only the updater changes height (while it runs); the rows below it glide instead of jumping.
    Behavior on height {
        enabled: row.kind === "updater"
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    // A key combination drawn as separate key caps, always right-aligned.
    component KeyCaps: Row {
        id: caps
        property string combo: ""
        property bool active: false
        spacing: 5
        Repeater {
            model: caps.active ? ["PRESS THE KEY"] : String(caps.combo).split("+").filter(x => x !== "")
            delegate: Rectangle {
                id: cap
                required property string modelData
                height: 26
                width: capText.implicitWidth + 18
                radius: 8
                color: caps.active ? DsTheme.accent : DsTheme.surface3
                border.width: 1
                border.color: caps.active ? DsTheme.accent : DsTheme.outline
                Text {
                    id: capText
                    anchors.centerIn: parent
                    text: cap.modelData
                    color: caps.active ? DsTheme.accentInk : DsTheme.ink
                    font.family: DsTheme.monoFamily
                    font.pixelSize: DsTheme.textSmall
                }
            }
        }
    }

    // ---- section heading ----
    Rectangle {
        visible: row.isHeader
        x: 2
        y: parent.height - 14
        width: 5
        height: 5
        radius: 3
        color: DsTheme.accent
    }
    Text {
        visible: row.isHeader
        x: 16
        y: parent.height - 19
        text: row.rowData.title.split("").join(" ")
        color: DsTheme.inkDim
        font.family: DsTheme.monoFamily
        font.pixelSize: 10
        font.letterSpacing: 1
    }

    // ---- icon and text column ----
    Rectangle {
        visible: !row.isHeader && row.kind !== "updater"
        x: row.sideMargin
        anchors.verticalCenter: parent.verticalCenter
        width: 36
        height: 36
        radius: 18
        color: DsTheme.surface3
        DsIcon {
            anchors.centerIn: parent
            size: 16
            name: row.iconName
            color: DsTheme.inkDim
        }
    }
    Column {
        visible: !row.isHeader && row.kind !== "updater"
        anchors.verticalCenter: parent.verticalCenter
        x: 66
        width: Math.max(120, parent.width - 66 - row.sideMargin * 2 - row.controlWidth)
        spacing: 3
        Text {
            width: parent.width
            text: row.rowData.title
            color: DsTheme.ink
            font.family: DsTheme.sansFamily
            font.pixelSize: DsTheme.textBody
            elide: Text.ElideRight
        }
        Text {
            visible: row.desc !== ""
            width: parent.width
            text: row.desc
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textSmall
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
    }

    // ---- control column: one control per row, anchored to the same right margin ----
    Loader {
        id: control
        anchors.right: parent.right
        anchors.rightMargin: row.sideMargin
        anchors.verticalCenter: parent.verticalCenter
        active: !row.isHeader && row.kind !== "updater"
        sourceComponent: row.kind === "toggle" ? toggleControl
                       : row.kind === "choice" ? choiceControl
                       : row.isPercent ? percentControl
                       : row.kind === "stepper" ? stepperControl
                       : row.kind === "info" ? infoControl
                       : row.kind === "action" ? actionControl
                       : row.kind === "shortcut" || row.kind === "addkey" ? shortcutControl
                       : row.kind === "custom" ? customControl
                       : row.kind === "wifi" ? wifiControl
                       : row.kind === "bt" ? btControl
                       : null
    }

    // ---- updater: one compact line; grows only while it runs or after it ends ----
    Loader {
        x: 20
        y: 0
        width: parent.width - 40
        height: parent.height
        active: row.kind === "updater"
        sourceComponent: updaterControl
    }

    Component {
        id: toggleControl
        DsToggle {
            label: row.rowData.title
            checked: row.value === true
            enabled: row.rowData.src !== "set" || row.app.mrxIpc.connected
            onToggled: function(requested) { row.app.write(row.rowData, requested) }
        }
    }

    Component {
        id: choiceControl
        Row {
            spacing: 6
            Repeater {
                model: row.rowData.options || []
                delegate: DsChip {
                    required property string modelData
                    width: Math.max(74, modelData.length * 8 + 24)
                    height: 28
                    label: modelData.toUpperCase()
                    selected: row.value === modelData
                    enabled: row.app.mrxIpc.connected
                    onClicked: row.app.write(row.rowData, modelData)
                }
            }
        }
    }

    Component {
        id: stepperControl
        Row {
            spacing: 6
            DsChip {
                width: 34
                height: 28
                label: "-"
                enabled: row.rowData.src !== "set" || row.app.mrxIpc.connected
                onClicked: row.app.write(row.rowData, Math.max(row.rowData.from, row.value - row.rowData.step))
            }
            Text {
                width: 68
                height: 28
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: row.value + row.rowData.unit
                color: DsTheme.ink
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textSmall
            }
            DsChip {
                width: 34
                height: 28
                label: "+"
                enabled: row.rowData.src !== "set" || row.app.mrxIpc.connected
                onClicked: row.app.write(row.rowData, Math.min(row.rowData.to, row.value + row.rowData.step))
            }
        }
    }

    // Percent values: a dotted slider and a readout in a fixed-width column.
    Component {
        id: percentControl
        Item {
            id: pc
            // The value shown while a drag is in flight; it is cleared once the setting catches up.
            property var pendingValue: null
            property bool dirty: false
            readonly property real shown: pc.pendingValue !== null ? Number(pc.pendingValue) : Number(row.value)
            readonly property real low: row.rowData.from
            readonly property real high: row.rowData.to
            implicitWidth: 160 + 12 + 52
            implicitHeight: 28
            enabled: row.rowData.src !== "set" || row.app.mrxIpc.connected

            function send() { row.app.write(row.rowData, pc.pendingValue) }

            // At most one write per 90 ms while dragging; the last position is always applied.
            Timer {
                id: gate
                interval: 90
                onTriggered: {
                    if (pc.dirty) {
                        pc.dirty = false
                        pc.send()
                        gate.start()
                    }
                }
            }
            Timer {
                id: settle
                interval: 700
                onTriggered: pc.pendingValue = null
            }

            DsDotSlider {
                id: slider
                x: 0
                width: 160
                anchors.verticalCenter: parent.verticalCenter
                label: row.rowData.title
                value: pc.high > pc.low ? Math.max(0, Math.min(1, (pc.shown - pc.low) / (pc.high - pc.low))) : 0
                onMoved: function(requested) {
                    const step = row.rowData.step > 0 ? row.rowData.step : 1
                    const raw = pc.low + requested * (pc.high - pc.low)
                    const snapped = Math.max(pc.low, Math.min(pc.high, pc.low + Math.round((raw - pc.low) / step) * step))
                    if (snapped === pc.shown)
                        return
                    pc.pendingValue = snapped
                    settle.restart()
                    if (gate.running) {
                        pc.dirty = true
                    } else {
                        pc.send()
                        gate.start()
                    }
                }
            }
            Text {
                x: 172
                width: 52
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: Math.round(pc.shown) + row.rowData.unit
                color: DsTheme.ink
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textSmall
            }
        }
    }

    Component {
        id: infoControl
        Text {
            width: Math.min(implicitWidth, row.width * 0.5)
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideLeft
            text: row.app.infoText(row.rowData)
            color: DsTheme.inkDim
            font.family: DsTheme.monoFamily
            font.pixelSize: DsTheme.textSmall
        }
    }

    Component {
        id: actionControl
        DsChip {
            width: 96
            height: 28
            label: row.app.confirming === row.rowData.act ? "CONFIRM?" : (row.rowData.label || "")
            selected: row.app.confirming === row.rowData.act
            onClicked: row.app.act(row.rowData.act, row.rowData.confirm === true)
        }
    }

    // ---- shortcut rows (recording a key combination, or adding your own) ----
    Component {
        id: shortcutControl
        Item {
            id: sc
            implicitWidth: scRow.width
            implicitHeight: 30
            readonly property bool isAdd: row.kind === "addkey"

            Item {
                id: keyCatcher
                width: 0
                height: 0
                focus: row.app.capturingId === row.rowData.id
                Keys.onPressed: event => {
                    if (row.app.capturingId === row.rowData.id) {
                        row.app.captureKey(row.rowData, event)
                        event.accepted = true
                    }
                }
            }
            Connections {
                target: row.app
                function onCapturingIdChanged() {
                    if (row.app.capturingId === row.rowData.id)
                        keyCatcher.forceActiveFocus()
                }
            }
            Row {
                id: scRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Rectangle {
                    visible: sc.isAdd
                    width: 250
                    height: 30
                    radius: 15
                    color: DsTheme.surface3
                    border.width: 1
                    border.color: cmdInput.activeFocus ? DsTheme.accent : DsTheme.outline
                    TextInput {
                        id: cmdInput
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        verticalAlignment: TextInput.AlignVCenter
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textSmall
                        clip: true
                        text: row.app.newCmd
                        onTextChanged: row.app.newCmd = text
                        onAccepted: row.app.addCustom()
                    }
                    Text {
                        visible: cmdInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        x: 14
                        text: "app or command, e.g. firefox"
                        color: DsTheme.inkFaint
                        font.pixelSize: DsTheme.textSmall
                    }
                }
                Repeater {
                    model: row.app.capturingId === row.rowData.id ? ["Super", "Ctrl", "Alt", "Shift"] : []
                    delegate: DsChip {
                        required property string modelData
                        width: 62
                        height: 28
                        label: modelData
                        selected: row.app.capMods.indexOf(modelData) >= 0
                        onClicked: {
                            const m = row.app.capMods.slice()
                            const i = m.indexOf(modelData)
                            if (i >= 0) m.splice(i, 1); else m.push(modelData)
                            row.app.capMods = m
                            keyCatcher.forceActiveFocus()
                        }
                    }
                }
                DsChip {
                    visible: !sc.isAdd && row.app.shortcutMap[row.rowData.id] !== undefined
                    width: 66
                    height: 28
                    label: "RESET"
                    onClicked: row.app.resetShortcut(row.rowData)
                }
                // The keys, as key caps; clicking them starts recording a new combination.
                Item {
                    width: Math.max(caps.width, 40)
                    height: 30
                    KeyCaps {
                        id: caps
                        anchors.verticalCenter: parent.verticalCenter
                        active: row.app.capturingId === row.rowData.id
                        combo: sc.isAdd ? (row.app.newCombo !== "" ? row.app.newCombo : "Set keys") : row.app.comboOf(row.rowData)
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            row.app.shortcutNote = ""
                            row.app.capMods = []
                            row.app.capturingId = row.app.capturingId === row.rowData.id ? "" : row.rowData.id
                        }
                    }
                }
                DsChip {
                    visible: sc.isAdd
                    width: 70
                    height: 28
                    label: "ADD"
                    selected: row.app.newCmd.trim() !== "" && row.app.newCombo !== ""
                    onClicked: row.app.addCustom()
                }
            }
            Text {
                visible: row.app.shortcutNote !== "" && (row.app.capturingId === row.rowData.id || sc.isAdd)
                anchors.right: parent.right
                y: 30
                text: row.app.shortcutNote
                color: DsTheme.accent
                font.pixelSize: 10
            }
        }
    }

    Component {
        id: customControl
        Row {
            spacing: 10
            KeyCaps {
                anchors.verticalCenter: parent.verticalCenter
                combo: row.rowData.combo
            }
            DsChip {
                width: 90
                height: 28
                label: "REMOVE"
                onClicked: row.app.removeCustom(row.rowData.combo)
            }
        }
    }

    // ---- Wi-Fi row ----
    Component {
        id: wifiControl
        Row {
            spacing: 8
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: row.app.bars(row.rowData.signal) + "  " + row.rowData.signal + "%  " + row.rowData.security
                color: row.rowData.active ? DsTheme.accent : DsTheme.inkDim
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textSmall
            }
            Rectangle {
                visible: row.app.pwFor === row.rowData.ssid
                width: 150
                height: 28
                radius: 14
                color: DsTheme.surface3
                border.width: 1
                border.color: DsTheme.accent
                TextInput {
                    id: pwInput
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: TextInput.Password
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textSmall
                    focus: visible
                    onTextChanged: row.app.pwText = text
                    onAccepted: row.app.joinWifi(row.rowData)
                    Component.onCompleted: if (visible) forceActiveFocus()
                    onVisibleChanged: if (visible) forceActiveFocus()
                }
                Text {
                    visible: pwInput.text === ""
                    anchors.centerIn: parent
                    text: "password"
                    color: DsTheme.inkFaint
                    font.pixelSize: DsTheme.textSmall
                }
            }
            DsChip {
                visible: !row.rowData.active
                width: 96
                height: 28
                label: row.app.pwFor === row.rowData.ssid ? "JOIN" : "CONNECT"
                onClicked: row.app.joinWifi(row.rowData)
            }
            DsChip {
                visible: row.rowData.active
                width: 110
                height: 28
                label: "DISCONNECT"
                selected: true
                onClicked: row.app.tools.helper("mrx-network", ["disconnect"])
            }
            DsChip {
                visible: row.rowData.saved
                width: 70
                height: 28
                label: "FORGET"
                onClicked: row.app.tools.helper("mrx-network", ["forget", row.rowData.ssid])
            }
        }
    }

    // ---- Bluetooth device row ----
    Component {
        id: btControl
        Row {
            spacing: 8
            DsChip {
                visible: !row.rowData.connected
                width: 100
                height: 28
                label: row.rowData.paired ? "CONNECT" : "PAIR"
                onClicked: {
                    row.app.tools.helper("mrx-bluetooth", [row.rowData.paired ? "connect" : "pair", row.rowData.mac])
                    row.app.btRaw = ""
                }
            }
            DsChip {
                visible: row.rowData.connected
                width: 110
                height: 28
                label: "DISCONNECT"
                selected: true
                onClicked: {
                    row.app.tools.helper("mrx-bluetooth", ["disconnect", row.rowData.mac])
                    row.app.btRaw = ""
                }
            }
            DsChip {
                visible: row.rowData.paired
                width: 70
                height: 28
                label: "FORGET"
                onClicked: {
                    row.app.tools.helper("mrx-bluetooth", ["forget", row.rowData.mac])
                    row.app.btRaw = ""
                }
            }
        }
    }

    // ---- updater ----
    Component {
        id: updaterControl
        Item {
            id: up
            readonly property bool busy: row.app.upd.state === "running"
            readonly property bool open: row.app.upd.state !== "idle"
            Text {
                id: updTitle
                y: 12
                text: up.busy ? "Updating MRX..." : row.app.upd.state === "done" ? "Update complete"
                      : row.app.upd.state === "failed" ? "Update failed"
                      : row.app.update.state === "available" ? row.app.update.behind + " update" + (row.app.update.behind === 1 ? "" : "s") + " available"
                      : row.app.update.state === "current" ? "MRX is up to date" : "Not checked yet"
                color: row.app.upd.state === "failed" ? DsTheme.accent : DsTheme.ink
                font.family: DsTheme.sansFamily
                font.pixelSize: DsTheme.textBig
            }
            Text {
                y: updTitle.y + updTitle.height + 2
                width: up.width - 250
                text: row.app.upd.message !== "" ? row.app.upd.message + (up.busy ? "  -  " + row.app.upd.percent + "%" : "")
                      : "Builds and installs from the repository. Settings are backed up first."
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
                elide: Text.ElideRight
            }
            Row {
                anchors.right: parent.right
                y: 18
                spacing: 8
                DsChip {
                    visible: !up.busy
                    width: 78
                    height: 30
                    label: "CHECK"
                    onClicked: {
                        row.app.upd = ({ state: "idle", percent: 0, message: "" })
                        row.app.tools.helper("mrx-update", ["dismiss"])
                        row.app.tools.checkUpdates()
                    }
                }
                DsChip {
                    visible: !up.busy && row.app.upd.state !== "done"
                    width: 88
                    height: 30
                    label: "UPDATE"
                    selected: row.app.update.state === "available"
                    onClicked: {
                        row.app.upd = ({ state: "running", percent: 1, message: "Starting" })
                        row.app.tools.applyUpdate()
                    }
                }
                DsChip {
                    visible: row.app.upd.state === "done"
                    width: 120
                    height: 30
                    label: "LOG OUT"
                    selected: true
                    onClicked: row.app.mrxIpc.logout()
                }
            }
            Rectangle {
                visible: up.open
                y: 66
                width: up.width
                height: 4
                radius: 2
                color: DsTheme.surface3
                Rectangle {
                    width: parent.width * Math.max(0.02, Math.min(1, row.app.upd.percent / 100))
                    height: parent.height
                    radius: 2
                    color: row.app.upd.state === "failed" ? "#b00020" : DsTheme.accent
                    Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                }
            }
            Text {
                visible: up.open && row.app.updLog !== ""
                y: 78
                width: up.width
                height: 28
                text: row.app.updLog
                color: DsTheme.inkFaint
                font.family: DsTheme.monoFamily
                font.pixelSize: 10
                elide: Text.ElideLeft
                wrapMode: Text.NoWrap
                clip: true
            }
        }
    }
}
