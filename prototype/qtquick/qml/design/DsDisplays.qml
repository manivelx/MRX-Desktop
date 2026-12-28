pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Connected screens as MRX sees them, with the active one marked.
Item {
    id: root
    required property var mrxIpc
    property var tools: null
    property int brightness: 100
    property int kelvin: 6500
    property var rates: []
    readonly property string activeName: mrxIpc.activeMonitor || ""

    // The readings come from mrx-display; they arrive as signals so the interface never waits for it.
    function requestRates() {
        if (tools && activeName !== "")
            tools.loadRefreshRates(activeName)
        else
            rates = []
    }
    function reload() {
        if (!tools)
            return
        tools.loadBrightness()
        kelvin = tools.nightTemperature()
        requestRates()
    }
    Component.onCompleted: reload()
    onVisibleChanged: if (visible) reload()
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onDisplayChanged() { refreshDelay.restart() }
        function onBrightnessReady(level) { root.brightness = level }
        function onRefreshRatesReady(output, list) {
            if (output === root.activeName)
                root.rates = list
        }
    }
    Timer { id: refreshDelay; interval: 700; onTriggered: root.requestRates() }

    DsDotText { x: 16; y: 18; pitch: 2.6; text: "DISPLAYS" }
    Column {
        x: 16
        y: 60
        width: parent.width - 32
        spacing: 8
        Repeater {
            model: root.mrxIpc.monitors
            delegate: Rectangle {
                id: card
                required property var modelData
                readonly property bool active: modelData.name === root.mrxIpc.activeMonitor
                width: parent.width
                height: 48
                radius: DsTheme.radiusChip
                color: DsTheme.surface2
                border.width: active ? 1 : 0
                border.color: DsTheme.accent
                Rectangle {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: 28
                    radius: 4
                    color: "transparent"
                    border.width: 2
                    border.color: card.active ? DsTheme.accent : DsTheme.inkDim
                }
                Column {
                    x: 72
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        textFormat: Text.PlainText
                        text: card.modelData.name
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: card.modelData.width + " × " + card.modelData.height
                              + (card.active ? "  ·  ACTIVE" : "")
                        color: DsTheme.inkDim
                        font.pixelSize: DsTheme.textMicro
                        font.letterSpacing: 1.2
                    }
                }
            }
        }
    }
    Column {
        id: controls
        x: 16
        y: 60 + Math.max(1, root.mrxIpc.monitors.length) * 56 + 8
        width: parent.width - 32
        spacing: 8
        visible: root.tools !== null

        Text { text: "REFRESH RATE"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textMicro; font.letterSpacing: 1.2 }
        Flow {
            width: parent.width
            spacing: 6
            Repeater {
                model: root.rates
                delegate: Rectangle {
                    id: chip
                    required property string modelData
                    readonly property bool current: modelData.endsWith("*")
                    readonly property int hz: parseInt(modelData)
                    width: 58
                    height: 26
                    radius: DsTheme.radiusChip
                    color: current ? DsTheme.accent : DsTheme.surface2
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: chip.hz + " Hz"
                        color: chip.current ? DsTheme.surface : DsTheme.ink
                        font.pixelSize: DsTheme.textMicro
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.tools.setRefreshRate(root.activeName, chip.hz)
                    }
                }
            }
            Text {
                visible: root.rates.length === 0
                text: "Only one rate available"
                color: DsTheme.inkFaint
                font.pixelSize: DsTheme.textMicro
            }
        }

        Text { topPadding: 6; text: "BRIGHTNESS  " + root.brightness + "%"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textMicro; font.letterSpacing: 1.2 }
        DsDotSlider {
            width: parent.width
            dots: 36
            label: "Brightness"
            value: root.brightness / 100
            onMoved: requested => {
                root.brightness = Math.max(5, Math.round(requested * 20) * 5)
                root.tools.setBrightness(root.brightness)
            }
        }

        Text {
            textFormat: Text.PlainText
            topPadding: 6
            text: "NIGHT LIGHT  " + (root.kelvin < 6500 ? root.kelvin + " K" : "OFF")
            color: DsTheme.inkDim
            font.pixelSize: DsTheme.textMicro
            font.letterSpacing: 1.2
        }
        DsDotSlider {
            width: parent.width
            dots: 36
            label: "Night light intensity"
            // Right is stronger (warmer): 6500 K is off, 2500 K is the warmest.
            value: (6500 - root.kelvin) / 4000
            onMoved: requested => {
                root.kelvin = Math.round((6500 - requested * 4000) / 100) * 100
                root.tools.setNightTemperature(root.kelvin)
            }
        }
    }
    Text {
        visible: root.tools === null
        x: 16
        y: parent.height - 34
        width: parent.width - 32
        text: "Layout is read from X11. Arrange screens with xrandr or arandr."
        color: DsTheme.inkFaint
        font.pixelSize: DsTheme.textMicro
        wrapMode: Text.Wrap
    }
}
