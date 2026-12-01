import QtQuick

Item {
    width: 360
    height: 280

    Rectangle {
        anchors.fill: parent
        anchors.margins: 6
        radius: 24
        color: "#f0191b22"
        border.width: 1
        border.color: "#42ffffff"

        Column {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 14

            Text {
                text: "MRX System Center"
                color: "#fafafa"
                font.pixelSize: 19
                font.weight: Font.DemiBold
            }
            Text {
                text: mrxIpc.connected && mrxIpc.activeMonitor.length > 0
                      ? mrxIpc.compositor + " · " + mrxIpc.activeMonitor
                      : mrxIpc.status
                color: "#b8bac4"
                font.pixelSize: 12
            }
            Rectangle {
                width: parent.width
                height: 1
                color: "#30ffffff"
            }
            Text {
                text: mrxIpc.connected
                      ? "Workspace " + mrxIpc.activeWorkspace + " · " + mrxIpc.windowCount + " windows"
                      : "Waiting for the Rust window manager"
                color: "#e4e4e7"
                wrapMode: Text.WordWrap
                font.pixelSize: 13
            }
            Text {
                text: "Use Escape or click outside to dismiss this popup."
                color: "#a1a1aa"
                wrapMode: Text.WordWrap
                font.pixelSize: 12
            }
        }
    }
}
