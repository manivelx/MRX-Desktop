import QtQuick

Item {
    id: root

    property string label: ""
    property color buttonColor: MRXTheme.interactive
    property color hoverColor: MRXTheme.interactiveHover
    property color pressedColor: MRXTheme.accent
    property color disabledColor: MRXTheme.panel
    property color foregroundColor: MRXTheme.textPrimary
    property color disabledForegroundColor: MRXTheme.textMuted
    property color outlineColor: MRXTheme.borderStrong
    property int cornerRadius: MRXTheme.radiusPill
    property int horizontalPadding: MRXTheme.space4
    property string inputObjectName: "mrxSystemInput"

    signal clicked()

    implicitWidth: Math.max(80, labelText.implicitWidth + horizontalPadding * 2)
    implicitHeight: 38
    activeFocusOnTab: true

    Accessible.role: Accessible.Button
    Accessible.name: label

    Rectangle {
        anchors.fill: parent
        radius: root.cornerRadius
        color: !root.enabled ? root.disabledColor
              : pointer.pressed ? root.pressedColor
              : pointer.containsMouse ? root.hoverColor
              : root.buttonColor
        border.width: 1
        border.color: root.outlineColor
    }

    Text {
        id: labelText
        anchors.centerIn: parent
        text: root.label
        color: root.enabled ? root.foregroundColor : root.disabledForegroundColor
        font.pixelSize: MRXTheme.textBody
        font.weight: Font.Medium
    }

    MouseArea {
        id: pointer
        objectName: root.inputObjectName
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onPressed: root.forceActiveFocus()
        onClicked: root.clicked()
    }

    Keys.onReturnPressed: function(event) {
        if (root.enabled) {
            root.clicked()
            event.accepted = true
        }
    }
    Keys.onSpacePressed: function(event) {
        if (root.enabled) {
            root.clicked()
            event.accepted = true
        }
    }
}
