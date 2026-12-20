pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// One per monitor. Decoded at monitor size to bound memory use. The widgets
// sit above the picture and below every application window: in windows of their
// own (widgetsInside false), or, without a compositor, drawn here.
Item {
    id: root
    property alias source: picture.source
    property var mrxIpc: null
    property var store: null
    property bool widgetsInside: true

    Image {
        id: picture
        anchors.fill: parent
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(width, height)
    }
    Loader {
        anchors.fill: parent
        active: root.widgetsInside && root.width > 900 && !(root.store && root.store.widgetsHidden)
        sourceComponent: Component {
            DsDesktopWidgets {
                mrxIpc: root.mrxIpc
                store: root.store
            }
        }
    }
}
