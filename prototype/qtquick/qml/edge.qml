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
    // How long the pointer must rest on the edge before the panel slides out, so a stray touch
    // while reaching for something else does not open it.
    property int openDelay: 700
    property var edgeHost: null
    property var clipboardHistory: null
    property var ai: null
    // Right side: the window is a full-height strip while closed, so the pointer
    // anywhere along the edge opens the card at that height.
    property real stripHeight: 0
    property real entryY: 0
    property real cardTop: 0
    readonly property bool atLeft: side === "left"
    clip: true

    // The host widens or narrows the window in response.
    function widthRequested(wide) {
        if (!edgeHost)
            return
        if (atLeft) {
            edgeHost.setWide(wide)
            return
        }
        if (wide) {
            const rail = panelLoader.item
            const h = rail ? rail.wantedHeight : 300
            const w = rail ? rail.wantedWidth : panelWidth
            const strip = stripHeight > 0 ? stripHeight : height
            // The first request centres on the pointer; later ones keep the top
            // where it was so the tabs stay put while the module grows.
            if (!open)
                cardTop = entryY - rail.railHeight / 2
            const y = Math.max(8, Math.min(strip - h - 8, cardTop))
            edgeHost.setCard(true, Math.round(y), h, w)
        } else {
            edgeHost.setCard(false, 0, 0, 0)
        }
    }
    // The card follows its module's size while it is out.
    Connections {
        target: panelLoader.item
        enabled: !root.atLeft && root.open
        ignoreUnknownSignals: true
        function onWantedHeightChanged() { root.widthRequested(true) }
        function onWantedWidthChanged() { root.widthRequested(true) }
    }

    readonly property bool railPinned: !atLeft && panelLoader.item && panelLoader.item.pinned === true
    function pointerInside() {
        return hover.hovered || (edgeHost && edgeHost.pointerInside())
    }
    function openNow() {
        closeTimer.stop()
        settleTimer.stop()
        if (!open) {
            closeTimer.restart()
            if (!atLeft) {
                stripHeight = height
                entryY = hover.point.position.y
            }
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
    Timer { id: openTimer; interval: root.openDelay; onTriggered: if (hover.hovered) root.openNow() }
    Timer { id: closeTimer; interval: 380; onTriggered: { if (root.pointerInside() || root.railPinned) { if (root.open) closeTimer.restart() } else root.closeNow() } }
    Timer { id: settleTimer; interval: Math.round(DsTheme.motionMedium * 0.6) + 50; onTriggered: if (!root.open) root.widthRequested(false) }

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
        // On the right the window is the card itself and extends past the screen
        // edge so only its inner corners curve.
        // The left panel does the same mirrored: it reaches 24 px past the screen edge so only
        // its inner corners curve.
        width: root.atLeft ? root.panelWidth + 24 : root.width + 24
        height: parent.height
        x: root.open ? (root.atLeft ? -24 : 0) : (root.atLeft ? -width : root.width)
        color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.96 : 1.0)
        border.width: 1
        border.color: DsTheme.outline
        radius: DsTheme.radiusCard + 2
        // Out is a touch slower than in is to feel right, but closing is quicker than opening.
        Behavior on x { NumberAnimation { duration: root.open ? DsTheme.motionMedium : Math.round(DsTheme.motionMedium * 0.6); easing.type: root.open ? Easing.OutExpo : Easing.InQuad } }

        Loader {
            id: panelLoader
            x: root.atLeft ? 24 : 0
            width: root.atLeft ? root.panelWidth : root.width
            height: parent.height
            sourceComponent: root.atLeft ? essential : rail
        }
        TapHandler {
            // A click inside takes the keyboard so the panel's input can be typed in.
            onTapped: if (root.Window.window) root.Window.window.requestActivate()
        }
    }
    Component {
        id: essential
        DsEssentialPanel { store: root.store; tools: root.tools; ai: root.ai; popupController: root.popupController; monitorName: root.monitorName }
    }
    Component {
        id: rail
        DsRail {
            mrxIpc: root.mrxIpc
            store: root.store
            popupController: root.popupController
            monitorName: root.monitorName
            tools: root.tools
            clipboardHistory: root.clipboardHistory
        }
    }
}
