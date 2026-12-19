import QtQuick

// Card: surface2 panel with a small mono caption. Children stack vertically.
Rectangle {
    id: root
    property string title: ""
    property string icon: ""
    default property alias content: body.data
    // A card that is given more height than it needs spreads its parts out evenly
    // instead of leaving an empty band at the bottom.
    property bool stretch: false

    // Height the card needs at its normal spacing (independent of any stretching).
    readonly property real naturalBodyHeight: {
        const kids = body.visibleChildren
        let h = 0
        for (let i = 0; i < kids.length; ++i) h += kids[i].height
        return h + Math.max(0, kids.length - 1) * DsTheme.px(10)
    }
    implicitHeight: DsTheme.px(32) + (titleRow.visible ? titleRow.height + DsTheme.px(12) : 0) + naturalBodyHeight
    radius: DsTheme.radiusCard
    color: DsTheme.surface2
    border.width: DsTheme.manga ? 1 : 0
    border.color: DsTheme.outline

    Column {
        id: col
        x: DsTheme.px(18)
        y: DsTheme.px(16)
        width: parent.width - DsTheme.px(36)
        spacing: DsTheme.px(12)

        Row {
            id: titleRow
            visible: root.title !== ""
            spacing: DsTheme.px(8)
            DsIcon { visible: root.icon !== ""; name: root.icon; size: DsTheme.px(14); color: DsTheme.inkDim; anchors.verticalCenter: parent.verticalCenter }
            Text {
                text: root.title
                color: DsTheme.inkDim
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.6
                font.capitalization: Font.AllUppercase
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        Column {
            id: body
            width: parent.width
            spacing: root.stretch && body.visibleChildren.length > 1 && root.height > root.implicitHeight
                     ? DsTheme.px(10) + (root.height - root.implicitHeight) / (body.visibleChildren.length - 1)
                     : DsTheme.px(10)
        }
    }
}
