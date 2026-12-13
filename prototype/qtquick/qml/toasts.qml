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

                readonly property var actionList: {
                    const flat = card.modelData.actions || []
                    const out = []
                    for (let i = 0; i + 1 < flat.length; i += 2)
                        if (flat[i] !== "default" && out.length < 2) out.push({ key: flat[i], label: flat[i + 1] })
                    return out
                }
                DsAppIcon {
                    x: 14
                    y: 14
                    width: 28
                    height: 28
                    icon: String(card.modelData.icon || card.modelData.app || "").toLowerCase()
                    fallback: String(card.modelData.app || "?")
                    ink: DsTheme.ink
                }
                Rectangle {
                    x: 8
                    y: 8
                    width: 7
                    height: 7
                    radius: 4
                    visible: card.modelData.urgency >= 2
                    color: DsTheme.accent
                }
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 54
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    y: card.actionList.length > 0 ? 8 : (parent.height - height) / 2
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
                        maximumLineCount: card.actionList.length > 0 ? 1 : 2
                        elide: Text.ElideRight
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.mrxIpc.dismissNotification(card.modelData.id)
                }
                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    spacing: 6
                    Repeater {
                        model: card.actionList
                        delegate: DsChip {
                            required property var modelData
                            width: Math.max(64, implicitLabel + 24)
                            height: 24
                            label: String(modelData.label).toUpperCase()
                            readonly property int implicitLabel: String(modelData.label).length * 7
                            onClicked: root.mrxIpc.invokeNotificationAction(card.modelData.id, modelData.key)
                        }
                    }
                }
            }
        }
    }
}
