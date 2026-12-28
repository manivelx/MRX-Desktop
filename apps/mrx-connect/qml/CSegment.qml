import QtQuick

// A row of separate choice chips (the same chips as the Screen tab); the picked one is filled.
// model: [{ l: "Label", v: value }]. The chosen value is `current`; clicking emits picked(value).
Flow {
    id: root
    property var model: []
    property var current
    signal picked(var value)

    spacing: DsTheme.px(8)
    Repeater {
        model: root.model
        delegate: DsChip {
            required property var modelData
            height: DsTheme.px(30); width: DsTheme.px(92)
            label: modelData.l; selected: root.current === modelData.v
            onClicked: root.picked(modelData.v)
        }
    }
}
