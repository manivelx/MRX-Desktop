pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Shown once when an MRX session starts. A click skips it.
Rectangle {
    id: root

    required property url distroLogo
    property string userName: ""
    // A welcome picked by the hour, spaced out like the original's boot screen.
    readonly property string greeting: {
        const h = new Date().getHours()
        const who = userName.toUpperCase()
        const n = who ? ", " + who : ""
        const pool = h < 5 ? ["GOOD NIGHT" + n, "NIGHT SHIFT" + n, "WELCOME BACK" + n, "QUIET HOURS. WELCOME" + n]
                   : h < 12 ? ["GOOD MORNING" + n, "RISE AND SHINE" + n, "WELCOME BACK" + n, "A FRESH START" + n]
                   : h < 18 ? ["GOOD AFTERNOON" + n, "WELCOME BACK" + n, "READY WHEN YOU ARE" + n, "ALL SYSTEMS READY"]
                   : ["GOOD EVENING" + n, "WELCOME BACK" + n, "READY WHEN YOU ARE" + n, "ALL SYSTEMS READY"]
        return pool[Math.floor(Math.random() * pool.length)].split("").join(" ")
    }
    signal finished()

    color: "#050505"

    Item {
        id: content
        anchors.fill: parent

        // The mark, the dots and the welcome are one block, centred together.
        Column {
            id: block
            anchors.centerIn: parent
            spacing: 0
            DsDotText {
                id: title
                anchors.horizontalCenter: parent.horizontalCenter
                text: "MRX"
                pitch: 16
                color: "#dedede"
                opacity: 0
                scale: 0.92
            }
            Item { width: 1; height: 40 }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 12
                Repeater {
                    model: 12
                    Rectangle {
                        id: dot
                        required property int index
                        width: 6
                        height: 6
                        radius: 3
                        color: "#454545"
                        SequentialAnimation on color {
                            running: true
                            PauseAnimation { duration: DsTheme.animate ? (250 + dot.index * 80) : 0 }
                            ColorAnimation { to: "#d71921"; duration: DsTheme.animate ? 120 : 0 }
                        }
                    }
                }
            }
            Item { width: 1; height: 30 }
            Row {
                id: hello
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 10
                opacity: 0
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7; height: 7; radius: 4
                    color: "#d71921"
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.greeting
                    color: "#8a8a8a"
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 13
                }
            }
        }
        Image {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 48
            width: 32
            height: 32
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            source: root.distroLogo
        }
    }

    SequentialAnimation {
        running: true
        ParallelAnimation {
            NumberAnimation { target: title; property: "opacity"; to: 1; duration: DsTheme.animate ? 450 : 0 }
            NumberAnimation {
                target: title
                property: "scale"
                to: 1
                duration: DsTheme.animate ? 700 : 0
                easing.type: Easing.OutExpo
            }
        }
        NumberAnimation { target: hello; property: "opacity"; to: 1; duration: DsTheme.animate ? 320 : 0 }
        PauseAnimation { duration: DsTheme.animate ? 800 : 0 }
        ParallelAnimation {
            NumberAnimation { target: content; property: "opacity"; to: 0; duration: DsTheme.animate ? 420 : 0; easing.type: Easing.InQuad }
            NumberAnimation { target: title; property: "scale"; to: 1.05; duration: DsTheme.animate ? 420 : 0; easing.type: Easing.InQuad }
        }
        ScriptAction { script: root.finished() }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.finished()
    }
}
