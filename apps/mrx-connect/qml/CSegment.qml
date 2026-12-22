import QtQuick

// A row of choices in one bordered track, every choice the same width; the picked one is filled.
// model: [{ l: "Label", v: value }]. The chosen value is `current`; clicking emits picked(value).
Rectangle {
    id: root
    property var model: []
    property var current
    signal picked(var value)

    implicitHeight: DsTheme.px(34)
    radius: height / 2
    color: DsTheme.surface
    border.width: 1
    border.color: DsTheme.outline

    Row {
        anchors.fill: parent
        anchors.margins: 2
        Repeater {
            model: root.model
            delegate: Rectangle {
                id: seg
                required property var modelData
                width: root.model.length > 0 ? (root.width - 4) / root.model.length : 0
                height: parent.height
                radius: height / 2
                readonly property bool on: root.current === modelData.v
                color: on ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : "transparent"
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Text {
                    anchors.centerIn: parent
                    width: parent.width - DsTheme.px(8); horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                    text: seg.modelData.l
                    color: seg.on ? DsTheme.surface : DsTheme.ink
                    font.pixelSize: DsTheme.textSmall; font.weight: Font.DemiBold
                }
                MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.picked(seg.modelData.v) }
            }
        }
    }
}
