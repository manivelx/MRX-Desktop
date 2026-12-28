pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// One Essential App as a small live card. The same card is used in the panel
// and on the desktop. State that must last (water count, countdown date) goes
// to the store; timers and dice are in memory.
Rectangle {
    id: root

    required property var store
    required property var app          // { id, kind, pinned, data }
    readonly property string kind: app.kind
    readonly property var appData: app.data || ({})
    readonly property string today: Qt.formatDate(new Date(), "yyyy-MM-dd")

    implicitWidth: 150
    implicitHeight: 110
    radius: DsTheme.radiusCard
    color: Qt.alpha(DsTheme.surface, 0.92)
    border.width: 1
    border.color: DsTheme.outline

    // Pomodoro and dice state.
    property int remaining: 25 * 60
    property bool running: false
    property int face: 1

    Timer {
        interval: 1000
        repeat: true
        running: root.running
        onTriggered: {
            root.remaining = Math.max(0, root.remaining - 1)
            if (root.remaining === 0)
                root.running = false
        }
    }

    function daysLeft() {
        const target = appData.target ? new Date(appData.target + "T00:00:00") : null
        if (!target || isNaN(target.getTime()))
            return -1
        return Math.ceil((target.getTime() - Date.now()) / 86400000)
    }
    function shiftTarget(days) {
        const base = appData.target ? new Date(appData.target + "T00:00:00") : new Date()
        base.setDate(base.getDate() + days)
        store.setData(app.id, "target", Qt.formatDate(base, "yyyy-MM-dd"))
    }
    function waterCount() { return appData.day === today ? (appData.count || 0) : 0 }
    function addWater(delta) {
        store.setData(app.id, "day", today)
        store.setData(app.id, "count", Math.max(0, waterCount() + delta))
    }

    Text {
        x: 12
        y: 10
        text: root.kind.toUpperCase()
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.8
    }

    // COUNTDOWN
    Item {
        anchors.fill: parent
        visible: root.kind === "countdown"
        DsDotText {
            x: 12
            y: 34
            pitch: 3
            text: root.daysLeft() < 0 ? "--" : String(root.daysLeft())
        }
        Text {
            x: 12
            y: parent.height - 24
            text: root.daysLeft() < 0 ? "PICK A DATE" : "DAYS LEFT"
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1.4
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            spacing: 4
            DsChip { width: 26; height: 22; label: "-"; onClicked: root.shiftTarget(-1) }
            DsChip { width: 26; height: 22; label: "+"; onClicked: root.shiftTarget(1) }
            DsChip { width: 30; height: 22; label: "+7"; onClicked: root.shiftTarget(7) }
        }
    }

    // POMODORO
    Item {
        anchors.fill: parent
        visible: root.kind === "pomodoro"
        DsDotText {
            x: 12
            y: 34
            pitch: 3
            text: Qt.formatTime(new Date(0, 0, 0, 0, Math.floor(root.remaining / 60), root.remaining % 60), "mm:ss")
        }
        Row {
            x: 12
            y: parent.height - 32
            spacing: 6
            DsChip {
                width: 64; height: 22
                label: root.running ? "PAUSE" : "START"
                selected: root.running
                onClicked: {
                    if (root.remaining === 0)
                        root.remaining = 25 * 60
                    root.running = !root.running
                }
            }
            DsChip {
                width: 56; height: 22
                label: "RESET"
                onClicked: { root.running = false; root.remaining = 25 * 60 }
            }
        }
    }

    // DICE
    Item {
        anchors.fill: parent
        visible: root.kind === "dice"
        Rectangle {
            id: die
            x: 12
            y: 32
            width: 56
            height: 56
            radius: 10
            color: DsTheme.surface2
            border.width: 1
            border.color: DsTheme.outline
            readonly property var pips: ({
                1: [4], 2: [0, 8], 3: [0, 4, 8], 4: [0, 2, 6, 8],
                5: [0, 2, 4, 6, 8], 6: [0, 2, 3, 5, 6, 8]})
            Repeater {
                model: 9
                Rectangle {
                    required property int index
                    x: 10 + (index % 3) * 15 - 4
                    y: 10 + Math.floor(index / 3) * 15 - 4
                    width: 8
                    height: 8
                    radius: 4
                    visible: die.pips[root.face].indexOf(index) >= 0
                    color: root.face === 6 ? DsTheme.accent : DsTheme.ink
                }
            }
            rotation: 0
            Behavior on rotation { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo } }
        }
        DsChip {
            x: 82
            y: 52
            width: 56
            height: 24
            label: "ROLL"
            onClicked: {
                root.face = 1 + Math.floor(Math.random() * 6)
                die.rotation += 90
            }
        }
    }

    // WATER
    Item {
        anchors.fill: parent
        visible: root.kind === "water"
        DsDotText {
            x: 12
            y: 34
            pitch: 3
            text: String(root.waterCount())
        }
        Text {
            x: 12
            y: parent.height - 24
            text: "GLASSES TODAY"
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1.4
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 10
            y: 38
            spacing: 4
            DsChip { width: 26; height: 24; label: "-"; onClicked: root.addWater(-1) }
            DsChip { width: 26; height: 24; label: "+"; selected: true; onClicked: root.addWater(1) }
        }
    }

    // NOTE: the newest captured thought
    Item {
        anchors.fill: parent
        visible: root.kind === "note"
        Text {
            x: 12
            y: 30
            width: parent.width - 24
            height: parent.height - 40
            text: root.store.notes.length > 0 ? root.store.notes[0].text : "Nothing captured yet"
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            color: root.store.notes.length > 0 ? DsTheme.ink : DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
        }
    }
}
