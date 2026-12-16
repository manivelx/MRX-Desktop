import QtQuick
import MRX.Probe 1.0

// Quick-setting tile. A tile without a backend must set supported: false.
Rectangle {
    id: root

    property string title: ""
    property string detail: ""
    property bool active: false
    property bool supported: true
    signal clicked()

    implicitWidth: DsTheme.px(158)
    implicitHeight: DsTheme.px(42)
    radius: DsTheme.radiusChip
    color: active && supported ? DsTheme.ink : DsTheme.surface2
    opacity: supported ? 1 : 0.45
    border.width: activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: activeFocus ? DsTheme.accent : DsTheme.outline
    activeFocusOnTab: supported

    Accessible.role: Accessible.Button
    Accessible.name: title + ", " + (supported ? detail : "unsupported")

    function activate() { if (supported) clicked() }
    Keys.onReturnPressed: activate()
    Keys.onSpacePressed: activate()

    Rectangle {
        id: dot
        x: DsTheme.px(9)
        anchors.verticalCenter: parent.verticalCenter
        width: DsTheme.px(24)
        height: width
        radius: width / 2
        color: root.active && root.supported ? DsTheme.surface : DsTheme.surface3
    }

    Column {
        anchors.left: dot.right
        anchors.leftMargin: DsTheme.px(7)
        anchors.right: parent.right
        anchors.rightMargin: DsTheme.px(8)
        anchors.verticalCenter: parent.verticalCenter

        Text {
            width: parent.width
            text: root.title
            elide: Text.ElideRight
            color: root.active && root.supported ? DsTheme.surface : DsTheme.ink
            font.pixelSize: DsTheme.textBody
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            text: root.supported ? root.detail : "UNSUPPORTED"
            elide: Text.ElideRight
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1.4
            font.capitalization: Font.AllUppercase
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.supported
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.forceActiveFocus(); root.activate() }
    }
}
