import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    readonly property bool canSendLink: (Backend.selected.plugins || []).indexOf("share") >= 0 && Backend.selected.reachable === true
    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // One row per phone: the same phone seen over USB and Wi-Fi is listed once, USB preferred.
    function phones() {
        var out = [], d = Mirror.devices
        for (let i = 0; i < d.length; ++i) {
            if (d[i].state !== "device") continue
            let at = -1
            for (let j = 0; j < out.length; ++j) if (out[j].model === d[i].model) at = j
            if (at < 0) out.push(d[i])
            else if (out[at].wireless && !d[i].wireless) out[at] = d[i]
        }
        return out
    }
    Component.onCompleted: Mirror.refresh()

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        // ---- phone screen on this PC: same layout as the Camera tab ----------------------------------
        CCard {
            width: parent.width
            title: "Phone screen"; icon: "phone"
            DsDotText { text: Mirror.running ? "MIRRORING" : "OFF"; pitch: DsTheme.px(5); color: Mirror.running ? DsTheme.accent : DsTheme.ink }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "See your phone's screen on this PC and control it with the mouse and keyboard."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            // One row per phone (USB preferred), with Mirror / Stop at the right end.
            Repeater {
                model: root.phones()
                delegate: Rectangle {
                    id: phoneRow
                    required property var modelData
                    width: parent.width
                    height: DsTheme.px(64)
                    radius: DsTheme.radiusChip
                    color: DsTheme.surface
                    border.width: DsTheme.manga ? 1 : 0; border.color: DsTheme.outline
                    Column {
                        x: DsTheme.px(16); anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - buttons.width - DsTheme.px(48)
                        spacing: DsTheme.px(2)
                        Text { width: parent.width; text: phoneRow.modelData.model; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: phoneRow.modelData.wireless ? "Wi-Fi \u00b7 a USB cable is steadier" : "USB"
                            color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        }
                    }
                    Row {
                        id: buttons
                        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(14); anchors.verticalCenter: parent.verticalCenter
                        spacing: DsTheme.px(8)
                        CButton { visible: !phoneRow.modelData.wireless && !Mirror.running; enabled: !Mirror.busy; label: "Go wireless"; icon: "wifi"; onClicked: Mirror.goWireless(phoneRow.modelData.serial) }
                        CButton { visible: phoneRow.modelData.wireless && !Mirror.running; enabled: !Mirror.busy; label: "Back to USB only"; icon: "unlink"; onClicked: Mirror.goUsb(phoneRow.modelData.serial) }
                        CButton {
                            enabled: Mirror.running || (Mirror.scrcpyFound && !Mirror.busy)
                            label: Mirror.running ? "Stop mirroring" : "Mirror"
                            icon: Mirror.running ? "close" : "tv"
                            primary: !Mirror.running; danger: Mirror.running
                            onClicked: Mirror.running ? Mirror.stop() : Mirror.start(phoneRow.modelData.serial)
                        }
                    }
                }
            }
            Text {
                visible: Mirror.adbFound && root.phones().length === 0
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "No phone found. Plug it in with USB debugging on, or connect wirelessly under Wireless."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            CSection { text: "Size" }
            CSegment {
                width: parent.width
                model: [{ l: "Auto size", v: 0 }, { l: "1024 px", v: 1024 }, { l: "1440 px", v: 1440 }, { l: "1920 px", v: 1920 }]
                current: Mirror.maxSize
                onPicked: (v) => Mirror.maxSize = v
            }
            // One status line.
            Text {
                visible: text !== ""
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: [Mirror.status, Mirror.fitState, Mirror.clipSync ? (Mirror.clipRunning ? "Clipboard sync on" : "Clipboard sync waiting for a phone") : ""].filter(function (t) { return t !== "" }).join("  \u00b7  ")
                color: Mirror.running ? DsTheme.ink : DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }

            CFold {
                width: parent.width
                title: "More options"
                Flow {
                    width: parent.width
                    spacing: DsTheme.px(22)
                    Row { spacing: DsTheme.px(8); DsToggle { checked: !Mirror.viewOnly; label: "Allow control"; onToggled: (v) => Mirror.viewOnly = !v }
                          Text { text: "Allow control"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.audio; label: "Phone audio"; onToggled: (v) => Mirror.audio = v }
                          Text { text: "Phone audio"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.screenOff; label: "Phone screen off"; onToggled: (v) => Mirror.screenOff = v }
                          Text { text: "Phone screen off"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.stayAwake; label: "Stay awake"; onToggled: (v) => Mirror.stayAwake = v }
                          Text { text: "Stay awake"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.onTop; label: "Always on top"; onToggled: (v) => Mirror.onTop = v }
                          Text { text: "Always on top"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.borderless; label: "No window frame"; onToggled: (v) => Mirror.borderless = v }
                          Text { text: "No window frame"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.clipSync; label: "Clipboard sync"; onToggled: (v) => Mirror.clipSync = v }
                      Text { text: "Clipboard sync (phone to PC, over USB or Wi-Fi)"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.lockShape; label: "Lock window shape"; onToggled: (v) => Mirror.lockShape = v }
                          Text { text: "Lock window shape"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                }
                CButton { label: "Refresh phones"; icon: "refresh"; onClicked: Mirror.refresh() }
            }

            CFold {
                width: parent.width
                title: "Wireless"
                Row {
                    width: parent.width; spacing: DsTheme.px(8)
                    CField { id: hp; width: parent.width - cbtn.width - DsTheme.px(8); placeholder: "Phone address, e.g. 192.168.1.20:5555"; onAccepted: Mirror.connectWireless(text) }
                    CButton { id: cbtn; label: "Connect"; icon: "link"; enabled: !Mirror.busy && hp.text.length > 0; onClicked: Mirror.connectWireless(hp.text) }
                }
                Row {
                    width: parent.width; spacing: DsTheme.px(8)
                    CField { id: pp; width: (parent.width - pbtn.width - DsTheme.px(16)) * 0.62; placeholder: "Pairing address from the phone" }
                    CField { id: pc; width: (parent.width - pbtn.width - DsTheme.px(16)) * 0.38; placeholder: "Pairing code" }
                    CButton { id: pbtn; label: "Pair"; enabled: !Mirror.busy && pp.text.length > 0 && pc.text.length > 0; onClicked: Mirror.pairWireless(pp.text, pc.text) }
                }
                CSection { text: "Trusted hotspot" }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "Connect this PC to your phone's hotspot once, press Trust this network, and turn Auto-connect on. After one USB Go wireless, the phone reconnects by itself on that hotspot only."
                    color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
                }
                Row {
                    width: parent.width; spacing: DsTheme.px(8)
                    CField { id: ssidField; width: parent.width - trustBtn.width - DsTheme.px(8); placeholder: "Hotspot name (Wi-Fi network)"; onAccepted: Mirror.trustedSsid = text
                        // Not a binding on text: that would rewrite the field on every change of Mirror, mid-typing.
                        readonly property string saved: Mirror.trustedSsid
                        onSavedChanged: text = saved
                        Component.onCompleted: text = saved
                    }
                    CButton { id: trustBtn; label: "Trust this network"; icon: "wifi"; onClicked: Mirror.trustCurrentNetwork() }
                }
                Row {
                    spacing: DsTheme.px(22)
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.autoHotspot; label: "Auto-connect on the trusted hotspot"; onToggled: (v) => { if (ssidField.text.trim() !== Mirror.trustedSsid) Mirror.trustedSsid = ssidField.text; Mirror.autoHotspot = v } }
                          Text { text: "Auto-connect on the trusted hotspot"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    CButton { visible: Mirror.autoHotspot; label: "Check now"; icon: "refresh"; onClicked: Mirror.checkHotspotNow() }
                }
                Text {
                    visible: Mirror.hotspotStatus !== ""
                    width: parent.width; wrapMode: Text.WordWrap
                    text: Mirror.hotspotStatus
                    color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                }
            }

            // Opens by itself when adb or scrcpy is missing; the app only shows the command.
            CFold {
                width: parent.width
                title: "Set up"
                open: !Mirror.adbFound || !Mirror.scrcpyFound
                Row {
                    spacing: DsTheme.px(18)
                    Row { spacing: DsTheme.px(6); DsIcon { name: Mirror.adbFound ? "check" : "close"; size: DsTheme.px(14); color: Mirror.adbFound ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                          Text { text: "adb"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(6); DsIcon { name: Mirror.scrcpyFound ? "check" : "close"; size: DsTheme.px(14); color: Mirror.scrcpyFound ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                          Text { text: "scrcpy"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                }
                Text {
                    visible: !Mirror.adbFound || !Mirror.scrcpyFound
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "Mirroring uses scrcpy and adb. Install them, then press Check again:"
                    color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
                }
                TextEdit {
                    visible: !Mirror.adbFound || !Mirror.scrcpyFound
                    width: parent.width; readOnly: true; selectByMouse: true
                    text: "sudo pacman -S --needed scrcpy android-tools"
                    color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                    selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                }
                CButton { label: "Check again"; icon: "refresh"; onClicked: Mirror.refresh() }
            }

            CFold {
                width: parent.width
                title: "Tips and safety"
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "The mirror opens in the phone's own shape, titled MRX Mirror, and floats beside this app. If it should follow the phone when it rotates, turn Lock window shape off. First time on the phone: Settings, About phone, tap Build number seven times, then Developer options, then turn on USB debugging."
                    color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
                }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "Go wireless sends the screen over your local network without encryption, and the phone keeps listening on port 5555 until it restarts or you press Back to USB only. Use it only on a network you trust. Approve this PC's key on the phone once. Auto-connect works only on the hotspot you mark as trusted. USB keeps adb off the network."
                    color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
                }
            }
        }

        // ---- this PC on the phone: encrypted remote desktop --------------------------------------
        CCard {
            width: parent.width
            title: "Remote desktop: this PC on your phone"; icon: "tv"
            DsDotText { text: Share.starting ? "STARTING" : Share.active ? "SHARING" : "OFF"; pitch: DsTheme.px(5); color: Share.active ? DsTheme.accent : DsTheme.ink }

            Text {
                visible: !Share.x11vncFound
                width: parent.width; wrapMode: Text.WordWrap
                text: "x11vnc is needed: sudo pacman -S --needed x11vnc"
                color: DsTheme.accent; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }
            Text {
                visible: Share.error !== ""
                width: parent.width; wrapMode: Text.WordWrap
                text: Share.error; color: DsTheme.accent; font.pixelSize: DsTheme.textBody
            }

            // Running
            Column {
                visible: Share.active
                width: parent.width
                spacing: DsTheme.px(10)
                Text { text: "Open this link in the phone's browser (same network):"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                Rectangle {
                    width: parent.width; height: urlText.implicitHeight + DsTheme.px(20)
                    radius: DsTheme.radiusChip; color: DsTheme.surface
                    TextEdit {
                        id: urlText
                        x: DsTheme.px(12); y: DsTheme.px(10); width: parent.width - DsTheme.px(24)
                        readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                        text: Share.url
                        color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                        selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                    }
                }
                Row {
                    spacing: DsTheme.px(18)
                    Column {
                        spacing: DsTheme.px(2)
                        CSection { text: "Password (if asked)" }
                        TextEdit { readOnly: true; selectByMouse: true; text: Share.password; color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textBig
                                   selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk }
                    }
                    Column {
                        spacing: DsTheme.px(2)
                        CSection { text: "Viewers" }
                        Text { text: Share.clients + (Share.minutes > 0 ? "  ·  stops in " + Share.remainingMinutes + " min" : "  ·  no time limit"); color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textBig }
                    }
                }
                Column {
                    width: parent.width; spacing: DsTheme.px(2)
                    CSection { text: "Certificate fingerprint (SHA-256)" }
                    TextEdit { width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere; text: Share.fingerprint
                               color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                               selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk }
                }
                Flow {
                    width: parent.width; spacing: DsTheme.px(8)
                    CButton { enabled: root.canSendLink; label: "Send link to " + (Backend.selected.name || "phone"); icon: "send"; primary: true; onClicked: Mirror.openUrlOnPhone(Share.url) }
                    CButton { label: "Copy link"; icon: "clipboard"; onClicked: { Tools.copyText(Share.url); Backend.toast("Link copied", false) } }
                    CButton { label: "Stop sharing"; icon: "close"; danger: true; onClicked: Share.stop() }
                }
            }

            // Not running
            Column {
                visible: !Share.active
                width: parent.width
                spacing: DsTheme.px(12)
                Flow {
                    width: parent.width; spacing: DsTheme.px(22)
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Share.allowControl; label: "Allow control"; onToggled: (v) => Share.allowControl = v }
                          Text { text: "Allow control from the phone"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Share.shareClipboard; label: "Share clipboard"; onToggled: (v) => Share.shareClipboard = v }
                          Text { text: "Share clipboard"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                }
                CSection { text: "Stop automatically after" }
                Row {
                    spacing: DsTheme.px(8)
                    Repeater {
                        model: [{ l: "15 min", v: 15 }, { l: "30 min", v: 30 }, { l: "1 hour", v: 60 }, { l: "Never", v: 0 }]
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(88)
                            label: modelData.l; selected: Share.minutes === modelData.v
                            onClicked: Share.minutes = modelData.v
                        }
                    }
                }
                CButton { label: Share.starting ? "Starting..." : "Start remote desktop"; icon: "tv"; primary: true; enabled: !Share.starting && Share.x11vncFound; onClicked: Share.start() }
            }

            CFold {
                width: parent.width
                title: "How it works"
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "Open this PC in the phone's browser: touch is the mouse and the phone keyboard types. It is encrypted, uses a one-time link and password, and stops by itself or when this app closes. The first time, the browser warns about a self-signed certificate: check that the fingerprint matches the one above, then continue. X11 only."
                    color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
                }
            }
        }
    }
}
