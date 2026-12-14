import QtQuick

Item {
    id: root
    signal navigate(string page)

    CEmpty {
        anchors.fill: parent
        visible: Backend.commands.count === 0
        icon: "terminal"
        title: "NO COMMANDS"
        detail: "Commands defined on the other device appear here. Phones usually define none; this page is for another computer running KDE Connect."
    }

    ListView {
        anchors.fill: parent
        visible: Backend.commands.count > 0
        model: Backend.commands
        spacing: DsTheme.px(10)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            width: ListView.view.width
            height: DsTheme.px(66)
            radius: DsTheme.radiusCard
            color: DsTheme.surface2
            border.width: DsTheme.manga ? 1 : 0
            border.color: DsTheme.outline
            Column {
                x: DsTheme.px(18); anchors.verticalCenter: parent.verticalCenter
                width: parent.width - DsTheme.px(130)
                spacing: DsTheme.px(3)
                Text { width: parent.width; text: model.name; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBig; font.weight: Font.DemiBold }
                Text { width: parent.width; text: model.command; elide: Text.ElideRight; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
            }
            CButton { anchors.right: parent.right; anchors.rightMargin: DsTheme.px(16); anchors.verticalCenter: parent.verticalCenter; label: "Run"; icon: "play"; primary: true; onClicked: Backend.runCommand(model.key) }
        }
    }
}
