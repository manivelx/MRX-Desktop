pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Essential Space (a vault of captured thoughts) and Essential Apps (small
// live cards you can pin to the desktop), in one panel.
Item {
    id: root
    required property var store
    property var tools: null
    property var ai: null
    property var popupController: null
    property string monitorName: ""
    property var shots: []
    property string buildNote: ""
    property bool showSetup: false
    readonly property int contentTop: tab === 1 ? 138 : 100
    onTabChanged: { viewing = ""; if (tab === 0 && tools) shots = tools.screenshots(30) }
    Component.onCompleted: if (tools) shots = tools.screenshots(30)
    property int tab: 0        // 0 space (notes and screenshots together), 1 apps, 3 ai
    property int appsTab: 0    // 0 yours, 1 build, 2 presets
    property int expandedId: 0
    // The mouse back button (and Escape) leaves the screenshot viewer.
    TapHandler {
        acceptedButtons: Qt.BackButton
        onTapped: { root.viewing = ""; root.confirmDelete = false }
    }
    property string viewing: ""       // url of the screenshot open in the viewer
    property bool confirmDelete: false

    // The list follows the screenshots folder, so a shot taken from the bar, the
    // keyboard or this tab shows up here at once. OCR text is kept as a note.
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onScreenshotsChanged() {
            root.shots = root.tools.screenshots(30)
            if (root.viewing !== "" && !root.shots.some(x => x.url === root.viewing))
                root.viewing = ""
        }
        function onOcrFinished(text) { root.store.addNote("[OCR] " + text) }
    }

    readonly property var kindTitles: ({
        countdown: "Countdown", pomodoro: "Pomodoro", dice: "Dice",
        water: "Water", note: "Quick note"})
    readonly property var kindMeta: ({
        countdown: "STAT · 2×4", pomodoro: "CUSTOM · 4×4", dice: "STAT · 2×2",
        water: "TRACKER · 2×2", note: "NOTE · 2×2"})

    readonly property var kindBlurb: ({
        countdown: "Days left until a date", pomodoro: "Focus and break timer", dice: "Roll a die",
        water: "Count your glasses today", note: "A sticky note on your desktop"})
    readonly property var kindIcons: ({
        countdown: "hourglass", pomodoro: "timer", dice: "dice", water: "drop", note: "note"})

    // The head of every app card, in Yours and in Presets, so both line up the same way:
    // a 44 px badge, a title over one plain line, and room for the buttons on the right.
    component AppHead: Item {
        id: head
        property string kind: ""
        width: parent ? parent.width : 0
        height: 72
        Rectangle {
            x: 14; y: 14
            width: 44; height: 44; radius: 22
            color: Qt.alpha(DsTheme.accent, 0.14)
            DsIcon { anchors.centerIn: parent; size: 20; name: root.kindIcons[head.kind]; color: DsTheme.accent }
        }
        Column {
            x: 72
            anchors.verticalCenter: parent.verticalCenter
            width: head.width - 72 - 120
            spacing: 3
            Text {
                textFormat: Text.PlainText
                width: parent.width; elide: Text.ElideRight
                text: root.kindTitles[head.kind]
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody + 1
                font.weight: Font.DemiBold
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width; elide: Text.ElideRight
                text: root.kindBlurb[head.kind]
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textSmall
            }
        }
    }

    // A screenshot is being carried out of the panel (true), or the drop has finished (false).
    signal dragRunning(bool running)
    function focusInput() { input.forceActiveFocus() }

    // One bordered track with equal-width choices; the picked one is filled. Same look as the
    // segmented controls in MRX Connect.
    component Segmented: Rectangle {
        id: seg
        property var labels: []
        property int current: 0
        signal picked(int index)
        height: 32
        radius: height / 2
        color: DsTheme.surface
        border.width: 1
        border.color: DsTheme.outline
        Row {
            anchors.fill: parent
            anchors.margins: 2
            Repeater {
                model: seg.labels
                delegate: Rectangle {
                    id: cell
                    required property int index
                    required property string modelData
                    width: (seg.width - 4) / seg.labels.length
                    height: parent.height
                    radius: height / 2
                    color: seg.current === index ? DsTheme.ink : (cellArea.containsMouse ? DsTheme.surface3 : "transparent")
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: cell.modelData
                        color: seg.current === cell.index ? DsTheme.surface : DsTheme.ink
                        font.pixelSize: DsTheme.textSmall
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1.2
                    }
                    MouseArea { id: cellArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: seg.picked(cell.index) }
                }
            }
        }
    }

    // Lays over a whole screenshot: a tap opens it, a drag carries it out of the panel as a
    // file (into a browser, a chat, Thunar, ...). The popup stays open while the drag runs, and
    // the card shrinks under the pointer so the drag reads as picking it up.
    component ShotDrag: Item {
        id: sd
        property string url: ""
        property Item visual: parent
        readonly property bool dragging: dragHandler.active
        readonly property bool hovered: hover.hovered
        signal tapped()
        anchors.fill: parent
        Drag.dragType: Drag.Automatic
        Drag.active: dragHandler.active
        Drag.supportedActions: Qt.CopyAction
        Drag.proposedAction: Qt.CopyAction
        Drag.hotSpot: Qt.point(width / 2, height / 2)
        Drag.mimeData: ({ "text/uri-list": sd.url + "\r\n", "text/plain": decodeURIComponent(String(sd.url).replace("file://", "")) })
        // The picture that follows the pointer is a snapshot of the card, taken on hover.
        property bool grabbed: false
        function grab() {
            if (grabbed || !visual) return
            grabbed = true
            visual.grabToImage(function(result) { sd.Drag.imageSource = result.url }, Qt.size(Math.min(width, 320), Math.min(height, 200)))
        }
        HoverHandler {
            id: hover
            cursorShape: dragHandler.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onHoveredChanged: if (hovered) sd.grab()
        }
        TapHandler { onTapped: sd.tapped() }
        DragHandler {
            id: dragHandler
            target: null
            // The panel is held open from the first move. It is let go when the drop finishes (below),
            // not when the handler loses the pointer to the native drag, which happens at once.
            onActiveChanged: if (active) root.dragRunning(true)
        }
        Drag.onDragFinished: root.dragRunning(false)
    }

    DsDotText {
        x: 14
        y: 20
        pitch: 2.6
        text: root.tab === 0 ? "ESSENTIAL SPACE" : (root.tab === 3 ? "ASSISTANT" : "ESSENTIAL APPS")
    }
    Text {
        textFormat: Text.PlainText
        anchors.right: parent.right
        anchors.rightMargin: 16
        y: 24
        text: root.tab === 0 ? (root.store.notes.length + root.shots.length) + " SAVED" : (root.tab === 3 ? (root.ai && root.ai.configured ? root.ai.model.toUpperCase() : "NOT SET UP") : root.store.apps.length + " BUILT")
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }

    Segmented {
        x: 14
        y: 56
        width: parent.width - 28
        labels: ["SPACE", "AI", "APPS"]
        current: root.tab === 0 ? 0 : (root.tab === 3 ? 1 : 2)
        onPicked: (i) => {
            root.tab = i === 0 ? 0 : (i === 1 ? 3 : 1)
            input.text = ""
            if (i === 1 && root.ai && !root.ai.configured) root.showSetup = true
        }
    }
    // Apps sub-tabs: small text tabs with an underline, so they read as one level below the main control.
    Row {
        visible: root.tab === 1
        x: 14
        y: 98
        width: parent.width - 28
        Repeater {
            model: ["YOURS", "BUILD", "PRESETS"]
            delegate: Item {
                id: sub
                required property int index
                required property string modelData
                width: (parent.width) / 3
                height: 30
                Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -2
                    text: sub.modelData
                    color: root.appsTab === sub.index ? DsTheme.ink : DsTheme.inkFaint
                    font.pixelSize: DsTheme.textSmall
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.6
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width - 24
                    height: 2
                    radius: 1
                    color: root.appsTab === sub.index ? DsTheme.accent : "transparent"
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.appsTab = sub.index }
            }
        }
    }

    // SPACE: captured thoughts, newest first; typing in the box filters them.
    ListView {
        id: notesList
        visible: root.tab === 0 && root.viewing === ""
        x: 6
        y: 94
        width: parent.width - 12
        height: parent.height - 94 - 70 - 132
        clip: true
        // Room around the cards: the hover enlarge stays inside the list instead of being cut off.
        topMargin: 8
        bottomMargin: 8
        leftMargin: 8
        rightMargin: 8
        spacing: 10
        boundsBehavior: Flickable.StopAtBounds
        // The wheel moves about three cards' worth of a notch instead of the slow default.
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (ev) => {
                const top = -notesList.topMargin
                const max = Math.max(top, notesList.contentHeight + notesList.bottomMargin - notesList.height)
                notesList.contentY = Math.max(top, Math.min(max, notesList.contentY - ev.angleDelta.y * 1.8))
            }
        }
        // Notes and screenshots in one feed, newest first. Typing filters the notes; a screenshot
        // stays unless the text is something else than part of the word "screenshot".
        model: {
            root.store.notes
            const q = input.text.trim().toLowerCase()
            const items = root.store.searchNotes(input.text).map(n => ({ kind: "note", id: n.id, text: n.text, created: n.created }))
            if (q === "" || "screenshot".indexOf(q) >= 0)
                root.shots.forEach(x => items.push({ kind: "shot", id: 0, url: x.url, name: x.name, created: x.modified }))
            items.sort((a, b) => b.created - a.created)
            return items
        }
        delegate: Rectangle {
            id: noteRow
            required property var modelData
            width: notesList.width - notesList.leftMargin - notesList.rightMargin
            readonly property bool isShot: modelData.kind === "shot"
            height: isShot ? 118 + 28 : noteText.implicitHeight + 40
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Image {
                visible: noteRow.isShot
                anchors.fill: parent
                anchors.margins: 6
                anchors.bottomMargin: 26
                source: noteRow.isShot ? noteRow.modelData.url : ""
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(640, 360)
            }
            scale: shotDrag.dragging ? 0.94 : (shotDrag.hovered ? 1.03 : 1)
            z: shotDrag.hovered || shotDrag.dragging ? 2 : 0
            opacity: shotDrag.dragging ? 0.75 : 1
            Behavior on scale { NumberAnimation { duration: DsTheme.animate ? 180 : 0; easing.type: Easing.OutBack; easing.overshoot: 1.4 } }
            Behavior on opacity { NumberAnimation { duration: DsTheme.animate ? 140 : 0 } }
            border.width: shotDrag.dragging || shotDrag.hovered ? 1 : 0
            border.color: DsTheme.accent
            ShotDrag {
                id: shotDrag
                enabled: noteRow.isShot
                visible: noteRow.isShot
                url: noteRow.isShot ? noteRow.modelData.url : ""
                onTapped: { root.confirmDelete = false; root.viewing = noteRow.modelData.url }
            }
            Text {
                id: noteText
                visible: !noteRow.isShot
                x: 14
                y: 12
                width: parent.width - 60
                text: noteRow.isShot ? "" : (noteRow.modelData.text || "")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody
            }
            Text {
                textFormat: Text.PlainText
                x: noteRow.isShot ? 14 : parent.width - width - 14
                y: parent.height - 20
                text: (noteRow.isShot ? "SCREENSHOT  ·  " : "") + Qt.formatDateTime(new Date(noteRow.modelData.created * 1000), "d MMM  HH:mm").toUpperCase()
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.2
            }
            DsChip {
                visible: !noteRow.isShot
                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 10
                width: 26
                height: 26
                label: "×"
                onClicked: root.store.removeNote(noteRow.modelData.id)
            }
        }
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            visible: notesList.count === 0
            text: input.text.length > 0 ? "NOTHING MATCHES" : "CAPTURE YOUR FIRST THOUGHT"
            color: DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
            font.letterSpacing: 2
        }
    }

    // The viewer: one screenshot large, with the actions that matter.
    Item {
        id: viewer
        visible: root.tab === 0 && root.viewing !== ""
        x: 14
        y: 100
        width: parent.width - 28
        height: parent.height - 100 - 14
        Rectangle {
            width: parent.width
            height: parent.height - 40
            radius: 10
            color: DsTheme.surface2
            clip: true
            Image {
                anchors.fill: parent
                anchors.margins: 6
                source: root.viewing
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                sourceSize: Qt.size(1280, 800)
            }
            ShotDrag {
                url: root.viewing
                visual: parent
                scale: dragging ? 0.96 : 1
                Behavior on scale { NumberAnimation { duration: DsTheme.animate ? 160 : 0; easing.type: Easing.OutCubic } }
            }
        }
        Row {
            y: parent.height - 30
            spacing: 8
            DsChip { width: 64; height: 28; label: "BACK"; onClicked: { root.viewing = ""; root.confirmDelete = false } }
            DsChip { width: 64; height: 28; label: "COPY"; onClicked: if (root.tools) root.tools.copyScreenshot(root.viewing) }
            DsChip { width: 64; height: 28; label: "OPEN"; onClicked: if (root.tools) root.tools.openScreenshot(root.viewing) }
            DsChip {
                width: 84; height: 28
                label: root.confirmDelete ? "SURE?" : "DELETE"
                selected: root.confirmDelete
                onClicked: {
                    if (!root.confirmDelete) { root.confirmDelete = true; return }
                    if (root.tools && root.tools.deleteScreenshot(root.viewing)) {
                        root.viewing = ""
                        root.shots = root.tools.screenshots(30)
                    }
                    root.confirmDelete = false
                }
            }
        }
    }

    // APPS: yours
    ListView {
        id: appsList
        visible: root.tab === 1 && root.appsTab === 0
        boundsBehavior: Flickable.StopAtBounds
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (ev) => {
                const max = Math.max(0, appsList.contentHeight - appsList.height)
                appsList.contentY = Math.max(0, Math.min(max, appsList.contentY - ev.angleDelta.y * 1.8))
            }
        }
        x: 14
        y: root.contentTop
        width: parent.width - 28
        height: parent.height - root.contentTop - 70
        clip: true
        spacing: 6
        model: {
            root.store.apps
            const q = input.text.toLowerCase()
            return root.store.apps.filter(a => q === "" || root.kindTitles[a.kind].toLowerCase().indexOf(q) >= 0)
        }
        delegate: Rectangle {
            id: appRow
            required property var modelData
            readonly property bool expanded: root.expandedId === modelData.id
            width: appsList.width
            height: expanded ? 72 + 124 : 72
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            clip: true
            Behavior on height { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo } }

            AppHead { kind: appRow.modelData.kind }
            MouseArea {
                width: parent.width - 120
                height: 72
                cursorShape: Qt.PointingHandCursor
                onClicked: root.expandedId = appRow.expanded ? 0 : appRow.modelData.id
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 14
                y: 19
                spacing: 8
                Repeater {
                    model: [{ icon: "pin", act: "pin" }, { icon: "trash", act: "remove" }]
                    delegate: Rectangle {
                        id: iconBtn
                        required property var modelData
                        readonly property bool on: modelData.act === "pin" && appRow.modelData.pinned
                        width: 34; height: 34; radius: 17
                        color: on ? DsTheme.accent : (ib.containsMouse ? DsTheme.surface3 : DsTheme.surface)
                        Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                        DsIcon { anchors.centerIn: parent; size: 16; name: iconBtn.modelData.icon; color: iconBtn.on ? DsTheme.accentInk : DsTheme.ink }
                        MouseArea {
                            id: ib
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: iconBtn.modelData.act === "pin"
                                       ? root.store.setPinned(appRow.modelData.id, !appRow.modelData.pinned)
                                       : root.store.removeApp(appRow.modelData.id)
                        }
                    }
                }
            }
            DsEssentialApp {
                x: 14
                y: 76
                width: parent.width - 28
                height: 110
                store: root.store
                app: appRow.modelData
                visible: appRow.expanded
            }
        }
        Text {
            anchors.centerIn: parent
            visible: appsList.count === 0
            text: "NONE YET · OPEN PRESETS"
            color: DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
            font.letterSpacing: 2
        }
    }

    // APPS: presets to add. Same card as Yours, with an Add button where Yours has its icons.
    Column {
        visible: root.tab === 1 && root.appsTab === 2
        x: 14
        y: root.contentTop
        width: parent.width - 28
        spacing: 8
        Repeater {
            model: ["countdown", "pomodoro", "dice", "water", "note"]
            delegate: Rectangle {
                id: preset
                required property string modelData
                width: parent.width
                height: 72
                radius: DsTheme.radiusChip
                color: DsTheme.surface2
                AppHead { kind: preset.modelData }
                Rectangle {
                    id: addBtn
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: 76; height: 34; radius: 17
                    color: addArea.containsMouse ? DsTheme.accent : "transparent"
                    border.width: 1
                    border.color: addArea.containsMouse ? DsTheme.accent : DsTheme.outline
                    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                    Row {
                        anchors.centerIn: parent
                        spacing: 6
                        DsIcon { anchors.verticalCenter: parent.verticalCenter; size: 14; name: "plus"; color: addArea.containsMouse ? DsTheme.accentInk : DsTheme.ink }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Add"
                            color: addArea.containsMouse ? DsTheme.accentInk : DsTheme.ink
                            font.pixelSize: DsTheme.textSmall
                            font.weight: Font.DemiBold
                        }
                    }
                    MouseArea {
                        id: addArea
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const id = root.store.addApp(preset.modelData)
                            if (id > 0) { root.appsTab = 0; root.expandedId = id }
                        }
                    }
                }
            }
        }
    }

    function kindFromWords(text) {
        const t = text.toLowerCase()
        const rules = [
            ["pomodoro", /pomodoro|focus|study|work session|timer|break/],
            ["countdown", /count|days? (until|left|to)|until|deadline|exam|birthday|launch/],
            ["dice", /dice|die|random|roll|coin|luck/],
            ["water", /water|drink|hydrat|glass/],
            ["note", /note|memo|remind|todo|list|jot/]
        ]
        for (const r of rules)
            if (r[1].test(t))
                return r[0]
        return ""
    }
    function finishBuild(kind) {
        if (!kind) {
            buildNote = "I could not tell which app that is. Try: countdown, pomodoro, dice, water or note."
            return
        }
        const id = store.addApp(kind)
        if (id > 0) {
            buildNote = "Added " + kindTitles[kind] + "."
            input.text = ""
            appsTab = 0
            expandedId = id
        } else {
            buildNote = "The apps list is full."
        }
    }
    function buildFrom(text) {
        buildNote = ""
        const local = kindFromWords(text)
        if (local || !ai || !ai.configured) {
            finishBuild(local)
            return
        }
        // Not obvious from the words: ask the model to choose one of the five.
        buildNote = "Asking the model…"
        ai.suggest("Pick the single best match for this request from exactly these words: countdown, pomodoro, dice, water, note. "
                   + "Reply with that one word only. Request: " + text)
    }
    Connections {
        target: root.ai
        ignoreUnknownSignals: true
        function onSuggestion(text) {
            if (root.tab !== 1 || root.appsTab !== 1)
                return
            root.finishBuild(root.kindFromWords(text))
        }
    }

    // SPACE: quick actions, as in the original's capture grid.
    Grid {
        visible: root.tab === 0 && root.viewing === ""
        x: 14
        y: parent.height - 56 - 8 - 116
        width: parent.width - 28
        columns: 3
        spacing: 6
        Repeater {
            model: [
                { name: "Note", icon: "essential", act: "note" },
                { name: "Clip", icon: "clipboard", act: "clip" },
                { name: "Snip", icon: "screenshot", act: "snip" },
                { name: "OCR", icon: "update", act: "ocr" },
                { name: "Rec", icon: "record", act: "rec" },
                { name: "Screen", icon: "panel", act: "screen" }
            ]
            delegate: Rectangle {
                id: quick
                required property var modelData
                width: (parent.width - 12) / 3
                height: 55
                radius: DsTheme.radiusChip
                color: quickArea.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Column {
                    anchors.centerIn: parent
                    spacing: 5
                    DsIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: 16
                        name: quick.modelData.icon
                        color: quick.modelData.act === "rec" && root.tools && root.tools.quick.recording ? DsTheme.accent : DsTheme.ink
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: quick.modelData.name
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textSmall
                    }
                }
                MouseArea {
                    id: quickArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        switch (quick.modelData.act) {
                        case "note": input.forceActiveFocus(); break
                        case "clip": if (root.popupController) root.popupController.showRequested("clipboard", root.monitorName); break
                        case "snip": if (root.popupController) root.popupController.takeScreenshot(true); break
                        case "screen": if (root.popupController) root.popupController.takeScreenshot(false); break
                        case "ocr": if (root.tools) root.tools.runOcr(); break
                        case "rec": if (root.tools) root.tools.toggleRecording(); break
                        }
                    }
                }
            }
        }
    }

    // BUILD: describe an app in words.
    Item {
        visible: root.tab === 1 && root.appsTab === 1
        x: 14
        y: root.contentTop
        width: parent.width - 28
        height: parent.height - root.contentTop - 70
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: "Describe a small live card for your desktop, such as \"25 minute focus timer\" or \"days until my exam\". "
                  + (root.ai && root.ai.configured ? "Your model picks the closest app when the words alone are not clear."
                                                    : "Set up an AI model in the AI tab for looser descriptions.")
            wrapMode: Text.Wrap
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textSmall
        }
        Text {
            textFormat: Text.PlainText
            y: 70
            width: parent.width
            text: root.buildNote
            wrapMode: Text.Wrap
            color: DsTheme.ink
            font.pixelSize: DsTheme.textBody
        }
    }

    // AI: provider setup and the conversation.
    Item {
        id: aiView
        visible: root.tab === 3
        x: 14
        y: 100
        width: parent.width - 28
        height: parent.height - 100 - 70
        property string provider: root.ai ? root.ai.provider : "ollama"

        component Field: Rectangle {
            id: field
            property alias text: edit.text
            property string hint: ""
            property bool secret: false
            width: parent.width
            height: 34
            radius: 17
            color: DsTheme.surface2
            border.width: 1
            border.color: edit.activeFocus ? DsTheme.accent : DsTheme.outline
            TextInput {
                id: edit
                x: 14
                width: parent.width - 28
                anchors.verticalCenter: parent.verticalCenter
                color: DsTheme.ink
                selectionColor: DsTheme.accent
                font.pixelSize: DsTheme.textSmall
                echoMode: field.secret ? TextInput.Password : TextInput.Normal
                clip: true
                Text {
                    textFormat: Text.PlainText
                    visible: edit.text.length === 0
                    text: field.hint
                    color: DsTheme.inkFaint
                    font.pixelSize: DsTheme.textSmall
                }
            }
        }

        Column {
            id: setup
            visible: root.showSetup
            width: parent.width
            spacing: 8
            Row {
                spacing: 8
                Repeater {
                    // Local only, as chosen. A cloud provider shows up only if one was set up before.
                    model: root.ai && root.ai.provider !== "ollama"
                           ? [{ id: "ollama", name: "LOCAL" }, { id: "openai", name: "OPENAI-STYLE" }, { id: "anthropic", name: "ANTHROPIC" }]
                           : [{ id: "ollama", name: "LOCAL" }]
                    delegate: DsChip {
                        required property var modelData
                        width: 112; height: 28; label: modelData.name
                        selected: aiView.provider === modelData.id
                        onClicked: {
                            aiView.provider = modelData.id
                            baseField.text = root.ai ? root.ai.defaultBase(modelData.id) : ""
                            if (modelData.id === "ollama" && root.ai)
                                root.ai.refreshLocalModels()
                        }
                    }
                }
            }
            Field { id: modelField; hint: root.ai && root.ai.provider !== "ollama" ? "Model, e.g. gpt-4o-mini" : "Model on this computer, e.g. llama3.2"; text: root.ai ? root.ai.model : "" }
            Flow {
                visible: aiView.provider === "ollama" && root.ai && root.ai.localModels.length > 0
                width: parent.width
                spacing: 6
                Repeater {
                    model: root.ai ? root.ai.localModels : []
                    delegate: DsChip {
                        required property string modelData
                        height: 24; width: Math.min(160, modelData.length * 7 + 22); label: modelData
                        onClicked: modelField.text = modelData
                    }
                }
            }
            Field { id: baseField; hint: "Address"; text: root.ai ? (root.ai.baseUrl || root.ai.defaultBase(aiView.provider)) : "" }
            Field {
                id: keyField
                visible: aiView.provider !== "ollama"
                secret: true
                hint: root.ai && root.ai.hasKey ? "Key saved. Leave empty to keep it." : "API key"
            }
            Text {
                width: parent.width
                visible: aiView.provider !== "ollama"
                text: "The key is stored only in your own account, in a file only you can read, and is sent only to the address above."
                wrapMode: Text.Wrap
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textMicro
            }
            Row {
                spacing: 8
                DsChip {
                    width: 90; height: 28; label: "SAVE"; selected: true
                    onClicked: {
                        root.ai.save(aiView.provider, modelField.text, baseField.text, keyField.text)
                        keyField.text = ""
                        root.showSetup = !root.ai.configured
                    }
                }
                DsChip {
                    width: 90; height: 28; label: "FORGET KEY"; visible: root.ai && root.ai.hasKey
                    onClicked: root.ai.forgetKey()
                }
                DsChip { width: 70; height: 28; label: "CLOSE"; visible: root.ai && root.ai.configured; onClicked: root.showSetup = false }
            }
        }

        // The conversation.
        ListView {
            id: chat
            visible: !root.showSetup
            width: parent.width
            height: parent.height - 34
            clip: true
            spacing: 8
            model: root.ai ? root.ai.history : []
            onCountChanged: positionViewAtEnd()
            delegate: Item {
                id: bubble
                required property var modelData
                readonly property bool mine: modelData.role === "user"
                width: chat.width
                height: bubbleBody.height
                Rectangle {
                    id: bubbleBody
                    x: bubble.mine ? parent.width - width : 0
                    width: Math.min(parent.width * 0.9, bubbleText.implicitWidth + 28)
                    height: bubbleText.implicitHeight + 22
                    radius: DsTheme.radiusChip
                    color: bubble.mine ? DsTheme.accent : DsTheme.surface2
                    Text {
                        id: bubbleText
                        x: 14
                        y: 11
                        width: Math.min(chat.width * 0.9 - 28, implicitWidth)
                        text: bubble.modelData.text
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: bubble.mine ? DsTheme.accentInk : DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                visible: chat.count === 0 && !(root.ai && root.ai.busy)
                width: parent.width - 40
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.ai && root.ai.configured ? "ASK ANYTHING" : "SET UP A MODEL TO BEGIN"
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textSmall
                font.letterSpacing: 2
            }
        }
        Row {
            y: parent.height - 28
            spacing: 8
            visible: !root.showSetup
            DsChip { width: 70; height: 26; label: "SETUP"; onClicked: root.showSetup = true }
            DsChip { width: 70; height: 26; label: "CLEAR"; onClicked: root.ai.clear() }
            DsChip { width: 70; height: 26; label: "STOP"; visible: root.ai && root.ai.busy; onClicked: root.ai.cancel() }
            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                width: 160
                text: root.ai && root.ai.busy ? "THINKING…" : (root.ai ? root.ai.error : "")
                elide: Text.ElideRight
                color: root.ai && root.ai.busy ? DsTheme.inkDim : DsTheme.accent
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1
            }
        }
    }

    // The one input: capture on Enter in Space, filter in Apps.
    Rectangle {
        visible: !(root.tab === 1 && root.appsTab === 2) && !(root.tab === 0 && root.viewing !== "")
        x: 14
        y: parent.height - 56
        width: parent.width - 28
        height: 40
        radius: 20
        color: DsTheme.surface2
        border.width: 1
        border.color: input.activeFocus ? DsTheme.accent : DsTheme.outline
        Behavior on border.color { ColorAnimation { duration: DsTheme.motionFast } }
        Rectangle {
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            width: 8
            height: 8
            radius: 4
            color: DsTheme.accent
        }
        TextInput {
            id: input
            x: 34
            width: parent.width - 34 - 52
            anchors.verticalCenter: parent.verticalCenter
            color: DsTheme.ink
            selectionColor: DsTheme.accent
            font.pixelSize: DsTheme.textBody
            clip: true
            maximumLength: 500
            onAccepted: {
                if (text.trim().length === 0)
                    return
                if (root.tab === 0) {
                    root.store.addNote(text)
                    text = ""
                } else if (root.tab === 3 && root.ai) {
                    if (!root.ai.busy) {
                        root.ai.ask(text)
                        text = ""
                    }
                } else if (root.tab === 1 && root.appsTab === 1) {
                    root.buildFrom(text)
                }
            }
            Text {
                textFormat: Text.PlainText
                visible: input.text.length === 0
                text: root.tab === 0 ? "Capture a thought, or type to search" : (root.tab === 3 ? "Ask anything" : (root.tab === 1 && root.appsTab === 1 ? "Describe the app you want" : "Filter your apps"))
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textBody
            }
        }
        DsChip {
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            width: 40
            height: 28
            visible: root.tab === 0 || root.tab === 3 || (root.tab === 1 && root.appsTab === 1)
            label: "↵"
            onClicked: input.accepted()
        }
    }
}
