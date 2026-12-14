import QtQuick

Item {
    id: root
    signal navigate(string page)

    CEmpty {
        anchors.fill: parent
        visible: Backend.notifications.count === 0
        icon: "bell-off"
        title: "ALL CLEAR"
        detail: "Notifications from the phone show up here. Allow notification access in the KDE Connect app if none arrive."
    }

    ListView {
        id: list
        anchors.fill: parent
        visible: Backend.notifications.count > 0
        model: Backend.notifications
        spacing: DsTheme.px(10)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            id: card
            property bool replying: false
            width: ListView.view.width
            height: inner.height + DsTheme.px(28)
            radius: DsTheme.radiusCard
            color: DsTheme.surface2
            border.width: DsTheme.manga ? 1 : 0
            border.color: DsTheme.outline

            Column {
                id: inner
                x: DsTheme.px(18); y: DsTheme.px(14)
                width: parent.width - DsTheme.px(36)
                spacing: DsTheme.px(6)
                Item {
                    width: parent.width; height: DsTheme.px(18)
                    Text {
                        text: model.appName
                        color: DsTheme.inkDim
                        font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro; font.letterSpacing: 1.6
                        font.capitalization: Font.AllUppercase
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Row {
                        anchors.right: parent.right
                        spacing: DsTheme.px(6)
                        CButton { visible: model.replyId !== ""; height: DsTheme.px(26); icon: "reply"; label: "Reply"; onClicked: { card.replying = !card.replying; if (card.replying) replyField.focusInput() } }
                        CButton { visible: model.dismissable; height: DsTheme.px(26); icon: "close"; onClicked: Backend.dismissNotification(model.publicId) }
                    }
                }
                Text { width: parent.width; text: model.title; color: DsTheme.ink; font.pixelSize: DsTheme.textBig; font.weight: Font.DemiBold; wrapMode: Text.WordWrap }
                Text { width: parent.width; visible: text !== ""; text: model.text; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody; wrapMode: Text.WordWrap; lineHeight: 1.2 }
                Row {
                    visible: card.replying
                    width: parent.width
                    spacing: DsTheme.px(8)
                    CField { id: replyField; width: parent.width - sendBtn.width - DsTheme.px(8); placeholder: "Reply"; onAccepted: { Backend.replyNotification(model.replyId, text); clear(); card.replying = false } }
                    CButton { id: sendBtn; label: "Send"; icon: "send"; primary: true; onClicked: { Backend.replyNotification(model.replyId, replyField.text); replyField.clear(); card.replying = false } }
                }
            }
        }
    }
}
