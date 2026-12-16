import QtQuick
import QtQuick.Effects
import MRX.Probe 1.0

// Wallpaper changer: a coverflow carousel. Left/Right (or the wheel) turn it, Enter or a
// click on the middle card applies the wallpaper, a click on a side card brings it to the
// middle, Esc closes. Previews are decoded small, and nothing runs while the page is hidden.
FocusScope {
    id: root
    property var mrxIpc: null
    property var tools: null
    property bool active: false
    signal closeRequested()

    property var items: []
    property real position: 0               // animated, fractional index in the middle
    property int target: 0                  // unbounded, so the carousel turns round and round
    readonly property int centre: items.length > 0 ? wrap(target) : 0
    function wrap(i) { const n = items.length; return ((i % n) + n) % n }
    function shortest(x) { const n = items.length; x %= n; if (x > n / 2) x -= n; if (x < -n / 2) x += n; return x }
    readonly property string current: mrxIpc && mrxIpc.settings.appearance ? (mrxIpc.settings.appearance.wallpaper || "") : ""
    readonly property real cardW: 300
    readonly property real cardH: 169

    function open() {
        items = tools ? tools.wallpapers(current) : []
        let start = 0
        for (let i = 0; i < items.length; ++i)
            if (items[i].value === current) { start = i; break }
        target = start
        slide.stop()                        // no slide on opening
        position = start
        forceActiveFocus()
    }
    function move(delta) {
        if (items.length === 0) return
        target = target + delta
    }
    function apply() {
        if (items.length === 0 || !mrxIpc) return
        mrxIpc.setSetting("appearance.wallpaper", items[centre].value)
    }
    NumberAnimation {
        id: slide
        target: root
        property: "position"
        duration: DsTheme.motionSlow
        easing.type: Easing.OutCubic
        running: false
    }
    onTargetChanged: { slide.stop(); slide.from = position; slide.to = target; slide.start() }

    Keys.onLeftPressed: move(-1)
    Keys.onRightPressed: move(1)
    Keys.onReturnPressed: apply()
    Keys.onEnterPressed: apply()
    Keys.onEscapePressed: root.closeRequested()

    Text {
        x: 24
        y: 20
        text: "W A L L P A P E R"
        color: DsTheme.accent
        font.family: DsTheme.monoFamily
        font.pixelSize: 11
    }
    Text {
        anchors.right: parent.right
        anchors.rightMargin: 24
        y: 20
        text: "←  →  browse     ENTER  apply     ESC  close"
        color: DsTheme.inkFaint
        font.family: DsTheme.monoFamily
        font.pixelSize: 10
    }

    // The coverflow stage.
    Item {
        id: stage
        anchors.fill: parent
        anchors.topMargin: 44
        anchors.bottomMargin: 70
        clip: false

        Repeater {
            model: root.active ? root.items : []
            delegate: Item {
                id: card
                required property int index
                required property var modelData
                readonly property real d: root.shortest(index - root.position)
                readonly property real ad: Math.abs(d)
                visible: ad < 3.6
                width: root.cardW
                height: root.cardH
                // Side cards tuck behind the middle one and shrink; the middle one is largest.
                x: stage.width / 2 - width / 2 + Math.sign(d) * (ad < 1 ? ad * 250 : 250 + (ad - 1) * 96)
                y: stage.height / 2 - height / 2
                z: 100 - ad * 10
                scale: 1.34 - Math.min(ad, 2.2) * 0.2
                // With few pictures a card crosses to the other side while visible; it fades there.
                opacity: Math.max(0, 1 - Math.max(0, ad - 1.2) * 0.42)
                         * (root.items.length > 4 && root.items.length < 8 ? Math.min(1, (root.items.length / 2 - ad) * 2) : 1)
                transform: Rotation {
                    origin.x: card.width / 2
                    origin.y: card.height / 2
                    axis { x: 0; y: 1; z: 0 }
                    angle: -Math.max(-1, Math.min(1, card.d)) * 38
                }

                // The card is tilted and scaled; a tilted quad has hard, stair-stepped edges. It is
                // drawn into a padded, smoothed texture (twice the size, for the scale-up) so the
                // edges are filtered instead.
                Item {
                    id: faceWrap
                    anchors.fill: parent
                    anchors.margins: -6
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * 2, height * 2)
                    layer.mipmap: true
                    Item {
                        id: face
                        anchors.fill: parent
                        anchors.margins: 6
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -2
                        radius: 12
                        color: "transparent"
                        border.width: card.ad < 0.5 ? 2 : 1
                        border.color: card.modelData.value === root.current ? DsTheme.accent
                                      : (card.ad < 0.5 ? DsTheme.ink : DsTheme.outline)
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: DsTheme.surface3
                        // A clipped Rectangle keeps square corners, so the picture is masked instead.
                        Item {
                            id: cardMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true
                            layer.smooth: true
                            // The cards are drawn scaled and tilted; a mask rendered at card size would
                            // be stretched and blur the edge, so it is rendered at 4x and sampled down.
                            layer.textureSize: Qt.size(width * 2, height * 2)
                            layer.mipmap: true
                            Rectangle { anchors.fill: parent; radius: 10 }
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: cardImage
                            autoPaddingEnabled: false
                            maskEnabled: true
                            maskSource: cardMask
                        }
                        Image {
                            id: cardImage
                            visible: false
                            anchors.fill: parent
                            source: card.modelData.preview
                            asynchronous: true
                            cache: false
                            fillMode: Image.PreserveAspectCrop
                            smooth: true
                            mipmap: true
                            antialiasing: true
                            sourceSize: Qt.size(root.cardW * 2, root.cardH * 2)
                        }
                        Rectangle {          // darkens the side cards
                            anchors.fill: parent
                            radius: 10
                            color: "#000000"
                            opacity: Math.min(0.6, card.ad * 0.3)
                        }
                        Rectangle {          // marks the wallpaper in use
                            visible: card.modelData.value === root.current
                            x: 8; y: 8
                            width: inUse.implicitWidth + 14; height: 18; radius: 9
                            color: DsTheme.accent
                            Text {
                                id: inUse
                                anchors.centerIn: parent
                                text: "IN USE"
                                color: DsTheme.accentInk
                                font.family: DsTheme.monoFamily
                                font.pixelSize: 8
                                font.letterSpacing: 1
                            }
                        }
                    }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        // Counted from the card the carousel is heading to, so a click during
                        // the slide still lands on the clicked picture.
                        if (card.index === root.centre) root.apply()
                        else { root.target += root.shortest(card.index - root.centre); root.forceActiveFocus() }
                    }
                }
            }
        }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => root.move(event.angleDelta.y > 0 || event.angleDelta.x > 0 ? -1 : 1)
        }
    }

    // Name and position under the stage.
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - 62
        text: root.items.length > 0 ? (root.items[root.centre] || { name: "" }).name : "No wallpapers found"
        color: DsTheme.ink
        font.pixelSize: DsTheme.textBody
        font.weight: Font.DemiBold
    }
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - 36
        spacing: 6
        Repeater {
            model: root.active ? root.items.length : 0
            delegate: Rectangle {
                required property int index
                width: index === root.centre ? 18 : 6
                height: 6
                radius: 3
                color: index === root.centre ? DsTheme.accent : DsTheme.outline
                Behavior on width { NumberAnimation { duration: DsTheme.motionFast; easing.type: Easing.OutCubic } }
            }
        }
    }
}
