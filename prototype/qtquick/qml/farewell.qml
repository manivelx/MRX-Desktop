import QtQuick
import MRX.Probe 1.0

// Shown for about a second before a logout, restart or shut down. The desktop
// dims, the MRX mark gathers in the middle and a line says what happens next.
Rectangle {
    id: root
    property string kind: "logout"
    property string userName: ""
    readonly property string who: userName.toUpperCase()
    // One line is picked per screen, from a few for each action.
    readonly property var lines: kind === "poweroff"
        ? ["SHUTTING DOWN", "GOOD NIGHT" + (who ? ", " + who : ""), "POWERING OFF. SEE YOU SOON", "SHUTTING DOWN. TAKE CARE" + (who ? ", " + who : "")]
        : kind === "reboot"
        ? ["RESTARTING", "BE RIGHT BACK" + (who ? ", " + who : ""), "RESTARTING. BACK IN A MOMENT", "ONE MOMENT. RESTARTING"]
        : ["GOODBYE" + (who ? ", " + who : ""), "SEE YOU SOON" + (who ? ", " + who : ""), "SIGNING OUT. TAKE CARE", "UNTIL NEXT TIME" + (who ? ", " + who : "")]
    readonly property string line: lines[Math.floor(Math.random() * lines.length)].split("").join(" ")
    color: "#050505"
    opacity: 0

    // Fade in over the desktop, then the content settles from slightly large.
    NumberAnimation on opacity { running: true; to: 1; duration: 380; easing.type: Easing.OutCubic }

    Item {
        id: content
        anchors.fill: parent
        opacity: 0
        scale: 1.08
        ParallelAnimation {
            running: true
            NumberAnimation { target: content; property: "opacity"; to: 1; duration: 520; easing.type: Easing.OutCubic }
            NumberAnimation { target: content; property: "scale"; to: 1; duration: 720; easing.type: Easing.OutQuart }
        }
        // The mark, the dots and the line are one block, centred together.
        Column {
            anchors.centerIn: parent
            spacing: 0
            DsDotText {
                id: mark
                anchors.horizontalCenter: parent.horizontalCenter
                text: "MRX"
                pitch: 14
                color: "#dedede"
            }
            Item { width: 1; height: 36 }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 12
                Repeater {
                    model: 12
                    Rectangle {
                        id: dot
                        required property int index
                        width: 6; height: 6; radius: 3
                        color: "#d71921"
                        opacity: 1
                        // Dots go out one by one, left to right.
                        SequentialAnimation on opacity {
                            running: true
                            PauseAnimation { duration: 260 + dot.index * 55 }
                            NumberAnimation { to: 0.15; duration: 160; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
            Item { width: 1; height: 30 }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 10
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 7; height: 7; radius: 4; color: "#d71921" }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.line
                    color: "#8a8a8a"
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 13
                }
            }
        }
    }
}
