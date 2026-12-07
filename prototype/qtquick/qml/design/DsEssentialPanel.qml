pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Essential Space (a vault of captured thoughts) and Essential Apps (small
// live cards you can pin to the desktop), in one panel.
Item {
    id: root
    required property var store
    property var tools: null
    property var shots: []
    onTabChanged: if (tab === 2 && tools) shots = tools.screenshots(30)
    property int tab: 0        // 0 space, 1 apps
    property int appsTab: 0    // 0 yours, 1 presets
    property int expandedId: 0

    readonly property var kindTitles: ({
        countdown: "Countdown", pomodoro: "Pomodoro", dice: "Dice",
        water: "Water", note: "Quick note"})
    readonly property var kindMeta: ({
        countdown: "STAT · 2×4", pomodoro: "CUSTOM · 4×4", dice: "STAT · 2×2",
        water: "TRACKER · 2×2", note: "NOTE · 2×2"})

    function focusInput() { input.forceActiveFocus() }

    DsDotText {
        x: 14
        y: 20
        pitch: 2.6
        text: root.tab === 0 ? "ESSENTIAL SPACE" : (root.tab === 2 ? "SCREENSHOTS" : "ESSENTIAL APPS")
    }
    Text {
        anchors.right: parent.right
        anchors.rightMargin: 16
        y: 24
        text: root.tab === 0 ? root.store.notes.length + " SAVED" : (root.tab === 2 ? root.shots.length + " SHOTS" : root.store.apps.length + " BUILT")
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }

    Row {
        x: 14
        y: 58
        spacing: 8
        DsChip {
            width: 76; height: 30; label: "SPACE"; selected: root.tab === 0
            onClicked: { root.tab = 0; input.text = "" }
        }
        DsChip {
            width: 76; height: 30; label: "APPS"; selected: root.tab === 1
            onClicked: { root.tab = 1; input.text = "" }
        }
        DsChip {
            width: 76; height: 30; label: "SHOTS"; selected: root.tab === 2
            onClicked: { root.tab = 2; input.text = "" }
        }
        Item { width: 12; height: 1; visible: root.tab === 1 }
        DsChip {
            visible: root.tab === 1
            width: 66; height: 30; label: "YOURS"; selected: root.appsTab === 0
            onClicked: root.appsTab = 0
        }
        DsChip {
            visible: root.tab === 1
            width: 76; height: 30; label: "PRESETS"; selected: root.appsTab === 1
            onClicked: root.appsTab = 1
        }
    }

    // SPACE: captured thoughts, newest first; typing in the box filters them.
    ListView {
        id: notesList
        visible: root.tab === 0
        x: 14
        y: 100
        width: parent.width - 28
        height: parent.height - 100 - 70
        clip: true
        spacing: 6
        model: { root.store.notes; return root.store.searchNotes(input.text) }
        delegate: Rectangle {
            id: noteRow
            required property var modelData
            width: notesList.width
            height: noteText.implicitHeight + 34
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            Text {
                id: noteText
                x: 14
                y: 10
                width: parent.width - 56
                text: noteRow.modelData.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: DsTheme.ink
                font.pixelSize: DsTheme.textBody
            }
            Text {
                x: 14
                y: parent.height - 18
                text: Qt.formatDateTime(new Date(noteRow.modelData.created * 1000), "d MMM  HH:mm").toUpperCase()
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.2
            }
            DsChip {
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
            anchors.centerIn: parent
            visible: notesList.count === 0
            text: input.text.length > 0 ? "NOTHING MATCHES" : "CAPTURE YOUR FIRST THOUGHT"
            color: DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
            font.letterSpacing: 2
        }
    }

    // SHOTS: recent screenshots. Drag one out to drop it into any app, click to open.
    Flickable {
        id: shotsView
        visible: root.tab === 2
        x: 14
        y: 100
        width: parent.width - 28
        height: parent.height - 100 - 70
        contentHeight: shotsGrid.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Grid {
            id: shotsGrid
            columns: 3
            spacing: 8
            Repeater {
                model: root.shots
                delegate: Item {
                    id: shot
                    required property var modelData
                    width: (shotsView.width - 16) / 3
                    height: width * 0.66
                    Rectangle {
                        id: card
                        width: shot.width
                        height: shot.height
                        radius: 10
                        color: DsTheme.surface2
                        clip: true
                        Drag.active: shotMouse.drag.active
                        Drag.dragType: Drag.Automatic
                        Drag.supportedActions: Qt.CopyAction
                        Drag.mimeData: ({ "text/uri-list": shot.modelData.url })
                        Image {
                            anchors.fill: parent
                            source: shot.modelData.url
                            asynchronous: true
                            fillMode: Image.PreserveAspectCrop
                            sourceSize: Qt.size(240, 160)
                        }
                        MouseArea {
                            id: shotMouse
                            anchors.fill: parent
                            drag.target: card
                            cursorShape: Qt.OpenHandCursor
                            onClicked: Qt.openUrlExternally(shot.modelData.url)
                            onReleased: { card.x = 0; card.y = 0 }
                        }
                    }
                }
            }
        }
        Text {
            anchors.centerIn: parent
            visible: root.shots.length === 0
            text: "NO SCREENSHOTS YET"
            color: DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
            font.letterSpacing: 2
        }
    }

    // APPS: yours
    ListView {
        id: appsList
        visible: root.tab === 1 && root.appsTab === 0
        x: 14
        y: 100
        width: parent.width - 28
        height: parent.height - 100 - 70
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
            height: expanded ? 62 + 118 : 62
            radius: DsTheme.radiusChip
            color: DsTheme.surface2
            clip: true
            Behavior on height { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo } }

            Rectangle {
                x: 14
                y: 14
                width: 34
                height: 34
                radius: 17
                color: DsTheme.surface3
                Text {
                    anchors.centerIn: parent
                    text: root.kindTitles[appRow.modelData.kind].charAt(0)
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBody
                    font.weight: Font.DemiBold
                }
            }
            Column {
                x: 60
                y: 12
                Text {
                    text: root.kindTitles[appRow.modelData.kind]
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBody
                }
                Text {
                    text: root.kindMeta[appRow.modelData.kind]
                    color: DsTheme.inkFaint
                    font.pixelSize: DsTheme.textMicro
                    font.letterSpacing: 1.2
                }
            }
            MouseArea {
                width: parent.width - 120
                height: 62
                cursorShape: Qt.PointingHandCursor
                onClicked: root.expandedId = appRow.expanded ? 0 : appRow.modelData.id
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 12
                y: 16
                spacing: 6
                DsChip {
                    width: 54; height: 28
                    label: appRow.modelData.pinned ? "PINNED" : "PIN"
                    selected: appRow.modelData.pinned
                    onClicked: root.store.setPinned(appRow.modelData.id, !appRow.modelData.pinned)
                }
                DsChip {
                    width: 28; height: 28; label: "×"
                    onClicked: root.store.removeApp(appRow.modelData.id)
                }
            }
            DsEssentialApp {
                x: 14
                y: 66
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

    // APPS: presets to add
    Column {
        visible: root.tab === 1 && root.appsTab === 1
        x: 14
        y: 100
        width: parent.width - 28
        spacing: 6
        Repeater {
            model: ["countdown", "pomodoro", "dice", "water", "note"]
            delegate: Rectangle {
                id: preset
                required property string modelData
                width: parent.width
                height: 56
                radius: DsTheme.radiusChip
                color: DsTheme.surface2
                Column {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    Text { text: root.kindTitles[preset.modelData]; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
                    Text {
                        text: root.kindMeta[preset.modelData]
                        color: DsTheme.inkFaint
                        font.pixelSize: DsTheme.textMicro
                        font.letterSpacing: 1.2
                    }
                }
                DsChip {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60; height: 28; label: "ADD"
                    onClicked: {
                        const id = root.store.addApp(preset.modelData)
                        if (id > 0) { root.appsTab = 0; root.expandedId = id }
                    }
                }
            }
        }
    }

    // The one input: capture on Enter in Space, filter in Apps.
    Rectangle {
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
                if (root.tab === 0 && text.trim().length > 0) {
                    root.store.addNote(text)
                    text = ""
                }
            }
            Text {
                visible: input.text.length === 0
                text: root.tab === 0 ? "Capture a thought, or type to search" : "Filter your apps"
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
            visible: root.tab === 0
            label: "↵"
            onClicked: input.accepted()
        }
    }
}
