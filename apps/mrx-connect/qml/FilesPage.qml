import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    signal pickFiles(string title, string action, var callback)
    readonly property var s: Backend.sftp
    readonly property var dirs: s.dirs || []
    readonly property bool toolsOk: s.sshfs === true && s.fusermount === true
    readonly property bool needsHelp: (s.error || "") !== "" || !toolsOk || (s.checked === true && !s.mounted && dirs.length === 0)
    property int elapsed: 0
    property string chosen: ""
    readonly property var adbDevices: (Mirror.devices || []).filter(d => d.state === "device")
    readonly property string serial: {
        for (const d of adbDevices) if (d.serial === chosen) return chosen
        return adbDevices.length > 0 ? adbDevices[0].serial : ""
    }
    property var picked: ({})
    property string lastPath: ""
    readonly property string downloadDir: (Tools.localPath(Tools.place("downloads")) || Tools.localPath(Tools.place("home"))) + "/MRX Phone"
    function pickedCount() { let n = 0; for (const k in picked) ++n; return n }
    function parentOf(p) { const q = p.replace(/\/[^\/]+$/, ""); return q === "" ? "/" : q }
    function joinPath(p, n) { return (p === "/" ? "" : p) + "/" + n }
    onSerialChanged: if (serial !== "") AdbFiles.list(serial, AdbFiles.path)
    Component.onCompleted: Mirror.refresh()
    Timer { interval: 1000; repeat: true; running: root.s.busy; onTriggered: root.elapsed++; onRunningChanged: if (!running) root.elapsed = 0 }
    Connections {
        target: AdbFiles
        function onChanged() { if (AdbFiles.path !== root.lastPath) { root.lastPath = AdbFiles.path; root.picked = ({}) } }
    }

    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        CCard {
            width: parent.width
            title: "Phone storage"; icon: "folder"
            DsDotText { text: root.s.busy ? "WORKING" : root.s.mounted ? "MOUNTED" : "NOT MOUNTED"; pitch: DsTheme.px(5); color: root.s.mounted ? DsTheme.accent : DsTheme.ink }
            Text {
                width: parent.width; wrapMode: Text.WrapAnywhere
                text: root.s.mounted ? root.s.mountPoint : "Mount the phone as a folder on this PC to browse and copy files with any app."
                color: DsTheme.inkDim; font.family: root.s.mounted ? DsTheme.monoFamily : Qt.application.font.family
                font.pixelSize: DsTheme.textSmall
            }
            Flow {
                width: parent.width
                spacing: DsTheme.px(10)
                CButton { visible: !root.s.mounted; enabled: !root.s.busy && root.toolsOk; label: root.s.busy ? "Mounting... " + root.elapsed + " s" : "Mount storage"; icon: "download"; primary: true; onClicked: Backend.mountSftp() }
                CButton { visible: root.s.mounted; label: "Open in system file manager"; icon: "folder"; onClicked: Backend.openSftp() }
                CButton { visible: root.s.mounted; label: "Unmount"; icon: "unlink"; onClicked: Backend.unmountSftp() }
            }
            Text {
                visible: root.s.busy
                width: parent.width; wrapMode: Text.WordWrap
                text: "Waiting for the phone to start its file server. This can take 10 to 30 seconds; the folder opens by itself when it is ready."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            Row {
                spacing: DsTheme.px(16)
                Row { spacing: DsTheme.px(6); DsIcon { name: root.s.sshfs ? "check" : "close"; size: DsTheme.px(14); color: root.s.sshfs ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                      Text { text: "sshfs"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                Row { spacing: DsTheme.px(6); DsIcon { name: root.s.fusermount ? "check" : "close"; size: DsTheme.px(14); color: root.s.fusermount ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                      Text { text: "fusermount3"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
            }
        }


        CCard {
            width: parent.width
            visible: root.s.mounted === true
            title: "Phone files"; icon: "folder"
            CFileManager {
                width: parent.width
                rootPath: root.s.mountPoint || ""
                storages: root.dirs
                onPickFiles: (t, a, cb) => root.pickFiles(t, a, cb)
            }
        }

        CCard {
            width: parent.width
            title: "Fast transfer (adb)"; icon: "bolt"
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Copies files over adb (USB or wireless debugging). It skips the phone's SSH server that the mount uses, so large files are usually several times faster."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            Text {
                visible: !Mirror.adbFound
                width: parent.width; wrapMode: Text.WordWrap
                text: "adb is not installed: sudo pacman -S --needed android-tools"
                color: DsTheme.accent; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }
            Text {
                visible: Mirror.adbFound && root.adbDevices.length === 0
                width: parent.width; wrapMode: Text.WordWrap
                text: "No phone is connected over adb. Plug it in with USB debugging on, or use Go wireless on the Screen page."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }
            Flow {
                visible: root.adbDevices.length > 1
                width: parent.width; spacing: DsTheme.px(8)
                Repeater {
                    model: root.adbDevices
                    delegate: DsChip {
                        required property var modelData
                        height: DsTheme.px(30); width: dl.implicitWidth + DsTheme.px(26)
                        label: modelData.model; selected: root.serial === modelData.serial
                        onClicked: root.chosen = modelData.serial
                        Text { id: dl; visible: false; text: modelData.model; font.pixelSize: DsTheme.textSmall; font.weight: Font.DemiBold }
                    }
                }
            }

            Column {
                visible: root.serial !== ""
                width: parent.width
                spacing: DsTheme.px(10)
                Row {
                    width: parent.width; spacing: DsTheme.px(8)
                    CButton { height: DsTheme.px(32); icon: "up"; enabled: AdbFiles.path !== "/"; onClicked: AdbFiles.list(root.serial, root.parentOf(AdbFiles.path)); Accessible.name: "Up one folder" }
                    CButton { height: DsTheme.px(32); icon: "refresh"; onClicked: AdbFiles.list(root.serial, AdbFiles.path); Accessible.name: "Reload" }
                    Text { width: parent.width - DsTheme.px(100); elide: Text.ElideLeft; text: AdbFiles.path; color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter }
                }
                Rectangle {
                    width: parent.width; height: DsTheme.px(230)
                    radius: DsTheme.radiusChip; color: DsTheme.surface
                    ListView {
                        id: remoteList
                        anchors.fill: parent; anchors.margins: DsTheme.px(6)
                        clip: true; spacing: DsTheme.px(2)
                        model: AdbFiles.entries
                        boundsBehavior: Flickable.StopAtBounds
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isSel: root.picked[modelData.name] === true
                            width: remoteList.width; height: DsTheme.px(34); radius: DsTheme.radiusChip
                            color: isSel ? DsTheme.surface3 : rowMouse.containsMouse ? DsTheme.surface2 : "transparent"
                            border.width: isSel ? 1 : 0; border.color: DsTheme.accent
                            Rectangle {
                                x: DsTheme.px(8); anchors.verticalCenter: parent.verticalCenter
                                visible: !modelData.dir
                                width: DsTheme.px(16); height: width; radius: width / 2
                                color: isSel ? DsTheme.accent : "transparent"; border.width: 2; border.color: isSel ? DsTheme.accent : DsTheme.inkFaint
                                DsIcon { anchors.centerIn: parent; visible: isSel; name: "tick"; size: DsTheme.px(10); color: DsTheme.accentInk }
                            }
                            DsIcon { x: DsTheme.px(8); anchors.verticalCenter: parent.verticalCenter; visible: modelData.dir; name: "folder"; size: DsTheme.px(16); color: DsTheme.accent }
                            Text {
                                x: DsTheme.px(34); anchors.verticalCenter: parent.verticalCenter; width: parent.width - DsTheme.px(44)
                                text: modelData.name; elide: Text.ElideMiddle; color: DsTheme.ink; font.pixelSize: DsTheme.textBody
                                font.weight: modelData.dir ? Font.DemiBold : Font.Normal
                            }
                            MouseArea {
                                id: rowMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (modelData.dir) AdbFiles.list(root.serial, root.joinPath(AdbFiles.path, modelData.name))
                                    else { const p = Object.assign({}, root.picked); if (p[modelData.name]) delete p[modelData.name]; else p[modelData.name] = true; root.picked = p }
                                }
                            }
                        }
                        Text { anchors.centerIn: parent; visible: AdbFiles.entries.length === 0 && !AdbFiles.busy; text: "Empty folder"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                    }
                }
                Flow {
                    width: parent.width; spacing: DsTheme.px(8)
                    CButton {
                        enabled: !AdbFiles.busy && root.pickedCount() > 0
                        label: "Download " + (root.pickedCount() > 0 ? root.pickedCount() : "") + " to PC"; icon: "download"; primary: true
                        onClicked: { const names = []; for (const k in root.picked) names.push(root.joinPath(AdbFiles.path, k)); AdbFiles.pull(root.serial, names, root.downloadDir) }
                    }
                    CButton {
                        enabled: !AdbFiles.busy; label: "Upload files here"; icon: "send"
                        onClicked: root.pickFiles("Upload to " + AdbFiles.path, "Upload", function(urls) { AdbFiles.push(root.serial, urls, AdbFiles.path) })
                    }
                    CButton { enabled: root.pickedCount() > 0; label: "Clear"; onClicked: root.picked = ({}) }
                }
                Text {
                    visible: AdbFiles.status !== ""
                    width: parent.width; wrapMode: Text.WordWrap
                    text: AdbFiles.status
                    color: AdbFiles.status.indexOf("Failed") === 0 || AdbFiles.status.indexOf("Cannot") === 0 ? DsTheme.accent : DsTheme.inkDim
                    font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                }
                Text { text: "Downloads go to " + root.downloadDir; color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall; width: parent.width; elide: Text.ElideMiddle }
            }
        }

        CCard {
            width: parent.width
            visible: (root.s.error || "") !== ""
            title: "Mount failed"; icon: "close"
            TextEdit {
                width: parent.width
                readOnly: true; selectByMouse: true; wrapMode: TextEdit.Wrap
                text: root.s.error || ""
                color: DsTheme.accent
                font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
            }
        }

        CCard {
            width: parent.width
            visible: root.s.checked === true && (root.dirs.length > 0 || !root.s.mounted)
            title: "Storage locations on the phone"; icon: "panel"
            Text {
                visible: root.dirs.length === 0
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "The phone is not offering any storage location. Mounting cannot work until one is added in the KDE Connect app (steps below)."
                color: DsTheme.accent; font.pixelSize: DsTheme.textBody
            }
            Repeater {
                model: root.dirs
                delegate: Item {
                    required property var modelData
                    width: col.width - DsTheme.px(36); height: DsTheme.px(40)
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - DsTheme.px(110)
                        Text { width: parent.width; text: modelData.name; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Text { width: parent.width; text: modelData.path; elide: Text.ElideMiddle; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro }
                    }
                    CButton { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; visible: root.s.mounted; label: "Open"; icon: "folder"; onClicked: Backend.openPath(modelData.path) }
                }
            }
        }

        CCard {
            width: parent.width
            visible: root.needsHelp
            title: "If mounting fails"; icon: "bolt"
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.25
                color: DsTheme.ink; font.pixelSize: DsTheme.textBody
                text: "1. On the phone, open KDE Connect, choose this PC, open the browse / SFTP settings, add a storage location (for example Internal storage) and allow access to all files.\n\n2. On this PC, sshfs and fusermount3 must be installed (see the two checks above).\n\n3. To read sshfs's own message, stop the running daemon and start it with logging, then press Mount storage again and look for the sshfs lines:"
            }
            TextEdit {
                width: parent.width
                readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                text: "pkill kdeconnectd\nenv QT_LOGGING_RULES='kdeconnect.*=true' kdeconnectd"
                color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                text: "Run those two lines one at a time. If the daemon was started by MRX Connect it restarts on demand afterwards."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }
    }
}
