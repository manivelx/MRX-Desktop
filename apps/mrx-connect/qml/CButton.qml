import QtQuick

// Pill action button. `primary` fills with the accent, `danger` tints the label.
Rectangle {
    id: root
    property string label: ""
    property string icon: ""
    property bool primary: false
    property bool danger: false
    signal clicked()

    readonly property color fg: !enabled ? DsTheme.inkDim : primary ? DsTheme.accentInk : danger ? DsTheme.accent : DsTheme.ink
    implicitHeight: DsTheme.px(34)
    implicitWidth: row.implicitWidth + DsTheme.px(28)
    radius: height / 2
    color: primary && enabled ? DsTheme.accent : area.containsMouse && enabled ? DsTheme.outline : DsTheme.surface3
    border.width: activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: activeFocus ? DsTheme.ink : DsTheme.outline
    opacity: enabled ? 1 : 0.5
    activeFocusOnTab: true

    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
    Accessible.role: Accessible.Button
    Accessible.name: label
    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()

    Row {
        id: row
        anchors.centerIn: parent
        spacing: DsTheme.px(7)
        DsIcon { visible: root.icon !== ""; name: root.icon; size: DsTheme.px(15); color: root.fg; anchors.verticalCenter: parent.verticalCenter }
        Text {
            visible: root.label !== ""
            text: root.label
            color: root.fg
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
