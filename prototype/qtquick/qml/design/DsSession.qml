import QtQuick
import MRX.Probe 1.0

// Session menu: lock at once, everything else asks for a second click.
Item {
    id: root
    required property var mrxIpc
    property string armed: ""

    function reset() { armed = "" }

    Text {
        x: 20
        y: 18
        text: "SESSION"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 2.4
    }

    Column {
        x: 16
        y: 46
        width: root.width - 32
        spacing: 8

        Repeater {
            model: [
                { label: "LOCK", value: "lock", ask: false },
                { label: "LOG OUT", value: "logout", ask: true },
                { label: "SLEEP", value: "suspend", ask: true },
                { label: "RESTART", value: "reboot", ask: true },
                { label: "SHUT DOWN", value: "poweroff", ask: true }
            ]
            delegate: DsChip {
                required property var modelData
                width: parent.width
                height: 38
                selected: root.armed === modelData.value
                label: selected ? "CLICK AGAIN TO CONFIRM" : modelData.label
                enabled: modelData.value === "lock" || root.mrxIpc.connected
                onClicked: {
                    if (modelData.ask && !selected) {
                        root.armed = modelData.value
                        disarm.restart()
                        return
                    }
                    root.armed = ""
                    if (modelData.value === "lock")
                        root.mrxIpc.lockScreen()
                    else if (modelData.value === "logout")
                        root.mrxIpc.logout()
                    else
                        root.mrxIpc.power(modelData.value)
                }
            }
        }
    }
    Timer {
        id: disarm
        interval: 4000
        onTriggered: root.armed = ""
    }
}
