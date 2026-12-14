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
                        onDoubleClicked: Backend.pointerClick("double")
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
                text: "The phone needs the KDE Connect accessibility permission for the touchpad and scrolling."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }

        CCard {
            width: parent.width
            title: "Keyboard"; icon: "keyboard"
            Row {
                width: parent.width
                spacing: DsTheme.px(8)
                CField { id: kb; width: parent.width - typeBtn.width - DsTheme.px(8); placeholder: "Type here, press Enter to send"; onAccepted: { Backend.typeText(text); clear() } }
                CButton { id: typeBtn; label: "Type"; icon: "send"; primary: true; onClicked: { Backend.typeText(kb.text); kb.clear() } }
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Typing only reaches the phone while KDE Connect Remote Keyboard is the active keyboard and a text field is focused. On the phone: Settings, System, Keyboard, On-screen keyboard, turn on KDE Connect Remote Keyboard; then tap a text field and pick it from the keyboard switcher."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            Flow {
                width: parent.width
                spacing: DsTheme.px(8)
                CButton { label: "Enter"; onClicked: Backend.pressKey(12) }
                CButton { label: "Backspace"; onClicked: Backend.pressKey(1) }
                CButton { label: "Tab"; onClicked: Backend.pressKey(2) }
                CButton { label: "Esc"; onClicked: Backend.pressKey(14) }
                CButton { label: "Delete"; onClicked: Backend.pressKey(13) }
                CButton { label: "Left"; onClicked: Backend.pressKey(4) }
                CButton { label: "Up"; onClicked: Backend.pressKey(5) }
                CButton { label: "Down"; onClicked: Backend.pressKey(7) }
                CButton { label: "Right"; onClicked: Backend.pressKey(6) }
            }
        }
    }
}
