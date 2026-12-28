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
    // How far an arrow key moves the value (0 to 1); an owner with real steps sets one step.
    property real keyStep: 0.05
    // True while the mouse button is held on the slider.
    readonly property bool dragging: area.pressed
    signal moved(real requested)
    // The mouse button was let go after a drag or a click.
    signal released()

    implicitWidth: DsTheme.px(180)
    implicitHeight: DsTheme.px(18)
    opacity: enabled ? 1 : 0.45
    activeFocusOnTab: true

    Accessible.role: Accessible.Slider
    Accessible.name: label

    function request(next) { moved(Math.max(0, Math.min(1, next))) }
    Keys.onLeftPressed: request(value - keyStep)
    Keys.onRightPressed: request(value + keyStep)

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
        id: area
        anchors.fill: parent
        onPressed: function(mouse) { root.forceActiveFocus(); root.request(mouse.x / width) }
        onPositionChanged: function(mouse) { if (pressed) root.request(mouse.x / width) }
        onReleased: root.released()
    }
}
