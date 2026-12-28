pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import MRX.Probe 1.0

// Notification centre: grouped by app, newest first. Each card shows the app icon, summary,
// body (click to expand), when it arrived, a dismiss cross and - while the sender is still
// waiting - its action buttons. Do Not Disturb and Clear all sit on top, as in the original.
Item {
    id: root
    required property var mrxIpc
    readonly property var history: mrxIpc.notificationHistory
    readonly property var live: mrxIpc.notifications
    property var expanded: ({})
    property int tick: 0

    Timer {
        interval: 30000
        running: root.visible && Window.window !== null && Window.window.visible
        repeat: true
        onTriggered: root.tick++
    }

    function ago(stamp) {
        root.tick
        if (!stamp) return ""
        const m = Math.floor((Date.now() - stamp) / 60000)
        if (m < 1) return "now"
        if (m < 60) return m + " min"
        const h = Math.floor(m / 60)
        return h < 24 ? h + " h" : Math.floor(h / 24) + " d"
    }
    function isLive(id) {
        for (let i = 0; i < live.length; ++i) if (live[i].id === id) return true
        return false
    }
    function actionsOf(entry) {
        const flat = entry.actions || []
        const out = []
        for (let i = 0; i + 1 < flat.length; i += 2)
            if (flat[i] !== "default") out.push({ key: flat[i], label: flat[i + 1] })
        return out.slice(0, 3)
    }
    // Flat list: a header per app, then its cards (newest first inside, newest app first).
    readonly property var items: {
        const groups = {}
        const order = []
        const list = history.slice().reverse()
        for (const n of list) {
            const app = n.app || "Notification"
            if (!groups[app]) { groups[app] = []; order.push(app) }
            groups[app].push(n)
        }
        const out = []
        for (const app of order) {
            out.push({ header: true, app: app, count: groups[app].length })
            for (const n of groups[app]) out.push({ header: false, n: n })
        }
        return out
    }

    DsDotText {
        x: 14
        y: 16
        pitch: 2.6
        text: "ALERTS"
    }
    Text {
        x: 14 + 6 * 18
        y: 21
        visible: root.history.length > 0
        text: root.history.length
        color: DsTheme.accent
        font.family: DsTheme.monoFamily
        font.pixelSize: DsTheme.textSmall
    }
    Text {
        anchors.right: parent.right
        anchors.rightMargin: 70
        y: 20
        text: root.mrxIpc.doNotDisturb ? "QUIET" : "ON"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }
    DsToggle {
        anchors.right: parent.right
        anchors.rightMargin: 14
        y: 16
        label: "Do not disturb"
        checked: root.mrxIpc.doNotDisturb
        onToggled: requested => root.mrxIpc.doNotDisturb = requested
    }

    ListView {
        id: list
        x: 12
        y: 54
        width: parent.width - 24
        height: parent.height - 54 - 52
        clip: true
        spacing: 6
        model: root.items
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: cell
            required property var modelData
            readonly property bool isHeader: modelData.header
            readonly property var n: modelData.n
            readonly property bool open: !isHeader && root.expanded[n.id] === true
            readonly property var acts: !isHeader && root.isLive(n.id) ? root.actionsOf(n) : []
            width: list.width
            height: isHeader ? 30 : card.height

            // ---- group header ----
            Item {
                visible: cell.isHeader
                anchors.fill: parent
                DsAppIcon {
                    x: 4
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    icon: cell.isHeader ? String(cell.modelData.app).toLowerCase() : ""
                    fallback: cell.isHeader ? String(cell.modelData.app) : "?"
                }
                Text {
                    x: 28
                    anchors.verticalCenter: parent.verticalCenter
                    text: cell.isHeader ? String(cell.modelData.app).toUpperCase() + "   " + cell.modelData.count : ""
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textMicro
                    font.letterSpacing: 1.8
                }
                DsChip {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 64
                    height: 22
                    label: "CLEAR"
                    onClicked: root.mrxIpc.removeAppFromHistory(cell.modelData.app)
                }
            }

            // ---- card ----
            Rectangle {
                id: card
                visible: !cell.isHeader
                width: parent.width
                height: cell.isHeader ? 0 : Math.max(62, 14 + textCol.height + (cell.acts.length > 0 ? 34 : 0))
                radius: DsTheme.radiusChip
                color: cardArea.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                Behavior on height { NumberAnimation { duration: DsTheme.animate ? 140 : 0; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

                MouseArea {
                    id: cardArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const e = Object.assign({}, root.expanded)
                        e[cell.n.id] = !cell.open
                        root.expanded = e
                    }
                }
                DsAppIcon {
                    x: 12
                    y: 14
                    width: 26
                    height: 26
                    imageUrl: !cell.isHeader && cell.n.imageKey ? "image://notifimg/" + cell.n.imageKey : ""
                    icon: cell.isHeader ? "" : String(cell.n.icon || "").toLowerCase()
                    iconAlt: cell.isHeader ? "" : String(cell.n.desktop_entry || cell.n.app || "").toLowerCase()
                    iconAlt2: cell.isHeader || !cell.n.desktop_entry ? "" : String(cell.n.app || "").toLowerCase()
                    fallback: cell.isHeader ? "?" : String(cell.n.app || "?")
                }
                Rectangle {
                    x: 6
                    y: 8
                    width: 7
                    height: 7
                    radius: 4
                    visible: !cell.isHeader && cell.n.urgency >= 2
                    color: DsTheme.accent
                }
                Column {
                    id: textCol
                    x: 48
                    y: 9
                    width: parent.width - 48 - 52
                    spacing: 2
                    Text {
                        width: parent.width
                        text: cell.isHeader ? "" : (cell.n.summary || cell.n.app)
                        textFormat: Text.PlainText
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: cell.isHeader ? "" : cell.n.body
                        textFormat: Text.PlainText
                        color: DsTheme.inkDim
                        font.pixelSize: DsTheme.textSmall
                        wrapMode: Text.Wrap
                        maximumLineCount: cell.open ? 12 : 2
                        elide: Text.ElideRight
                    }
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 34
                    y: 11
                    text: cell.isHeader ? "" : root.ago(cell.n.stamp)
                    color: DsTheme.inkFaint
                    font.pixelSize: DsTheme.textMicro
                }
                // dismiss cross
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    y: 8
                    width: 20
                    height: 20
                    radius: 10
                    visible: cardArea.containsMouse || crossArea.containsMouse
                    color: crossArea.containsMouse ? DsTheme.accent : DsTheme.surface
                    DsIcon { anchors.centerIn: parent; size: 10; name: "close"; color: crossArea.containsMouse ? DsTheme.accentInk : DsTheme.inkDim }
                    MouseArea {
                        id: crossArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (cell.isHeader) return
                            root.mrxIpc.dismissNotification(cell.n.id)
                            root.mrxIpc.removeFromHistory(cell.n.id)
                        }
                    }
                }
                Row {
                    visible: cell.acts.length > 0
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    spacing: 6
                    Repeater {
                        model: cell.acts
                        delegate: DsChip {
                            required property var modelData
                            width: Math.max(64, String(modelData.label).length * 7 + 24)
                            height: 24
                            label: String(modelData.label).toUpperCase()
                            onClicked: root.mrxIpc.invokeNotificationAction(cell.n.id, modelData.key)
                        }
                    }
                }
            }
        }
    }
    Column {
        anchors.centerIn: list
        visible: root.history.length === 0
        spacing: 8
        DsIcon { anchors.horizontalCenter: parent.horizontalCenter; size: 28; name: root.mrxIpc.doNotDisturb ? "bell-off" : "bell"; color: DsTheme.inkFaint }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "NOTHING NEW"
            color: DsTheme.inkFaint
            font.pixelSize: DsTheme.textSmall
            font.letterSpacing: 2.4
        }
    }
    DsChip {
        x: 12
        y: parent.height - 42
        width: parent.width - 24
        height: 30
        label: "CLEAR ALL"
        enabled: root.history.length > 0
        onClicked: root.mrxIpc.clearNotificationHistory()
    }
}
