pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Full-screen lock. The window is the whole screen; only the primary one takes
// keyboard input. Red accent and dot-matrix clock come from the shared theme.
Rectangle {
    id: root
    property bool primary: true
    property bool shaking: false
    property string entered: ""
    property bool failed: false
    color: "#050505"
    focus: true
    // The lock eases in, and out again when the password is accepted.
    // The window itself fades (compositor opacity, set in lock_main.cpp), so nothing here
    // redraws the whole screen to fade it.
    // 0 to 1 as the lock arrives: the wallpaper settles from slightly large, the clock rises
    // into place and the password field follows a beat later. Unlocking runs it the other
    // way while the whole screen fades, with the content drifting up and away.
    property real reveal: 0
    property real leaving: 0
    NumberAnimation { id: revealIn; target: root; property: "reveal"; to: 1; duration: DsTheme.animate ? 800 : 0; easing.type: Easing.OutCubic }
    NumberAnimation { id: leaveOut; target: root; property: "leaving"; to: 1; duration: DsTheme.animate ? 480 : 0; easing.type: Easing.InOutCubic }
    readonly property real clockP: Math.min(1, reveal / 0.7)
    readonly property real entryP: Math.max(0, Math.min(1, (reveal - 0.3) / 0.7))
    Connections {
        target: locker
        function onUnlocked() { leaveOut.start() }
    }

    Image {
        anchors.fill: parent
        source: "qrc:/mrx/wallpapers/manga-dark.png"
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        sourceSize: Qt.size(root.width, root.height)
        onStatusChanged: if (status === Image.Ready) root.begin()
        opacity: 0.35
        scale: 1.1 - 0.1 * root.reveal + 0.05 * root.leaving
    }
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.45
    }

    property date now: new Date()
    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
    }

    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -root.height * 0.06 - 30 * root.leaving + 34 * (1 - root.clockP)
        spacing: 22
        scale: 1 + 0.04 * root.leaving

        DsDotText {
            anchors.horizontalCenter: parent.horizontalCenter
            opacity: root.clockP
            pitch: Math.max(5, Math.round(root.height / 90))
            color: DsTheme.ink
            text: Qt.formatTime(root.now, "HH:mm")
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDate(root.now, "dddd, d MMMM").toUpperCase()
            color: DsTheme.inkDim
            font.pixelSize: 14
            font.letterSpacing: 3
        }

        Item {
            id: entry
            visible: root.primary
            anchors.horizontalCenter: parent.horizontalCenter
            width: 292
            height: 46
            x: 0
            opacity: root.entryP
            transform: Translate { y: 18 * (1 - root.entryP) }

            Rectangle {
                anchors.fill: parent
                radius: 14
                color: Qt.rgba(0, 0, 0, 0.55)
                border.width: 1
                border.color: root.failed ? DsTheme.accent : DsTheme.outline
                Behavior on border.color { ColorAnimation { duration: DsTheme.animate ? 150 : 0 } }
            }

            // One small dot per typed character.
            Row {
                anchors.centerIn: parent
                spacing: 8
                Repeater {
                    model: Math.min(root.entered.length, 14)
                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: DsTheme.ink
                        scale: 0
                        Component.onCompleted: scale = 1
                        Behavior on scale { NumberAnimation { duration: DsTheme.animate ? 110 : 0; easing.type: Easing.OutBack } }
                    }
                }
            }
            Text {
                anchors.centerIn: parent
                visible: root.entered.length === 0
                text: locker.busy ? "CHECKING" : (root.failed ? "TRY AGAIN" : "PASSWORD")
                color: root.failed ? DsTheme.accent : DsTheme.inkDim
                font.pixelSize: 11
                font.letterSpacing: 2.4
            }

            SequentialAnimation {
                id: shake
                NumberAnimation { target: entry; property: "x"; to: -14; duration: DsTheme.animate ? 50 : 0 }
                NumberAnimation { target: entry; property: "x"; to: 14; duration: DsTheme.animate ? 80 : 0 }
                NumberAnimation { target: entry; property: "x"; to: -8; duration: DsTheme.animate ? 70 : 0 }
                NumberAnimation { target: entry; property: "x"; to: 0; duration: DsTheme.animate ? 60 : 0 }
            }
        }
        Text {
            visible: root.primary
            anchors.horizontalCenter: parent.horizontalCenter
            text: locker.user.toUpperCase()
            color: DsTheme.inkFaint
            font.pixelSize: 10
            font.letterSpacing: 3
        }
    }

    Connections {
        target: locker
        function onRejected() {
            root.failed = true
            root.entered = ""
            shake.restart()
        }
    }

    Keys.onPressed: event => {
        if (Qt.application.arguments.indexOf("--debug-keys") >= 0)
            console.log("mrx-lock key", event.key, JSON.stringify(event.text), event.isAutoRepeat)
        if (!root.primary || locker.busy)
            return
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            locker.tryUnlock(root.entered)
            event.accepted = true
        } else if (event.key === Qt.Key_Backspace) {
            root.entered = root.entered.slice(0, -1)
            event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
            root.entered = ""
            root.failed = false
            event.accepted = true
        } else if (event.text.length > 0 && event.text.charCodeAt(0) >= 32
                   && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
            root.failed = false
            root.entered += event.text
            event.accepted = true
        }
    }
    property bool started: false
    function begin() { if (started) return; started = true; revealIn.start() }
    Component.onCompleted: { forceActiveFocus(); startGuard.start() }
    // If the wallpaper is slow, do not leave the lock empty.
    Timer { id: startGuard; interval: 250; onTriggered: root.begin() }
}
