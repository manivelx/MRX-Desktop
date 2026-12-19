import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)
        CCard {
            width: parent.width
            title: "Send a text message"; icon: "message"
            CField { id: num; width: parent.width; placeholder: "Phone number, e.g. +91 98765 43210" }
            CField { id: body; width: parent.width; placeholder: "Message"; onAccepted: Backend.sendSms(num.text, text) }
            CButton { label: "Send"; icon: "send"; primary: true; enabled: num.text.length > 0 && body.text.length > 0; onClicked: Backend.sendSms(num.text, body.text) }
            // Kept until the phone took it, so a failed send loses nothing.
            Connections { target: Backend; function onSmsSent() { body.clear() } }
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                text: "Sending text messages is experimental. Reading conversations is not supported yet. Allow the SMS permission in the KDE Connect app on your phone."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }
    }
}
