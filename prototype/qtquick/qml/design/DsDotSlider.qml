pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Dotted slider. `moved` reports a requested value from 0 to 1; the owner
// decides whether to apply it.
Item {
    id: root

    property real value: 0
    property string label: ""
    property int dots: 20
    signal moved(real requested)

    implicitWidth: DsTheme.px(180)
    implicitHeight: DsTheme.px(18)
    opacity: enabled ? 1 : 0.45
    activeFocusOnTab: true

    Accessible.role: Accessible.Slider
    Accessible.name: label

    function request(next) { moved(Math.max(0, Math.min(1, next))) }
    Keys.onLeftPressed: request(value - 0.05)
    Keys.onRightPressed: request(value + 0.05)

    Row {
        anchors.fill: parent
        Repeater {
            model: root.dots
            Item {
                id: cell
                required property int index
                readonly property bool lit: index < Math.round(root.value * root.dots)
                width: root.width / root.dots
                height: root.height
                Rectangle {
                    anchors.centerIn: parent
                    width: DsTheme.px(cell.lit ? 5 : 4)
                    height: width
                    radius: width / 2
                    color: cell.lit ? DsTheme.accent : DsTheme.inkFaint
                }
            }
        }
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        visible: root.activeFocus
        color: DsTheme.ink
    }

    MouseArea {
        anchors.fill: parent
        onPressed: function(mouse) { root.forceActiveFocus(); root.request(mouse.x / width) }
        onPositionChanged: function(mouse) { if (pressed) root.request(mouse.x / width) }
    }
}
