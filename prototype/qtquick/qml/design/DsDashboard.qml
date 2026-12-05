pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Clock, readings and quick controls. Anything the WM could not read is shown
// as unavailable and cannot be operated.
Item {
    id: root

    required property var mrxIpc
    property bool active: false
    property date now: new Date()
    readonly property var info: mrxIpc.system

    function known(key) { return info[key] !== undefined && info[key] !== null }
    function percentText(key) { return known(key) ? info[key] + "%" : "-" }

    onActiveChanged: if (active) { now = new Date(); mrxIpc.refreshSystem() }

    Timer {
        interval: 2000
        running: root.active
        repeat: true
        onTriggered: { root.now = new Date(); root.mrxIpc.refreshSystem() }
    }

    component Caption: Text {
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.4
    }

    DsDotText {
        x: 12
        y: 16
        text: Qt.formatTime(root.now, "HH:mm")
        pitch: 5
    }
    Caption {
        x: 12
        y: 62
        text: Qt.formatDate(root.now, "dddd, d MMMM yyyy").toUpperCase()
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: 12
        y: 16
        spacing: 14

        Repeater {
            model: [{ title: "CPU", key: "cpu_percent" }, { title: "RAM", key: "memory_percent" }]
            delegate: Column {
                id: reading
                required property var modelData
                spacing: 4
                Caption { text: reading.modelData.title }
                Text {
                    text: root.percentText(reading.modelData.key)
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBig
                }
            }
        }
    }

    Column {
        x: 12
        y: 90
        spacing: 8

        Repeater {
            model: [
                { title: "VOLUME", key: "volume_percent", control: "volume", minimum: 0 },
                { title: "BRIGHTNESS", key: "brightness_percent", control: "brightness", minimum: 1 }
            ]
            delegate: Column {
                id: level
                required property var modelData
                readonly property bool available: root.known(modelData.key)
                spacing: 6

                Caption {
                    text: level.modelData.title + "  ·  "
                          + (!level.available ? "UNAVAILABLE"
                             : level.modelData.control === "volume" && root.info.muted ? "MUTED"
                             : root.info[level.modelData.key] + "%")
                }
                DsDotSlider {
                    width: 324
                    dots: 24
                    label: level.modelData.title
                    enabled: level.available && root.mrxIpc.connected
                    value: level.available ? root.info[level.modelData.key] / 100 : 0
                    onMoved: function(requested) {
                        const percent = Math.max(level.modelData.minimum, Math.round(requested * 20) * 5)
                        if (percent !== root.info[level.modelData.key])
                            root.mrxIpc.control(level.modelData.control, percent)
                    }
                }
            }
        }
    }

    Row {
        x: 12
        y: 200
        spacing: 8

        DsChip {
            width: 103
            height: 30
            label: "MUTE"
            selected: root.info.muted === true
            enabled: root.known("muted") && root.mrxIpc.connected
            onClicked: root.mrxIpc.control("toggle_mute")
        }
        DsChip {
            width: 103
            height: 30
            label: root.known("wifi_enabled") ? "WI-FI" : "NO WI-FI"
            selected: root.info.wifi_enabled === true
            enabled: root.known("wifi_enabled") && root.mrxIpc.connected
            onClicked: root.mrxIpc.control("wifi", root.info.wifi_enabled ? 0 : 1)
        }
        DsChip {
            width: 102
            height: 30
            label: root.known("bluetooth_enabled") ? "BLUETOOTH" : "NO BT"
            selected: root.info.bluetooth_enabled === true
            enabled: root.known("bluetooth_enabled") && root.mrxIpc.connected
            onClicked: root.mrxIpc.control("bluetooth", root.info.bluetooth_enabled ? 0 : 1)
        }
    }

    Caption { x: 12; y: 250; text: "MEDIA" }
    Text {
        x: 12
        y: 270
        width: 324
        elide: Text.ElideRight
        textFormat: Text.PlainText
        color: root.known("media") ? DsTheme.ink : DsTheme.inkDim
        font.pixelSize: DsTheme.textBody
        text: !root.known("media") ? "Nothing playing"
              : root.info.media.title + (root.info.media.artist ? "  ·  " + root.info.media.artist : "")
    }
    Row {
        x: 12
        y: 304
        spacing: 8

        Repeater {
            model: [
                { title: "PREV", control: "previous_track" },
                { title: "PLAY / PAUSE", control: "play_pause" },
                { title: "NEXT", control: "next_track" }
            ]
            delegate: DsChip {
                required property var modelData
                width: 102
                height: 30
                label: modelData.title
                enabled: root.known("media") && root.mrxIpc.connected
                onClicked: root.mrxIpc.control(modelData.control)
            }
        }
    }
}
