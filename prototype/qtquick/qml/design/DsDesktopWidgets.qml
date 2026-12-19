pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Widgets drawn on the wallpaper window, below every application.
Item {
    id: root
    property var mrxIpc: null
    property var store: null
    readonly property real k: Math.max(0.6, height / 1080)
    property date now: new Date()
    readonly property var system: mrxIpc && mrxIpc.system ? mrxIpc.system : ({})
    readonly property bool playing: system.media ? !!system.media.playing : false

    // Media and CPU readings for the rhythm and load glyph modes.
    Timer {
        interval: 5000
        running: root.visible && root.mrxIpc !== null && root.store !== null
                 && (root.store.glyphMode === "rhythm" || root.store.glyphMode === "load")
        repeat: true
        triggeredOnStart: true
        onTriggered: root.mrxIpc.refreshSystem()
    }
    Timer {
        interval: 1000
        running: root.visible
        repeat: true
        onTriggered: root.now = new Date()
    }

    // "all" draws everything (one window); "column" or "disc" draws just that part, for a
    // window of its own (see desktop_widgets.qml), so the one-second clock tick only redraws
    // that small window and never the monitor-sized wallpaper.
    property string part: "all"
    // Where the shown part sits on the monitor, in monitor pixels.
    readonly property rect contentRect: part === "disc"
        ? Qt.rect(disc.x, disc.y, disc.width, disc.height)
        : Qt.rect(column.x, column.y, column.width, column.height)

    component Card: Rectangle {
        radius: 18 * root.k
        color: Qt.alpha("#0b0b0b", 0.9)
        border.width: 1
        border.color: "#1c1c1c"
    }

    Column {
        id: column
        visible: root.part !== "disc"
        x: 48 * root.k
        y: 62 * root.k
        spacing: 10 * root.k

        Row {
            spacing: 8 * root.k
            Card {
                width: 145 * root.k
                height: 145 * root.k
                Column {
                    anchors.centerIn: parent
                    spacing: 6 * root.k
                    DsDotText { pitch: 4.4 * root.k; text: Qt.formatTime(root.now, "HH") }
                    DsDotText { pitch: 4.4 * root.k; text: Qt.formatTime(root.now, "mm") }
                }
            }
            Card {
                id: analog
                width: 130 * root.k
                height: 145 * root.k
                readonly property real r: Math.min(width, height) * 0.38
                Repeater {
                    model: 12
                    Item {
                        required property int index
                        x: analog.width / 2
                        y: analog.height / 2
                        rotation: index * 30
                        Rectangle {
                            x: -width / 2
                            y: -analog.r
                            width: 2 * root.k
                            height: (parent.index % 3 === 0 ? 7 : 4) * root.k
                            color: "#8a8a8a"
                        }
                    }
                }
                component Hand: Rectangle {
                    property real angle: 0
                    property real length: 30
                    width: 2 * root.k
                    height: length * root.k
                    x: analog.width / 2 - width / 2
                    y: analog.height / 2 - height
                    radius: width / 2
                    transformOrigin: Item.Bottom
                    rotation: angle
                }
                Hand {
                    angle: (root.now.getHours() % 12 + root.now.getMinutes() / 60) * 30
                    length: 22
                    color: "#dedede"
                }
                Hand {
                    angle: (root.now.getMinutes() + root.now.getSeconds() / 60) * 6
                    length: 32
                    color: "#dedede"
                }
                Hand {
                    angle: root.now.getSeconds() * 6
                    length: 34
                    width: 1 * root.k
                    color: DsTheme.accent
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 6 * root.k
                    height: width
                    radius: width / 2
                    color: DsTheme.accent
                }
            }
        }

        Card {
            width: 283 * root.k
            height: 52 * root.k
            DsDotText {
                x: 16 * root.k
                anchors.verticalCenter: parent.verticalCenter
                pitch: 2.6 * root.k
                text: Qt.formatDate(root.now, "d")
            }
            Column {
                x: 70 * root.k
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: Qt.formatDate(root.now, "dddd d MMMM")
                    color: "#dedede"
                    font.pixelSize: 12 * root.k
                }
                Text {
                    text: Qt.formatDate(root.now, "ddd").toUpperCase()
                    color: "#6e6e6e"
                    font.pixelSize: 8 * root.k
                    font.letterSpacing: 1.4
                }
            }
        }

        Card {
            width: 145 * root.k
            height: 140 * root.k
            DsGlyph {
                anchors.centerIn: parent
                mode: "face"
                style: "matrix"
                dot: 4.4 * root.k
                playing: root.playing
            }
        }

        Repeater {
            model: root.store ? root.store.apps.filter(a => a.pinned) : []
            DsEssentialApp {
                required property var modelData
                store: root.store
                app: modelData
                width: 283 * root.k
                height: 110 * root.k
            }
        }
    }

    // The round Glyph Matrix at the top right, in the mode and style chosen in the Glyph panel.
    Rectangle {
        id: disc
        visible: root.part !== "column"
        readonly property bool wide: root.store && root.store.glyphStyle !== "matrix"
        width: (wide ? 190 : 214) * root.k
        height: (!wide ? 214 : root.store.glyphStyle === "bar" ? 60 : 214) * root.k
        x: root.width - width - 80 * root.k
        y: 108 * root.k
        radius: wide ? 14 * root.k : width / 2
        color: Qt.alpha("#0b0b0b", 0.92)
        border.width: 1
        border.color: "#1c1c1c"
        DsGlyph {
            anchors.centerIn: parent
            mode: root.store ? root.store.glyphMode : "clock"
            tick: root.now
            style: root.store ? root.store.glyphStyle : "matrix"
            dot: (style === "matrix" ? 7.6 : style === "bar" ? 6.4 : 7.2) * root.k
            playing: root.playing
            load: root.system.cpu_percent || 0
        }
    }
}
