import QtQuick

// Quick-action tile (DsTile styling) with a real icon. supported: false greys it and says so.
Rectangle {
    id: root
    property string title: ""
    property string detail: ""
    property string icon: ""
    property bool supported: true
    signal clicked()

    implicitWidth: DsTheme.px(184)
    implicitHeight: DsTheme.px(52)
    radius: DsTheme.radiusChip
    color: area.containsMouse && supported ? DsTheme.surface3 : DsTheme.surface
    opacity: supported ? 1 : 0.45
    border.width: activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: activeFocus ? DsTheme.accent : DsTheme.outline
    activeFocusOnTab: supported
    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

    Accessible.role: Accessible.Button
    Accessible.name: title + ", " + (supported ? detail : "unavailable")
    function activate() { if (supported) clicked() }
    Keys.onReturnPressed: activate()
    Keys.onSpacePressed: activate()

    Rectangle {
        id: badge
        x: DsTheme.px(10)
        anchors.verticalCenter: parent.verticalCenter
        width: DsTheme.px(32); height: width; radius: width / 2
        color: DsTheme.surface3
        DsIcon { anchors.centerIn: parent; name: root.icon; size: DsTheme.px(16); color: root.supported ? DsTheme.ink : DsTheme.inkDim }
    }
    Column {
        anchors.left: badge.right; anchors.leftMargin: DsTheme.px(10)
        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(8)
        anchors.verticalCenter: parent.verticalCenter
        spacing: DsTheme.px(1)
        Text { width: parent.width; text: root.title; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
        Text {
            width: parent.width
            text: root.supported ? root.detail : "Not available"
            elide: Text.ElideRight
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1.4
            font.capitalization: Font.AllUppercase
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.supported
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.forceActiveFocus(); root.activate() }
    }
}
