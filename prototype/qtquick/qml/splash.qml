pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Shown once when an MRX session starts. A click skips it.
Rectangle {
    id: root

    required property url distroLogo
    property string userName: ""
    // "GOOD MORNING, NAME" by the hour, spaced out like the original's boot screen.
    readonly property string greeting: {
        const h = new Date().getHours()
        const part = h < 5 ? "GOOD NIGHT" : h < 12 ? "GOOD MORNING" : h < 18 ? "GOOD AFTERNOON" : "GOOD EVENING"
        const who = userName.toUpperCase()
        return (who ? part + ", " + who : part).split("").join(" ")
    }
    signal finished()

    color: "#050505"

    Item {
        id: content
        anchors.fill: parent

        DsDotText {
            id: title
            anchors.centerIn: parent
            text: "MRX"
            pitch: 16
            color: "#dedede"
            opacity: 0
            scale: 0.92
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: title.bottom
            anchors.topMargin: 40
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
                        PauseAnimation { duration: 250 + dot.index * 80 }
                        ColorAnimation { to: "#d71921"; duration: 120 }
                    }
                }
            }
        }
        Row {
            id: hello
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: title.bottom
            anchors.topMargin: 76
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
            NumberAnimation { target: title; property: "opacity"; to: 1; duration: 450 }
            NumberAnimation {
                target: title
                property: "scale"
                to: 1
                duration: 700
                easing.type: Easing.OutExpo
            }
        }
        NumberAnimation { target: hello; property: "opacity"; to: 1; duration: 320 }
        PauseAnimation { duration: 800 }
        ParallelAnimation {
            NumberAnimation { target: content; property: "opacity"; to: 0; duration: 420; easing.type: Easing.InQuad }
            NumberAnimation { target: title; property: "scale"; to: 1.05; duration: 420; easing.type: Easing.InQuad }
        }
        ScriptAction { script: root.finished() }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.finished()
    }
}
