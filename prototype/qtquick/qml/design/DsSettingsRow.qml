pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// One row of the settings app. Every row uses the same columns, so controls line up on
// every page: icon at the left, title and note in the middle, and the control (with its
// value) against a fixed right margin. Only the control a row needs is created.
//   switch   on/off settings, including mute
//   slider   every number: a dotted slider with its value in a fixed-width readout
//   chips    a choice between a few options
//   button   an action (outlined, all the same width)
//   value    read-only information, right-aligned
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
    // Every number is a slider; only percent values are applied while dragging.
    readonly property bool isSlider: kind === "stepper"
    readonly property string desc: rowData.note || app.descs[rowData.title] || ""
    readonly property string iconName: (app.pages.find(p => p.id === rowData.page) || app.currentPage).icon
    readonly property int sideMargin: 16
    // The title column never gets wider than the space left by the widest ordinary control,
    // so rows on one page wrap and truncate their text at the same place.
    readonly property int controlWidth: Math.max(236, control.width)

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
        NumberAnimation { duration: DsTheme.animate ? 180 : 0; easing.type: Easing.OutCubic }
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
                    textFormat: Text.PlainText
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
        textFormat: Text.PlainText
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
            textFormat: Text.PlainText
            width: parent.width
            text: row.rowData.title
            color: DsTheme.ink
            font.family: DsTheme.sansFamily
            font.pixelSize: DsTheme.textBody
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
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
                       : row.isSlider ? sliderControl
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
                    outlined: true
                    selected: row.value === modelData
                    enabled: row.app.mrxIpc.connected
                    onClicked: row.app.write(row.rowData, modelData)
                }
            }
        }
    }

    // Every number: a dotted slider and a readout in a fixed-width column. A percent value is
    // applied while dragging (at most one write per 90 ms, the last position always). Any other
    // number is applied when the mouse button is let go, so a drag does not rewrite the
    // setting dozens of times; an arrow key moves one step and applies it at once.
    Component {
        id: sliderControl
        Item {
            id: sl
            // The value shown while a drag is in flight; it is cleared once the setting catches up.
            property var pendingValue: null
            property bool dirty: false
            readonly property bool live: row.rowData.unit === "%"
            readonly property real shown: sl.pendingValue !== null ? Number(sl.pendingValue) : Number(row.value)
            readonly property real low: row.rowData.from
            readonly property real high: row.rowData.to
            readonly property real stepSize: row.rowData.step > 0 ? row.rowData.step : 1
            implicitWidth: 160 + 12 + 64
            implicitHeight: 28
            enabled: row.rowData.src !== "set" || row.app.mrxIpc.connected

            function send() { row.app.write(row.rowData, sl.pendingValue) }

            Timer {
                id: gate
                interval: 90
                onTriggered: {
                    if (sl.dirty) {
                        sl.dirty = false
                        sl.send()
                        gate.start()
                    }
                }
            }
            Timer {
                id: settle
                interval: 700
                onTriggered: sl.pendingValue = null
            }

            DsDotSlider {
                id: slider
                x: 0
                width: 160
                anchors.verticalCenter: parent.verticalCenter
                label: row.rowData.title
                keyStep: sl.high > sl.low ? sl.stepSize / (sl.high - sl.low) : 0.05
                value: sl.high > sl.low ? Math.max(0, Math.min(1, (sl.shown - sl.low) / (sl.high - sl.low))) : 0
                onMoved: function(requested) {
                    const raw = sl.low + requested * (sl.high - sl.low)
                    const snapped = Math.max(sl.low, Math.min(sl.high, sl.low + Math.round((raw - sl.low) / sl.stepSize) * sl.stepSize))
                    if (snapped === sl.shown)
                        return
                    sl.pendingValue = snapped
                    if (!sl.live) {
                        if (slider.dragging) {
                            settle.stop() // applied when the button is let go
                        } else {
                            settle.restart()
                            sl.send()
                        }
                        return
                    }
                    settle.restart()
                    if (gate.running) {
                        sl.dirty = true
                    } else {
                        sl.send()
                        gate.start()
                    }
                }
                onReleased: {
                    if (!sl.live && sl.pendingValue !== null) {
                        sl.send()
                        settle.restart()
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                x: 172
                width: 64
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: Math.round(sl.shown) + row.rowData.unit
                color: DsTheme.ink
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textSmall
            }
        }
    }

    Component {
        id: infoControl
        Text {
            textFormat: Text.PlainText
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
            width: 104
            height: 28
            outlined: true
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
                        outlined: true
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
                    outlined: true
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
                    outlined: true
                    visible: sc.isAdd
                    width: 70
                    height: 28
                    label: "ADD"
                    selected: row.app.newCmd.trim() !== "" && row.app.newCombo !== ""
                    onClicked: row.app.addCustom()
                }
            }
            Text {
                textFormat: Text.PlainText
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
                outlined: true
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
                textFormat: Text.PlainText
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
                outlined: true
                visible: !row.rowData.active
                width: 96
                height: 28
                label: row.app.pwFor === row.rowData.ssid ? "JOIN" : "CONNECT"
                onClicked: row.app.joinWifi(row.rowData)
            }
            DsChip {
                outlined: true
                visible: row.rowData.active
                width: 110
                height: 28
                label: "DISCONNECT"
                selected: true
                onClicked: row.app.tools.helper("mrx-network", ["disconnect"])
            }
            DsChip {
                outlined: true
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
                outlined: true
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
                outlined: true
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
                outlined: true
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
            readonly property bool checking: row.app.update.checking === true
            // "14:05  -  branch": shows that a check really ran, even when nothing changed.
            readonly property string checkedInfo: {
                const u = row.app.update
                if (!u.checked) return ""
                return "Checked " + String(u.checked).substring(11, 19) + (u.branch ? "  -  " + u.branch : "")
            }
            Text {
                textFormat: Text.PlainText
                id: updTitle
                y: 12
                text: up.checking ? "Checking for updates..." : up.busy ? "Updating MRX..." : row.app.upd.state === "done" ? "Update complete"
                      : row.app.upd.state === "failed" ? "Update failed"
                      : row.app.update.state === "available" ? row.app.update.behind + " update" + (row.app.update.behind === 1 ? "" : "s") + " available"
                      : row.app.update.state === "current" ? "MRX is up to date"
                      : row.app.update.state === "error" ? "Could not check" : "Not checked yet"
                color: row.app.upd.state === "failed" ? DsTheme.accent : DsTheme.ink
                font.family: DsTheme.sansFamily
                font.pixelSize: DsTheme.textBig
            }
            Text {
                textFormat: Text.PlainText
                y: updTitle.y + updTitle.height + 2
                width: up.width - 250
                text: row.app.upd.message !== "" ? row.app.upd.message + (up.busy ? "  -  " + row.app.upd.percent + "%" : "")
                      : up.checking ? "Asking GitHub"
                      : row.app.update.state === "error" ? row.app.update.message + (row.app.update.branch ? "  -  " + row.app.update.branch : "")
                      : up.checkedInfo !== "" ? up.checkedInfo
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
                    outlined: true
                    visible: !up.busy
                    width: 78
                    height: 30
                    label: up.checking ? "..." : "CHECK"
                    enabled: !up.checking
                    onClicked: {
                        row.app.upd = ({ state: "idle", percent: 0, message: "" })
                        row.app.tools.helper("mrx-update", ["dismiss"])
                        row.app.tools.checkUpdates()
                    }
                }
                DsChip {
                    outlined: true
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
                    outlined: true
                    visible: row.app.upd.state === "done"
                    width: 120
                    height: 30
                    label: "LOG OUT"
                    selected: true
                    onClicked: row.app.mrxIpc.logout()
                }
            }
            // A sliding bar while a check runs; nothing animates otherwise.
            Rectangle {
                visible: up.checking && !up.open
                y: 60
                width: up.width
                height: 3
                radius: 1
                color: DsTheme.surface3
                clip: true
                Rectangle {
                    width: parent.width / 4
                    height: parent.height
                    radius: 1
                    color: DsTheme.accent
                    NumberAnimation on x {
                        running: up.checking && !up.open
                        loops: Animation.Infinite
                        from: -up.width / 4
                        to: up.width
                        duration: 900
                    }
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
                    Behavior on width { NumberAnimation { duration: DsTheme.animate ? 400 : 0; easing.type: Easing.OutCubic } }
                }
            }
            Text {
                textFormat: Text.PlainText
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
