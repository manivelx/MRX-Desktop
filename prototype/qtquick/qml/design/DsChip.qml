import QtQuick
import MRX.Probe 1.0

// Pill button; the selected one is filled with ink.
Rectangle {
    id: root

    property string label: ""
    property bool selected: false
    signal clicked()

    radius: height / 2
    color: selected ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
    opacity: enabled ? 1 : 0.45
    border.width: activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: activeFocus ? DsTheme.accent : DsTheme.outline
    activeFocusOnTab: true

    Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }

    Accessible.role: Accessible.Button
    Accessible.name: label

    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()

    Text {
        anchors.centerIn: parent
        text: root.label
        color: root.selected ? DsTheme.surface : DsTheme.ink
        font.pixelSize: DsTheme.textSmall
        font.weight: Font.DemiBold
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
