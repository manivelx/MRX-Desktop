import QtQuick

// Page tab: icon plus label. In narrow windows only the selected tab keeps its label.
// A tab whose feature is missing stays clickable (the page explains why) but is dimmed.
Rectangle {
    id: root
    property string label: ""
    property string icon: ""
    property bool selected: false
    property bool available: true
    property bool showLabel: true
    signal clicked()

    implicitHeight: DsTheme.px(32)
    implicitWidth: row.implicitWidth + DsTheme.px(showLabel ? 24 : 20)
    radius: height / 2
    color: selected ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
    border.width: activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: activeFocus ? DsTheme.accent : DsTheme.outline
    activeFocusOnTab: true
    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

    Accessible.role: Accessible.PageTab
    Accessible.name: label + (available ? "" : ", not available")
    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()

    Row {
        id: row
        anchors.centerIn: parent
        spacing: DsTheme.px(7)
        opacity: root.available ? 1 : 0.5
        DsIcon { visible: root.icon !== ""; name: root.icon; size: DsTheme.px(15); color: root.selected ? DsTheme.surface : DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
        Text {
            visible: root.showLabel
            text: root.label
            color: root.selected ? DsTheme.surface : DsTheme.ink
            font.pixelSize: DsTheme.textSmall
            font.weight: Font.DemiBold
            anchors.verticalCenter: parent.verticalCenter
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.forceActiveFocus(); root.clicked() }
    }
}
