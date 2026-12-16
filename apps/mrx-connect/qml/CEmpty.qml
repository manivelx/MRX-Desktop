import QtQuick

// Centered notice: icon, dot-matrix title, detail and optional action.
Item {
    id: root
    property string icon: "phone"
    property string title: ""
    property string detail: ""
    property string actionLabel: ""
    signal action()

    Column {
        anchors.centerIn: parent
        width: Math.min(parent.width - DsTheme.px(40), DsTheme.px(420))
        spacing: DsTheme.px(14)
        DsIcon { anchors.horizontalCenter: parent.horizontalCenter; name: root.icon; size: DsTheme.px(34); color: DsTheme.inkFaint }
        DsDotText { anchors.horizontalCenter: parent.horizontalCenter; text: root.title; pitch: DsTheme.px(3); color: DsTheme.ink }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.detail
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textBody
            lineHeight: 1.25
        }
        CButton {
            visible: root.actionLabel !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            label: root.actionLabel
            primary: true
            onClicked: root.action()
        }
    }
}
