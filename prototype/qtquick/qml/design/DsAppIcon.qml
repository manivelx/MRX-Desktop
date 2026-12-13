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
        // Rendered at twice the box and mip-mapped down: a fixed 48 px source shrunk to a
        // 14 px bar icon is what made the logos look pixel-broken.
        sourceSize: Qt.size(Math.max(32, Math.ceil(root.width * 2)), Math.max(32, Math.ceil(root.height * 2)))
        smooth: true
        mipmap: true
        antialiasing: true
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
