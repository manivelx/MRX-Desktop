import QtQuick
import MRX.Probe 1.0

// Session menu: a grid of icon tiles. Arrow keys move, Enter selects, Escape or a
// click elsewhere cancels. Lock, Processes, Displays and Settings act at once;
// anything that ends the session asks for a second press.
Item {
    id: root
    required property var mrxIpc
    property var popupController: null
    property string monitorName: ""
    property int current: 0
    property string armed: ""

    readonly property var entries: [
        { label: "Lock", icon: "lock", value: "lock", ask: false },
        { label: "Sleep", icon: "moon", value: "suspend", ask: true },
        { label: "Log out", icon: "logout", value: "logout", ask: true },
        { label: "Processes", icon: "chart", value: "processes", ask: false },
        { label: "Displays", icon: "panel", value: "displays", ask: false },
        { label: "Shut down", icon: "power", value: "poweroff", ask: true },
        { label: "Restart", icon: "refresh", value: "reboot", ask: true },
        { label: "Settings", icon: "gear", value: "settings", ask: false }
    ]

    function reset() {
        armed = ""
        current = 0
        forceActiveFocus()
    }

    function activate(index) {
        const entry = entries[index]
        if (entry.ask && armed !== entry.value) {
            armed = entry.value
            disarm.restart()
            return
        }
        armed = ""
        if (entry.value === "lock") {
            mrxIpc.lockScreen()
        } else if (entry.value === "logout") {
            mrxIpc.logout()
        } else if (entry.value === "processes" || entry.value === "displays" || entry.value === "settings") {
            if (popupController)
                popupController.showRequested(entry.value, monitorName)
        } else {
            mrxIpc.power(entry.value)
        }
    }

    focus: visible
    Keys.onPressed: event => {
        const columns = 4
        if (event.key === Qt.Key_Right) current = (current + 1) % entries.length
        else if (event.key === Qt.Key_Left) current = (current + entries.length - 1) % entries.length
        else if (event.key === Qt.Key_Down) current = (current + columns) % entries.length
        else if (event.key === Qt.Key_Up) current = (current + entries.length - columns) % entries.length
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) activate(current)
        else return
        if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)
            armed = ""
        event.accepted = true
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 26
        text: "SESSION"
        color: DsTheme.ink
        font.family: DsTheme.monoFamily
        font.pixelSize: DsTheme.textSmall
        font.letterSpacing: 3
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 50
        horizontalAlignment: Text.AlignHCenter
        text: "Arrow keys to move, Enter to select\nEsc or click anywhere to cancel"
        color: DsTheme.inkFaint
        font.family: DsTheme.sansFamily
        font.pixelSize: DsTheme.textMicro
        lineHeight: 1.3
    }

    Grid {
        id: grid
        anchors.horizontalCenter: parent.horizontalCenter
        y: 104
        columns: 4
        spacing: 12

        Repeater {
            model: root.entries
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                readonly property bool picked: root.current === index
                readonly property bool asking: root.armed === modelData.value
                width: 84
                height: 84
                scale: picked ? 1.06 : 1
                Behavior on scale { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }

                Rectangle {
                    anchors.fill: parent
                    radius: 22
                    color: tile.asking ? DsTheme.accent : tile.picked ? DsTheme.ink : DsTheme.surface2
                    border.width: 1
                    border.color: tile.picked ? "transparent" : DsTheme.outline
                    Behavior on color { ColorAnimation { duration: DsTheme.motionMedium } }
                }
                DsIcon {
                    anchors.centerIn: parent
                    size: 32
                    name: tile.modelData.icon
                    color: tile.asking || !tile.picked ? (tile.asking ? "#ffffff" : DsTheme.ink) : DsTheme.surface
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: root.current = tile.index
                    onClicked: {
                        root.current = tile.index
                        root.activate(tile.index)
                    }
                }
            }
        }
    }

    // Name of the selected tile; asks to confirm when it ends the session.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: grid.y + grid.height + 18
        width: pickedLabel.implicitWidth + 28
        height: 26
        radius: 13
        color: root.armed !== "" ? DsTheme.accent : DsTheme.ink
        Behavior on width { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }
        Text {
            id: pickedLabel
            anchors.centerIn: parent
            text: root.armed !== "" ? "Press again to confirm" : root.entries[root.current].label
            color: root.armed !== "" ? "#ffffff" : DsTheme.surface
            font.family: DsTheme.sansFamily
            font.pixelSize: DsTheme.textSmall
        }
    }

    Timer {
        id: disarm
        interval: 4000
        onTriggered: root.armed = ""
    }
}
