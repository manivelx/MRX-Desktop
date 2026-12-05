pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Newest first. Click dismisses. Text from applications is always plain.
Item {
    id: root

    required property var mrxIpc
    required property bool compositingAvailable
    property var items: []

    Column {
        width: parent.width
        spacing: 8

        Repeater {
            model: root.items.slice().reverse()

            delegate: Rectangle {
                id: card
                required property var modelData
                objectName: "mrxSurface"
                width: root.width
                height: 76
                radius: DsTheme.radiusCard
                color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.93 : 1.0)
                border.width: 1
                border.color: DsTheme.outline

                Accessible.role: Accessible.Button
                Accessible.name: modelData.summary

                Rectangle {
                    x: 16
                    y: 16
                    width: 8
                    height: 8
                    radius: 4
                    color: card.modelData.urgency >= 2 ? DsTheme.accent : DsTheme.inkDim
                }
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 34
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Text {
                        width: parent.width
                        text: card.modelData.summary || card.modelData.app
                        textFormat: Text.PlainText
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: card.modelData.body
                        textFormat: Text.PlainText
                        color: DsTheme.inkDim
                        font.pixelSize: DsTheme.textSmall
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.mrxIpc.dismissNotification(card.modelData.id)
                }
            }
        }
    }
}
