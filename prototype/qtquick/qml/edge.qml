import QtQuick
import MRX.Probe 1.0

// A panel that slides out when the pointer touches a screen edge. The window is
// a thin strip while closed; the host widens it when asked.
Item {
    id: root
    property string side: "left"
    property int panelWidth: 400
    property var mrxIpc: null
    property var store: null
    property var tools: null
    property var popupController: null
    property string monitorName: ""
    property bool compositingAvailable: true
    property bool open: false
    property var edgeHost: null
    readonly property bool atLeft: side === "left"
    clip: true

    // The host widens or narrows the window in response.
    function widthRequested(wide) { if (edgeHost) edgeHost.setWide(wide) }

    function openNow() {
        closeTimer.stop()
        settleTimer.stop()
        if (!open) {
            widthRequested(true)
            open = true
        }
        if (Window.window)
            Window.window.requestActivate()
        if (atLeft && panelLoader.item && panelLoader.item.focusInput)
            panelLoader.item.focusInput()
    }
    function closeNow() {
        if (open) {
            open = false
            settleTimer.restart()
        }
    }

    HoverHandler {
        id: hover
        onHoveredChanged: {
            if (hovered) {
                closeTimer.stop()
                if (!root.open)
                    openTimer.restart()
            } else {
                openTimer.stop()
                if (root.open)
                    closeTimer.restart()
            }
        }
    }
    Timer { id: openTimer; interval: 90; onTriggered: if (hover.hovered) root.openNow() }
    Timer { id: closeTimer; interval: 500; onTriggered: if (!hover.hovered) root.closeNow() }
    Timer { id: settleTimer; interval: DsTheme.motionMedium + 60; onTriggered: if (!root.open) root.widthRequested(false) }

    // A faint handle shows where the edge is live.
    Rectangle {
        visible: !root.open
        width: 2
        height: Math.min(80, root.height / 3)
        radius: 1
        anchors.verticalCenter: parent.verticalCenter
        x: root.atLeft ? 0 : parent.width - width
        color: DsTheme.inkFaint
        opacity: 0.6
    }

    Rectangle {
        id: sheet
        width: root.panelWidth
        height: parent.height
        x: root.open ? (root.atLeft ? 0 : root.width - width) : (root.atLeft ? -width : root.width)
        color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.96 : 1.0)
        border.width: 1
        border.color: DsTheme.outline
        radius: root.atLeft ? 0 : DsTheme.radiusCard
        Behavior on x { NumberAnimation { duration: DsTheme.motionMedium; easing.type: Easing.OutExpo } }

        Loader {
            id: panelLoader
            anchors.fill: parent
            sourceComponent: root.atLeft ? essential : rail
        }
        TapHandler {
            // A click inside takes the keyboard so the panel's input can be typed in.
            onTapped: if (root.Window.window) root.Window.window.requestActivate()
        }
    }
    Component {
        id: essential
        DsEssentialPanel { store: root.store; tools: root.tools }
    }
    Component {
        id: rail
        DsRail {
            mrxIpc: root.mrxIpc
            store: root.store
            popupController: root.popupController
            monitorName: root.monitorName
        }
    }
}
