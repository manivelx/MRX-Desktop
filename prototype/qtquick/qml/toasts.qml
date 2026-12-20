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
                height: 88
                radius: DsTheme.radiusCard
                color: DsTheme.surface // solid: a toast must stay readable over any window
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
                    id: toastIcon
                    x: 16
                    y: card.actionList.length > 0 ? 14 : (card.height - height) / 2
                    width: 36
                    height: 36
                    imageUrl: card.modelData.imageKey ? "image://notifimg/" + card.modelData.imageKey : ""
                    icon: String(card.modelData.icon || "").toLowerCase()
                    iconAlt: String(card.modelData.desktop_entry || card.modelData.app || "").toLowerCase()
                    iconAlt2: card.modelData.desktop_entry ? String(card.modelData.app || "").toLowerCase() : ""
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
                    id: textCol
                    anchors.left: parent.left
                    anchors.leftMargin: 66
                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    y: card.actionList.length > 0 ? 10 : Math.round((card.height - height) / 2)
                    spacing: 3

                    Text {
                        width: parent.width
                        text: String(card.modelData.app || "")
                        textFormat: Text.PlainText
                        color: DsTheme.inkDim
                        font.family: DsTheme.monoFamily
                        font.pixelSize: DsTheme.textMicro
                        font.letterSpacing: 1.2
                        font.capitalization: Font.AllUppercase
                        elide: Text.ElideRight
                    }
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
