import QtQuick
import MRX.Probe 1.0

// The application's own icon, or its first letter when none is found.
Item {
    id: root

    property string icon: ""
    property string fallback: "?"
    property color ink: DsTheme.ink
    readonly property bool found: image.status === Image.Ready && image.implicitWidth > 1

    implicitWidth: DsTheme.px(24)
    implicitHeight: DsTheme.px(24)

    Image {
        id: image
        anchors.fill: parent
        visible: root.found
        sourceSize: Qt.size(48, 48)
        fillMode: Image.PreserveAspectFit
        asynchronous: false
        source: root.icon ? "image://appicon/" + encodeURIComponent(root.icon) : ""
    }
    Text {
        anchors.centerIn: parent
        visible: !root.found
        text: root.fallback.charAt(0).toUpperCase()
        color: root.ink
        font.pixelSize: DsTheme.textBody
        font.weight: Font.DemiBold
    }
}
