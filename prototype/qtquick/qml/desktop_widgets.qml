import QtQuick
import MRX.Probe 1.0

// One window per monitor and part (column or disc) of the desktop widgets. The window is
// only as big as its part, so the clock's one-second tick redraws that small area and the
// wallpaper window behind it never repaints. The host places the window from windowRect.
Item {
    id: root
    property var mrxIpc: null
    property var store: null
    property string part: "column"
    property real monitorWidth: 1920
    property real monitorHeight: 1080
    // The window this part needs, in whole monitor pixels.
    readonly property rect windowRect: {
        const c = widgets.contentRect
        const x = Math.floor(c.x)
        const y = Math.floor(c.y)
        return Qt.rect(x, y, Math.ceil(c.x + c.width) - x, Math.ceil(c.y + c.height) - y)
    }

    DsDesktopWidgets {
        id: widgets
        part: root.part
        x: -root.windowRect.x
        y: -root.windowRect.y
        width: root.monitorWidth
        height: root.monitorHeight
        mrxIpc: root.mrxIpc
        store: root.store
    }
}
