import QtQuick

// Dotted slider: dots are spread over the whole width at a fixed pitch (denser than DsDotSlider),
// filled dots are red, the last one is the larger thumb. `moved` reports 0..1; the owner applies it.
Item {
    id: root
    property real value: 0
    property string label: ""
    signal moved(real requested)

    readonly property real dotSize: DsTheme.px(5)
    readonly property int count: Math.max(8, Math.floor(width / DsTheme.px(11)))
    readonly property int filled: Math.round(Math.max(0, Math.min(1, value)) * count)

    implicitHeight: DsTheme.px(26)
    implicitWidth: DsTheme.px(220)
    activeFocusOnTab: true
    opacity: enabled ? 1 : 0.45
    Accessible.role: Accessible.Slider
    Accessible.name: label
    Keys.onLeftPressed: moved(Math.max(0, value - 0.05))
    Keys.onRightPressed: moved(Math.min(1, value + 0.05))

    Repeater {
        model: root.count
        Rectangle {
            required property int index
            readonly property bool on: index < root.filled
            readonly property bool thumb: index === root.filled - 1
            x: index * (root.width - root.dotSize) / (root.count - 1) - (thumb ? root.dotSize * 0.4 : 0)
            anchors.verticalCenter: parent.verticalCenter
            width: thumb ? root.dotSize * 1.8 : root.dotSize
            height: width
            radius: width / 2
            color: on ? DsTheme.accent : DsTheme.inkFaint
            opacity: on || thumb ? 1 : 0.7
        }
    }
    Rectangle {   // focus ring
        visible: root.activeFocus
        anchors.fill: parent; radius: height / 2; color: "transparent"
        border.width: 2; border.color: DsTheme.accent
    }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        function pick(x) { root.forceActiveFocus(); root.moved(Math.max(0, Math.min(1, x / width))) }
        onPressed: (m) => pick(m.x)
        onPositionChanged: (m) => { if (pressed) pick(m.x) }
    }
}
