import QtQuick
import QtQuick.Window

// "Send to phone" and transfer progress, in one small dialog. It takes a fixed size, so the
// window manager floats it in the middle of the screen and rounds it like every other window.
// The size must not come from the layout: a hidden window has not laid its contents out yet, and
// newer Qt then shows (and locks) an empty strip. Longer contents scroll instead.
Window {
    id: win
    property var files: []
    property bool picking: false
    property bool starting: false       // sent, waiting for the first progress report
    property bool hiddenByUser: false
    property string chosen: ""
    readonly property var jobs: Transfers.jobs
    readonly property bool wanted: (picking || starting || jobs.length > 0) && !hiddenByUser

    function pick(list) {
        files = list
        chosen = ""
        picking = true
        starting = false
        hiddenByUser = false
        Backend.refresh()
        Qt.callLater(requestActivate)
    }
    function send() {
        if (chosen === "") return
        Backend.shareFilesTo(chosen, files)
        picking = false
        starting = true
        startTimer.restart()
    }
    function close_() {
        picking = false
        starting = false
        hiddenByUser = jobs.length > 0      // the transfer goes on without the window
    }
    function fileLabel(url) {
        const s = decodeURIComponent(url.toString())
        return s.slice(s.lastIndexOf("/") + 1)
    }

    // Small files finish before KDE reports them at all.
    Timer { id: startTimer; interval: 4000; onTriggered: win.starting = false }
    onJobsChanged: if (jobs.length > 0) starting = false
    Connections {
        target: Transfers
        function onAdded() { win.hiddenByUser = false }
    }

    title: "MRX Connect - Transfer"
    flags: Qt.Dialog
    transientParent: null               // must show while the main window is hidden
    color: DsTheme.surface
    width: DsTheme.px(440)
    height: DsTheme.px(300)
    minimumWidth: width
    maximumWidth: width
    minimumHeight: height
    maximumHeight: height
    visible: false
    // Shown and hidden by hand: a plain binding on `visible` is not honoured while the main
    // window is hidden, and any show() call would replace it.
    onWantedChanged: if (wanted) { show(); raise() } else hide()
    onClosing: (event) => { event.accepted = false; win.close_() }

    Shortcut { sequence: "Escape"; onActivated: win.close_() }
    Shortcut { sequences: ["Return", "Enter"]; enabled: win.picking; onActivated: win.send() }

    Flickable {
        anchors.fill: parent
        anchors.margins: DsTheme.px(24)
        contentHeight: body.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
            id: body
            width: parent.width
            y: Math.max(0, (parent.parent.height - implicitHeight) / 2)
            spacing: DsTheme.px(16)

            // ---- choose the phone ----
            Column {
                visible: win.picking
                width: parent.width
                spacing: DsTheme.px(12)
                DsDotText { text: "SEND TO PHONE"; pitch: DsTheme.px(3); color: DsTheme.accent }
                Text {
                    width: parent.width
                    elide: Text.ElideMiddle
                    text: win.files.length === 1 ? win.fileLabel(win.files[0]) : win.files.length + " files"
                    color: DsTheme.ink
                    font.pixelSize: DsTheme.textBody
                    font.weight: Font.DemiBold
                }
                Column {
                    id: deviceList
                    width: parent.width
                    spacing: DsTheme.px(8)
                    property int usable: 0
                    Repeater {
                        model: Backend.devices
                        delegate: Rectangle {
                            id: row
                            readonly property bool ready: model.state === "connected"
                            readonly property bool current: win.chosen === model.id
                            visible: ready
                            width: deviceList.width
                            height: DsTheme.px(52)
                            radius: DsTheme.radiusChip
                            color: current ? DsTheme.surface3 : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                            border.width: current ? 2 : 0
                            border.color: DsTheme.accent
                            activeFocusOnTab: ready
                            Keys.onSpacePressed: win.chosen = model.id
                            function claim() {
                                deviceList.usable += ready ? 1 : -1
                                if (ready && win.chosen === "") win.chosen = model.id
                                else if (!ready && current) win.chosen = ""
                            }
                            onReadyChanged: claim()
                            Component.onCompleted: if (ready) claim()
                            Component.onDestruction: if (ready) deviceList.usable -= 1
                            Connections {
                                target: win
                                function onChosenChanged() { if (win.chosen === "" && row.ready) win.chosen = model.id }
                            }
                            DsIcon { x: DsTheme.px(16); anchors.verticalCenter: parent.verticalCenter; name: "phone"; size: DsTheme.px(18); color: row.current ? DsTheme.accent : DsTheme.ink }
                            Text {
                                x: DsTheme.px(46)
                                width: parent.width - x - DsTheme.px(16)
                                anchors.verticalCenter: parent.verticalCenter
                                elide: Text.ElideRight
                                text: model.name
                                color: DsTheme.ink
                                font.pixelSize: DsTheme.textBody
                            }
                            MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.chosen = model.id }
                        }
                    }
                }
                Text {
                    visible: deviceList.usable === 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: "No phone is connected. Open KDE Connect on the phone, on the same network."
                    color: DsTheme.inkDim
                    font.pixelSize: DsTheme.textSmall
                }
                Row {
                    anchors.right: parent.right
                    spacing: DsTheme.px(10)
                    CButton { label: "Cancel"; onClicked: win.close_() }
                    CButton { label: "Send"; icon: "send"; primary: true; enabled: win.chosen !== ""; onClicked: win.send() }
                }
            }

            Text {
                visible: win.starting && !win.picking
                text: "Sending…"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textBody
            }

            // ---- progress ----
            Repeater {
                model: win.jobs
                delegate: Rectangle {
                    required property var modelData
                    width: body.width
                    height: card.implicitHeight + DsTheme.px(28)
                    radius: DsTheme.radiusChip
                    color: DsTheme.surface2
                    Column {
                        id: card
                        x: DsTheme.px(16)
                        y: DsTheme.px(14)
                        width: parent.width - DsTheme.px(32)
                        spacing: DsTheme.px(9)
                        Item {
                            width: parent.width
                            height: DsTheme.px(16)
                            Text { width: parent.width - DsTheme.px(48); elide: Text.ElideRight; text: modelData.title; color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall }
                            Text { anchors.right: parent.right; text: modelData.percent + "%"; color: DsTheme.accent; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
                        }
                        Text { width: parent.width; elide: Text.ElideMiddle; text: modelData.name; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Rectangle {
                            width: parent.width
                            height: DsTheme.px(8)
                            radius: height / 2
                            color: DsTheme.surface3
                            Rectangle {
                                width: Math.max(parent.height, parent.width * modelData.percent / 100)
                                height: parent.height
                                radius: height / 2
                                color: DsTheme.accent
                            }
                        }
                        Text { width: parent.width; wrapMode: Text.WordWrap; text: modelData.detail; color: modelData.failed ? DsTheme.accent : DsTheme.inkDim; font.pixelSize: DsTheme.textSmall }
                        CButton {
                            visible: !modelData.done || modelData.failed
                            anchors.right: parent.right
                            label: modelData.failed ? "Dismiss" : "Cancel"
                            onClicked: modelData.failed ? Transfers.dismiss(modelData.id) : Transfers.cancel(modelData.id)
                        }
                    }
                }
            }
        }
    }
}
