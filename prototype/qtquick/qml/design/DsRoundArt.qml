import QtQuick
import QtQuick.Effects

// A cover picture with rounded corners, cut with a mask so it can sit on any
// background. `blurred` softens it into a backdrop. The software renderer has no
// shader effects: there a sharp picture is shown square and a backdrop not at all.
Item {
    id: root
    property url source: ""
    property real radius: 10
    property bool blurred: false
    readonly property bool ready: img.status === Image.Ready
    readonly property bool effects: GraphicsInfo.api !== GraphicsInfo.Software

    Image {
        id: img
        anchors.fill: parent
        source: root.source
        visible: root.ready && !root.effects && !root.blurred
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        fillMode: Image.PreserveAspectCrop
        sourceSize: root.blurred ? Qt.size(128, 128)
                                 : Qt.size(Math.max(2, Math.ceil(root.width * 2)), Math.max(2, Math.ceil(root.height * 2)))
        // The layer keeps the crop: an Image used directly as a source would be stretched.
        layer.enabled: root.effects
        layer.smooth: true
    }
    Rectangle {
        id: shape
        anchors.fill: parent
        radius: root.radius
        antialiasing: true
        visible: false
        layer.enabled: root.effects
        layer.smooth: true
        layer.textureSize: Qt.size(Math.max(2, Math.ceil(width * 2)), Math.max(2, Math.ceil(height * 2)))
    }
    MultiEffect {
        anchors.fill: parent
        visible: root.effects && root.ready
        source: img
        autoPaddingEnabled: false
        maskEnabled: true
        maskSource: shape
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
        blurEnabled: root.blurred
        blur: 1.0
        blurMax: 48
    }
}
