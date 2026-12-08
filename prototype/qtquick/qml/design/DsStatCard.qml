import QtQuick
import MRX.Probe 1.0

// Hover card for a reading in the top bar: the value and a short history graph.
Item {
    id: root
    required property var mrxIpc
    property var tools: null
    property string kind: "cpu"

    readonly property var sys: mrxIpc.system
    readonly property var history: kind === "cpu" ? mrxIpc.cpuHistory : kind === "memory" ? mrxIpc.memoryHistory : []
    readonly property string title: ({ cpu: "PROCESSOR", memory: "MEMORY", volume: "VOLUME", battery: "BATTERY",
                                        gpu: "GRAPHICS", disk: "STORAGE", wifi: "WI-FI", bluetooth: "BLUETOOTH", notifications: "NOTIFICATIONS" })[kind] || kind.toUpperCase()
    readonly property string valueText: {
        const s = sys
        if (kind === "cpu") return s.cpu_percent !== undefined ? s.cpu_percent + "%" : "-"
        if (kind === "memory") return s.memory_percent !== undefined ? s.memory_percent + "%" : "-"
        if (kind === "gpu") return gpuValue >= 0 ? gpuValue + "%" : "-"
        if (kind === "disk") return diskValue >= 0 ? diskValue + "%" : "-"
        if (kind === "volume") return s.muted ? "MUTED" : (s.volume_percent !== undefined ? s.volume_percent + "%" : "-")
        if (kind === "battery") return s.battery_percent !== undefined ? s.battery_percent + "%" : "-"
        if (kind === "wifi") return s.wifi_enabled === false ? "OFF" : "ON"
        if (kind === "bluetooth") return s.bluetooth_enabled === false ? "OFF" : "ON"
        return mrxIpc.doNotDisturb ? "SILENCED" : "ON"
    }
    readonly property int gpuValue: tools && tools.metrics.vram !== undefined ? tools.metrics.vram : (tools.metrics.gpu !== undefined ? tools.metrics.gpu : -1)
    readonly property int diskValue: tools && tools.metrics.disk !== undefined ? tools.metrics.disk : -1
    readonly property bool resource: kind === "cpu" || kind === "memory" || kind === "gpu" || kind === "disk"
    readonly property string detail: {
        if (kind === "wifi") return tools && tools.quick.ssid ? "Connected to " + tools.quick.ssid : (sys.wifi_enabled === false ? "Wi-Fi is off" : "Not connected")
        if (kind === "bluetooth") return sys.bluetooth_enabled === false ? "Bluetooth is off"
                                       : (tools && tools.bluetoothConnected ? "Connected: " + tools.bluetoothConnected + (tools.bluetoothDevices.length > 0 && tools.bluetoothDevices[0].battery >= 0 ? "  " + tools.bluetoothDevices[0].battery + "%" : "") : "No device connected")
        if (kind === "volume") return "Scroll or click to adjust"
        if (kind === "notifications") return mrxIpc.doNotDisturb ? "Do not disturb is on" : "Click to open the list"
        return ""
    }
    readonly property bool graph: kind === "cpu" || kind === "memory"

    Text {
        x: 20
        y: 18
        text: root.title
        color: DsTheme.inkDim
        font.family: DsTheme.monoFamily
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 2.4
    }
    Text {
        x: 20
        y: 36
        text: root.valueText
        color: DsTheme.ink
        font.family: DsTheme.monoFamily
        font.pixelSize: 30
    }
    Text {
        visible: root.graph
        anchors.right: parent.right
        anchors.rightMargin: 20
        y: 22
        text: "LAST 2 MIN"
        color: DsTheme.inkFaint
        font.family: DsTheme.monoFamily
        font.pixelSize: DsTheme.textMicro
    }
    Canvas {
        id: chart
        visible: root.graph
        x: 20
        y: 84
        width: parent.width - 40
        height: 56
        renderTarget: Canvas.Image
        Connections {
            target: root.mrxIpc
            function onSystemChanged() { chart.requestPaint() }
        }
        onVisibleChanged: if (visible) requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const data = root.history || []
            const n = 60
            const step = width / n
            for (let i = 0; i < n; ++i) {
                const index = data.length - n + i
                const v = index >= 0 ? data[index] : 0
                const h = Math.max(1, v / 100 * (height - 2))
                ctx.fillStyle = index < 0 ? Qt.alpha(DsTheme.ink, 0.15)
                                : v >= 90 ? DsTheme.accent : Qt.alpha(DsTheme.ink, 0.9)
                ctx.fillRect(i * step + 1, height - h, Math.max(1, step - 2), h)
            }
        }
    }
    // Every reading at a glance, whichever one was hovered.
    Text {
        visible: !root.resource
        x: 20
        y: 84
        width: parent.width - 40
        wrapMode: Text.WordWrap
        text: root.detail
        color: DsTheme.inkDim
        font.family: DsTheme.sansFamily
        font.pixelSize: DsTheme.textSmall
    }
    Column {
        visible: root.resource
        x: 20
        y: root.graph ? 152 : 92
        width: parent.width - 40
        spacing: 7
        Repeater {
            model: [
                { name: "CPU", value: root.sys.cpu_percent !== undefined ? root.sys.cpu_percent : -1, extra: root.tools && root.tools.metrics.cpuTemp > 0 ? root.tools.metrics.cpuTemp + "°C" : "" },
                { name: "RAM", value: root.sys.memory_percent !== undefined ? root.sys.memory_percent : -1, extra: "" },
                { name: root.tools && root.tools.metrics.vram !== undefined ? "VRAM" : "GPU", value: root.gpuValue, extra: (root.tools && root.tools.metrics.vramUsedMb > 0 ? Math.round(root.tools.metrics.vramUsedMb) + "/" + Math.round(root.tools.metrics.vramTotalMb) + "M  " : "") + (root.tools && root.tools.metrics.gpuTemp > 0 ? root.tools.metrics.gpuTemp + "°C" : "") },
                { name: "SSD", value: root.diskValue, extra: root.tools && root.tools.metrics.diskFreeGb >= 0 ? root.tools.metrics.diskFreeGb + "G free of " + root.tools.metrics.diskTotalGb + "G" : "" }
            ]
            delegate: Item {
                id: row
                required property var modelData
                width: parent.width
                height: 14
                Text {
                    text: row.modelData.name
                    color: DsTheme.inkDim
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 10
                    anchors.verticalCenter: parent.verticalCenter
                }
                Rectangle {
                    x: 40
                    width: parent.width - 40 - 74
                    height: 4
                    radius: 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.alpha(DsTheme.ink, 0.12)
                    Rectangle {
                        width: parent.width * Math.max(0, row.modelData.value) / 100
                        height: parent.height
                        radius: 2
                        color: row.modelData.value >= 90 ? DsTheme.accent : DsTheme.ink
                    }
                }
                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.value >= 0 ? row.modelData.value + "%" + (row.modelData.extra ? "  " + row.modelData.extra : "") : "-"
                    color: DsTheme.ink
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 10
                }
            }
        }
    }
}
