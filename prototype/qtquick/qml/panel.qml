import QtQuick

Item {
    id: root
    width: 1280
    height: 76
    signal popupRequested()

    Rectangle {
        id: panelSurface
        anchors.fill: parent
        anchors.margins: 8
        radius: 22
        color: "#ed111318"
        border.width: 1
        border.color: "#36ffffff"

        Row {
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            spacing: 18

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "MRX"
                color: "#f4f4f5"
                font.pixelSize: 19
                font.weight: Font.DemiBold
            }

            Rectangle {
                width: 1
                height: 28
                anchors.verticalCenter: parent.verticalCenter
                color: "#35ffffff"
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Workspaces   1     2     3     4"
                color: "#d4d4d8"
                font.pixelSize: 13
            }

            Item { width: Math.max(80, parent.width - 720); height: 1 }

            Rectangle {
                width: 10
                height: 10
                radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: "#e5b85c"
            }

            Rectangle {
                radius: 15
                color: "#24272f"
                border.color: "#36ffffff"
                width: 112
                height: 38
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    anchors.centerIn: parent
                    text: "System  ⌄"
                    color: "#f4f4f5"
                    font.pixelSize: 13
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.popupRequested()
                }
            }
        }
    }
}
