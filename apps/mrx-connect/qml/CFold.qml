import QtQuick

// A section that is closed until its title is pressed: keeps instructions and rarely used
// options out of the way. Children go inside and stack vertically.
Column {
    id: root
    property string title: ""
    property bool open: false
    default property alias content: body.data
    spacing: DsTheme.px(8)

    Rectangle {
        width: parent.width
        height: DsTheme.px(34)
        radius: DsTheme.radiusChip
        color: head.containsMouse ? DsTheme.surface : "transparent"
        Row {
            x: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
            spacing: DsTheme.px(10)
            Text {
                text: root.open ? "\u2212" : "+"
                color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textBody
                width: DsTheme.px(12); horizontalAlignment: Text.AlignHCenter
            }
            Text {
                text: root.title
                color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold
            }
        }
        MouseArea {
            id: head
            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: root.open = !root.open
        }
    }
    Column {
        id: body
        visible: root.open
        width: parent.width
        spacing: DsTheme.px(10)
    }
}
