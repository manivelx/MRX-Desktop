import QtQuick
import MRX.Probe 1.0

// Controlled switch: the owner updates `checked` once the backend confirms.
Rectangle {
    id: root

    property bool checked: false
    property string label: ""
    signal toggled(bool requested)

    implicitWidth: DsTheme.px(44)
    implicitHeight: DsTheme.px(24)
    radius: height / 2
    color: checked ? DsTheme.accent : DsTheme.surface3
    opacity: enabled ? 1 : 0.45
    border.width: activeFocus ? 2 : 0
    border.color: DsTheme.ink
    activeFocusOnTab: true

    Accessible.role: Accessible.CheckBox
    Accessible.name: label
    Accessible.checked: checked

    Keys.onSpacePressed: toggled(!checked)
    Keys.onReturnPressed: toggled(!checked)

    Rectangle {
        width: parent.height - DsTheme.px(8)
        height: width
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        x: root.checked ? root.width - width - DsTheme.px(4) : DsTheme.px(4)
        color: root.checked ? DsTheme.accentInk : DsTheme.inkDim
        Behavior on x { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutCubic } }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.forceActiveFocus(); root.toggled(!root.checked) }
    }
}
