import QtQuick
import MRX.Probe 1.0

// Shown for about a second before a logout, restart or shut down. The desktop
// dims, the MRX mark gathers in the middle and a line says what happens next.
Rectangle {
    id: root
    property string kind: "logout"
    property string userName: ""
    readonly property string who: userName.toUpperCase()
    // One line is picked per screen, from a few for each action. The shut-down lines follow the
    // clock, so "good night" is never said in the morning.
    readonly property int hour: new Date().getHours()
    readonly property string part: hour >= 21 || hour < 5 ? "night" : hour < 12 ? "morning" : hour < 18 ? "afternoon" : "evening"
    readonly property var poweroffLines: {
        const base = ["SHUTTING DOWN", "POWERING OFF. SEE YOU SOON", "SHUTTING DOWN. TAKE CARE" + (who ? ", " + who : "")]
        if (part === "night") return base.concat(["GOOD NIGHT" + (who ? ", " + who : ""), "SLEEP WELL"])
        if (part === "morning") return base.concat(["HAVE A GOOD DAY" + (who ? ", " + who : ""), "SEE YOU LATER"])
        if (part === "afternoon") return base.concat(["SEE YOU LATER" + (who ? ", " + who : ""), "ENJOY THE REST OF YOUR DAY"])
        return base.concat(["GOOD EVENING" + (who ? ", " + who : ""), "SEE YOU TOMORROW"])
    }
    readonly property var lines: kind === "poweroff"
        ? poweroffLines
        : kind === "reboot"
        ? ["RESTARTING", "BE RIGHT BACK" + (who ? ", " + who : ""), "RESTARTING. BACK IN A MOMENT", "ONE MOMENT. RESTARTING"]
        : ["GOODBYE" + (who ? ", " + who : ""), "SEE YOU SOON" + (who ? ", " + who : ""), "SIGNING OUT. TAKE CARE", "UNTIL NEXT TIME" + (who ? ", " + who : "")]
    readonly property string line: lines[Math.floor(Math.random() * lines.length)].split("").join(" ")
    color: "#050505"
    opacity: 0   // the window itself is see-through, so this fade is over the live desktop

    // Fade in over the desktop, then the content settles from slightly large.
    NumberAnimation on opacity { running: true; to: 1; duration: DsTheme.animate ? 380 : 0; easing.type: Easing.OutCubic }

    // Then the mark and the line fade out, leaving plain black when the session is ended, so the
    // moment the screen goes away is black to black instead of a sudden cut. (The command goes out
    // 2.1 s after this screen opens; see farewellDelayMs in ipc_client.cpp.)
    SequentialAnimation {
        running: true
        PauseAnimation { duration: DsTheme.animate ? 1500 : 0 }
        NumberAnimation { target: content; property: "opacity"; to: 0; duration: DsTheme.animate ? 450 : 0; easing.type: Easing.InOutCubic }
    }

    Item {
        id: content
        anchors.fill: parent
        opacity: 0
        scale: 1.08
        ParallelAnimation {
            running: true
            NumberAnimation { target: content; property: "opacity"; to: 1; duration: DsTheme.animate ? 520 : 0; easing.type: Easing.OutCubic }
            NumberAnimation { target: content; property: "scale"; to: 1; duration: DsTheme.animate ? 720 : 0; easing.type: Easing.OutQuart }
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
                            PauseAnimation { duration: DsTheme.animate ? (260 + dot.index * 55) : 0 }
                            NumberAnimation { to: 0.15; duration: DsTheme.animate ? 160 : 0; easing.type: Easing.OutCubic }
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
