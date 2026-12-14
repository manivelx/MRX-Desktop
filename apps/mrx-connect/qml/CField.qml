import QtQuick

// Single-line text input in the MRX style.
Rectangle {
    id: root
    property alias text: input.text
    property string placeholder: ""
    property alias echoMode: input.echoMode
    signal accepted(string value)
    function clear() { input.text = "" }
    function focusInput() { input.forceActiveFocus() }

    implicitHeight: DsTheme.px(36)
    implicitWidth: DsTheme.px(200)
    radius: DsTheme.radiusChip
    color: DsTheme.surface3
    border.width: input.activeFocus ? 2 : DsTheme.manga ? 1 : 0
    border.color: input.activeFocus ? DsTheme.accent : DsTheme.outline

    Text {
        visible: input.text.length === 0
        anchors.verticalCenter: parent.verticalCenter
        x: DsTheme.px(12)
        text: root.placeholder
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textBody
    }
    TextInput {
        id: input
        anchors.verticalCenter: parent.verticalCenter
        x: DsTheme.px(12)
        width: parent.width - DsTheme.px(24)
        color: DsTheme.ink
        selectionColor: DsTheme.accent
        selectedTextColor: DsTheme.accentInk
        font.pixelSize: DsTheme.textBody
        clip: true
        onAccepted: root.accepted(text)
        Accessible.name: root.placeholder
    }
}
