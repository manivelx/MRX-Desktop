import QtQuick
import MRX.Probe 1.0

// A panel that slides out when the pointer touches a screen edge. The window never changes
// size (a resize shows as a ghost and a blink in the compositor): it is as wide as the open
// panel and as tall as the screen, transparent, and the host makes only the live part of it
// (the open card, or a thin strip at the edge) take the pointer.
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
    property int openDelay: 300
    property var edgeHost: null
    property var clipboardHistory: null
    property var ai: null
    // Right side: the pointer anywhere along the edge opens the card at that height. The card
    // is drawn inside the window at cardY, cardW x cardH; the left panel fills its window.
    property real entryY: 0
    property real cardTop: 0
    property real cardY: 0
    property real cardW: panelWidth
    property real cardH: height
    readonly property bool atLeft: side === "left"
    clip: true

    // Tell the host which part of the window is live: the card while it is out, the strip
    // once it has slid away.
    function widthRequested(wide) {
        if (!edgeHost)
            return
        if (!wide) {
            edgeHost.setLive(false, 0, 0, 0, 0)
            return
        }
        if (atLeft) {
            edgeHost.setLive(true, 0, 0, width, height)
            return
        }
        const rail = panelLoader.item
        const h = rail ? rail.wantedHeight : 300
        const w = rail ? rail.wantedWidth : panelWidth
        // The first request centres on the pointer; later ones keep the top
        // where it was so the tabs stay put while the module grows.
        if (!open)
            cardTop = entryY - (rail ? rail.railHeight : h) / 2
        cardY = Math.round(Math.max(8, Math.min(height - h - 8, cardTop)))
        cardW = w
        cardH = h
        edgeHost.setLive(true, Math.round(width - w), cardY, Math.round(w), Math.round(h))
    }
    // A monitor change while the panel is out: keep the live rectangle on the card.
    onHeightChanged: if (open) widthRequested(true)
    // The card follows its module's size while it is out.
    Connections {
        target: panelLoader.item
        enabled: !root.atLeft && root.open
        ignoreUnknownSignals: true
        function onWantedHeightChanged() { root.widthRequested(true) }
        function onWantedWidthChanged() { root.widthRequested(true) }
    }

    // A file is being carried out of the left panel: it stays open while the drag runs and after
    // the drop, until the pointer is back on it or a click lands outside (then it closes).
    property bool dragHold: false
    property bool afterDrop: false
    readonly property bool held: dragHold || afterDrop
    Connections {
        target: panelLoader.item
        enabled: root.atLeft
        ignoreUnknownSignals: true
        function onDragRunning(running) {
            if (running) {
                root.dragHold = true
                dragGuard.restart()
            } else {
                root.dragHold = false
                dragGuard.stop()
                root.afterDrop = true
                dropWatch.restart()
                dropGiveUp.restart()
            }
        }
    }
    // Never stuck: the drag lets go after 20 s, the wait after a drop after 30 s.
    Timer { id: dragGuard; interval: 20000; onTriggered: { root.dragHold = false; root.afterDrop = false; closeTimer.restart() } }
    Timer { id: dropGiveUp; interval: 30000; onTriggered: { root.afterDrop = false; closeTimer.restart() } }
    Timer {
        id: dropWatch
        interval: 80
        repeat: true
        running: root.afterDrop
        onTriggered: {
            const state = root.edgeHost ? root.edgeHost.pointerState() : 0
            if (state === 0) {            // back on the panel: ordinary hover rules again
                root.afterDrop = false
                dropGiveUp.stop()
            } else if (state === 2) {     // a click outside
                root.afterDrop = false
                dropGiveUp.stop()
                root.closeNow()
            }
        }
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
            if (!atLeft)
                entryY = hover.point.position.y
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
    Timer { id: closeTimer; interval: 380; onTriggered: { if (root.pointerInside() || root.railPinned || root.held) { if (root.open) closeTimer.restart() } else root.closeNow() } }
    Timer { id: settleTimer; interval: 270; onTriggered: if (!root.open) root.widthRequested(false) }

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

    // Where the card is: the whole window on the left; against the right edge, at the height
    // the pointer entered, on the right. It follows its module's size while it is out.
    Item {
        id: cardArea
        x: root.atLeft ? 0 : root.width - root.cardW
        y: root.atLeft ? 0 : root.cardY
        width: root.atLeft ? root.panelWidth : root.cardW
        height: root.atLeft ? root.height : root.cardH

        Rectangle {
            id: sheet
            // The sheet reaches 24 px past the screen edge so only its inner corners curve.
            width: cardArea.width + 24
            height: cardArea.height
            x: root.open ? (root.atLeft ? -24 : 0) : (root.atLeft ? -width : cardArea.width)
            color: Qt.alpha(DsTheme.surface, root.compositingAvailable ? 0.96 : 1.0)
            border.width: 1
            border.color: DsTheme.outline
            radius: DsTheme.radiusCard + 2
            // Out is a touch slower than in is to feel right, but closing is quicker than opening.
            Behavior on x { NumberAnimation { duration: DsTheme.animate ? (root.open ? 280 : 220) : 0; easing.type: root.open ? Easing.OutCubic : Easing.InOutCubic } }

            Loader {
                id: panelLoader
                x: root.atLeft ? 24 : 0
                width: root.atLeft ? root.panelWidth : root.cardW
                height: parent.height
                sourceComponent: root.atLeft ? essential : rail
            }
            TapHandler {
                // A click inside takes the keyboard so the panel's input can be typed in.
                onTapped: if (root.Window.window) root.Window.window.requestActivate()
            }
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
            open: root.open
        }
    }
}
