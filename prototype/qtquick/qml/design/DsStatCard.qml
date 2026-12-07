import QtQuick
import MRX.Probe 1.0

// Hover card for a reading in the top bar: the value and a short history graph.
Item {
    id: root
    required property var mrxIpc
    property string kind: "cpu"

    readonly property var sys: mrxIpc.system
    readonly property var history: kind === "cpu" ? mrxIpc.cpuHistory : kind === "memory" ? mrxIpc.memoryHistory : []
    readonly property string title: ({ cpu: "PROCESSOR", memory: "MEMORY", volume: "VOLUME", battery: "BATTERY",
                                        wifi: "WI-FI", bluetooth: "BLUETOOTH", notifications: "NOTIFICATIONS" })[kind] || kind.toUpperCase()
    readonly property string valueText: {
        const s = sys
        if (kind === "cpu") return s.cpu_percent !== undefined ? s.cpu_percent + "%" : "-"
        if (kind === "memory") return s.memory_percent !== undefined ? s.memory_percent + "%" : "-"
        if (kind === "volume") return s.muted ? "MUTED" : (s.volume_percent !== undefined ? s.volume_percent + "%" : "-")
        if (kind === "battery") return s.battery_percent !== undefined ? s.battery_percent + "%" : "-"
        if (kind === "wifi") return s.wifi_enabled === false ? "OFF" : "ON"
        if (kind === "bluetooth") return s.bluetooth_enabled === false ? "OFF" : "ON"
        return mrxIpc.doNotDisturb ? "SILENCED" : "ON"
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
        y: 88
        width: parent.width - 40
        height: parent.height - y - 20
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
    Text {
        visible: !root.graph
        x: 20
        y: 92
        width: parent.width - 40
        wrapMode: Text.WordWrap
        text: "Click for details"
        color: DsTheme.inkFaint
        font.family: DsTheme.sansFamily
        font.pixelSize: DsTheme.textSmall
    }
}
