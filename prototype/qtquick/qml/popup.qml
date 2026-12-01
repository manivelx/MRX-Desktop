import QtQuick

Item {
    id: root
    width: 360
    height: 280
    signal popupDismissed()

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
                text: "Qt Quick · X11 · OpenGL"
                color: "#b8bac4"
                font.pixelSize: 12
            }
            Rectangle {
                width: parent.width
                height: 1
                color: "#30ffffff"
            }
            Text {
                text: "Popup focus and transient-parent test"
                color: "#e4e4e7"
                wrapMode: Text.WordWrap
                font.pixelSize: 13
            }
            Text {
                text: "Use Escape or click outside to test dismissal behavior."
                color: "#a1a1aa"
                wrapMode: Text.WordWrap
                font.pixelSize: 12
            }
        }
    }

    Keys.onEscapePressed: root.popupDismissed()
    focus: true
}
