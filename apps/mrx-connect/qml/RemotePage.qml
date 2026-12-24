import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: !padArea.pressed && !scrollArea.pressed

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        CCard {
            width: parent.width
            title: "Touchpad"; icon: "mouse"
            Row {
                width: parent.width
                spacing: DsTheme.px(10)
                Rectangle {
                    id: pad
                    property real accX: 0
                    property real accY: 0
                    property real lx: 0
                    property real ly: 0
                    property bool moved: false
                    width: parent.width - DsTheme.px(54) - DsTheme.px(10)
                    height: DsTheme.px(240)
                    radius: DsTheme.radiusCard
                    color: DsTheme.surface
                    border.width: 1
                    border.color: padArea.pressed ? DsTheme.accent : DsTheme.outline
                    clip: true
                    Canvas {
                        anchors.fill: parent
                        renderTarget: Canvas.Image
                        property color dotColor: DsTheme.inkFaint
                        onDotColorChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        onPaint: {
                            const c = getContext("2d"); c.reset(); c.fillStyle = dotColor
                            const step = DsTheme.px(16)
                            for (let x = step / 2; x < width; x += step)
                                for (let y = step / 2; y < height; y += step) c.fillRect(x, y, 2, 2)
                        }
                    }
                    DsDotText { anchors.centerIn: parent; text: "TOUCHPAD"; pitch: DsTheme.px(3); color: DsTheme.inkFaint }
                    Timer {
                        interval: 16; repeat: true; running: pad.accX !== 0 || pad.accY !== 0
                        onTriggered: { Backend.pointerMove(pad.accX, pad.accY); pad.accX = 0; pad.accY = 0 }
                    }
                    MouseArea {
                        id: padArea
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: (m) => { pad.lx = m.x; pad.ly = m.y; pad.moved = false }
                        onPositionChanged: (m) => {
                            const dx = m.x - pad.lx, dy = m.y - pad.ly
                            if (Math.abs(dx) + Math.abs(dy) > 3) pad.moved = true
                            pad.accX += dx * 1.8; pad.accY += dy * 1.8
                            pad.lx = m.x; pad.ly = m.y
                        }
                        onClicked: if (!pad.moved) Backend.pointerClick("single")
                        // The first tap has already gone out as a click; a second one makes the double click.
                        onDoubleClicked: Backend.pointerClick("single")
                    }
                }
                Rectangle {
                    width: DsTheme.px(54); height: pad.height
                    radius: DsTheme.radiusCard; color: DsTheme.surface
                    border.width: 1; border.color: scrollArea.pressed ? DsTheme.accent : DsTheme.outline
                    Text { anchors.centerIn: parent; rotation: -90; text: "SCROLL"; color: DsTheme.inkFaint; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro; font.letterSpacing: 3 }
                    MouseArea {
                        id: scrollArea
                        property real ly: 0
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: (m) => ly = m.y
                        onPositionChanged: (m) => { Backend.pointerScroll((m.y - ly) * 1.2); ly = m.y }
                    }
                }
            }
            Row {
                spacing: DsTheme.px(8)
                CButton { label: "Left"; onClicked: Backend.pointerClick("single") }
                CButton { label: "Middle"; onClicked: Backend.pointerClick("middle") }
                CButton { label: "Right"; onClicked: Backend.pointerClick("right") }
                CButton { label: "Double"; onClicked: Backend.pointerClick("double") }
                CButton { icon: "up"; label: "Scroll up"; onClicked: Backend.pointerScrollStep(-1) }
                CButton { label: "Scroll down"; onClicked: Backend.pointerScrollStep(1) }
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                text: "For the touchpad and scrolling, turn on the KDE Connect accessibility service on the phone."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }

        CCard {
            id: kbCard
            width: parent.width
            title: "Keyboard"; icon: "keyboard"

            // Auto uses adb whenever a phone is on adb (works with any keyboard), else the KDE Connect keyboard.
            readonly property bool viaAdb: Mirror.keyMethod === "adb" || (Mirror.keyMethod === "auto" && NetWatch.adbReady)
            function isAscii(t) { return /^[\x09\x0a\x0d\x20-\x7e]*$/.test(t) }
            function typeNow(t) {
                if (t.length === 0) return
                if (viaAdb && isAscii(t)) Mirror.adbType(t)
                else if (viaAdb && Mirror.keyMethod === "adb") Backend.toast("adb types plain English letters, digits and symbols only. Choose Auto or KDE Connect keyboard for other scripts.", true)
                else Backend.typeText(t)
            }
            function keyNow(kdeKey, androidKey) { if (viaAdb) Mirror.adbKey(androidKey); else Backend.pressKey(kdeKey) }

            Row {
                width: parent.width
                spacing: DsTheme.px(8)
                CField { id: kb; width: parent.width - typeBtn.width - DsTheme.px(8); placeholder: "Type here, press Enter to send"; onAccepted: { kbCard.typeNow(text); clear() } }
                CButton { id: typeBtn; label: "Type"; icon: "send"; primary: true; onClicked: { kbCard.typeNow(kb.text); kb.clear() } }
            }
            Flow {
                width: parent.width; spacing: DsTheme.px(8)
                Repeater {
                    model: [{ l: "Auto", v: "auto", w: 80 }, { l: "adb (any keyboard)", v: "adb", w: 170 }, { l: "KDE Connect keyboard", v: "kde", w: 190 }]
                    delegate: DsChip {
                        required property var modelData
                        height: DsTheme.px(30); width: DsTheme.px(modelData.w)
                        label: modelData.l; selected: Mirror.keyMethod === modelData.v
                        onClicked: Mirror.keyMethod = modelData.v
                    }
                }
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: kbCard.viaAdb ? "Typing goes over adb into the field that is focused on the phone, whatever keyboard it shows. Plain English letters, digits and symbols only."
                                    : "Typing goes through KDE Connect and only arrives while KDE Connect Remote Keyboard is the active keyboard and a text field is focused (phone: Settings, System, Keyboard, On-screen keyboard, turn on KDE Connect Remote Keyboard; tap a field and pick it from the keyboard switcher). With the phone on adb, Auto types without that."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            Flow {
                width: parent.width
                spacing: DsTheme.px(8)
                CButton { label: "Enter"; onClicked: kbCard.keyNow(12, 66) }
                CButton { label: "Backspace"; onClicked: kbCard.keyNow(1, 67) }
                CButton { label: "Tab"; onClicked: kbCard.keyNow(2, 61) }
                CButton { label: "Esc"; onClicked: kbCard.keyNow(14, 111) }
                CButton { label: "Delete"; onClicked: kbCard.keyNow(13, 112) }
                CButton { label: "Left"; onClicked: kbCard.keyNow(4, 21) }
                CButton { label: "Up"; onClicked: kbCard.keyNow(5, 19) }
                CButton { label: "Down"; onClicked: kbCard.keyNow(7, 20) }
                CButton { label: "Right"; onClicked: kbCard.keyNow(6, 22) }
            }
        }
    }
}
