import QtQuick
import MRX.Probe 1.0

// One per monitor. Decoded at monitor size to bound memory use. The widgets
// sit above the picture and below every application window.
Item {
    id: root
    property alias source: picture.source
    property var mrxIpc: null
    property var store: null

    Image {
        id: picture
        anchors.fill: parent
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(width, height)
    }
    DsDesktopWidgets {
        anchors.fill: parent
        mrxIpc: root.mrxIpc
        store: root.store
        visible: root.width > 900 && !(root.store && root.store.widgetsHidden)
    }
}
