import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    readonly property bool canSendLink: (Backend.selected.plugins || []).indexOf("share") >= 0 && Backend.selected.reachable === true
    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: Mirror.refresh()

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        // ---- phone screen on this PC ------------------------------------------------
        CCard {
            width: parent.width
            title: "Phone screen on this PC"; icon: "phone"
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
                text: "Mirroring uses scrcpy and adb. Install them, then press Refresh:"
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }
            TextEdit {
                visible: !Mirror.adbFound || !Mirror.scrcpyFound
                width: parent.width; readOnly: true; selectByMouse: true
                text: "sudo pacman -S --needed scrcpy android-tools"
                color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
            }

            DsDotText { visible: Mirror.running; text: "MIRRORING"; pitch: DsTheme.px(4); color: DsTheme.accent }

            Repeater {
                model: Mirror.devices
                delegate: Rectangle {
                    required property var modelData
                    width: col.width - DsTheme.px(36)
                    height: DsTheme.px(54)
                    radius: DsTheme.radiusChip
                    color: DsTheme.surface
                    border.width: DsTheme.manga ? 1 : 0; border.color: DsTheme.outline
                    Column {
                        x: DsTheme.px(14); anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - DsTheme.px(380)
                        Text { width: parent.width; text: modelData.model; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.serial + "  ·  " + (modelData.wireless ? "wireless" : "usb") + "  ·  " + modelData.state
                            color: modelData.state === "device" ? DsTheme.inkDim : DsTheme.accent
                            font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        }
                    }
                    Row {
                        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
                        spacing: DsTheme.px(8)
                        CButton { visible: !modelData.wireless && modelData.state === "device"; enabled: !Mirror.busy; label: "Go wireless"; icon: "wifi"; onClicked: Mirror.goWireless(modelData.serial) }
                        CButton { visible: modelData.wireless && modelData.state === "device"; enabled: !Mirror.busy; label: "Back to USB only"; icon: "unlink"; onClicked: Mirror.goUsb(modelData.serial) }
                        CButton {
                            enabled: modelData.state === "device" && Mirror.scrcpyFound && !Mirror.running
                            label: "Mirror"; icon: "tv"; primary: true
                            onClicked: Mirror.start(modelData.serial)
                        }
                    }
                }
            }
            Text {
                visible: Mirror.adbFound && Mirror.devices.length === 0
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "No phone found. Plug it in with USB debugging on, or connect wirelessly below."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            Flow {
                width: parent.width
                spacing: DsTheme.px(8)
                CButton { label: "Refresh"; icon: "refresh"; onClicked: Mirror.refresh() }
                CButton { visible: Mirror.running; label: "Stop mirroring"; icon: "close"; danger: true; onClicked: Mirror.stop() }
            }

            CSection { text: "Options" }
            Flow {
                width: parent.width
                spacing: DsTheme.px(8)
                Repeater {
                    model: [{ l: "Auto size", v: 0 }, { l: "1024 px", v: 1024 }, { l: "1440 px", v: 1440 }, { l: "1920 px", v: 1920 }]
                    delegate: DsChip {
                        required property var modelData
                        height: DsTheme.px(30); width: DsTheme.px(92)
                        label: modelData.l; selected: Mirror.maxSize === modelData.v
                        onClicked: Mirror.maxSize = modelData.v
                    }
                }
            }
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
                Row { spacing: DsTheme.px(8); DsToggle { checked: Mirror.lockShape; label: "Lock window shape"; onToggled: (v) => Mirror.lockShape = v }
                      Text { text: "Lock window shape"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
            }
            Text {
                visible: Mirror.fitState !== ""
                width: parent.width; wrapMode: Text.WordWrap
                text: Mirror.fitState
                color: Mirror.fitState.indexOf("Could not") === 0 ? DsTheme.accent : DsTheme.inkDim
                font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }

            CSection { text: "Wireless" }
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
                text: "Connect your phone's hotspot on this PC once, press Trust this network, and turn Auto-connect on. After one USB \"Go wireless\", the app then reconnects adb by itself whenever the PC is on that hotspot, and never on any other network."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }
            Row {
                width: parent.width; spacing: DsTheme.px(8)
                CField { id: ssidField; width: parent.width - trustBtn.width - DsTheme.px(8); placeholder: "Hotspot name (Wi-Fi network)"; text: Mirror.trustedSsid; onAccepted: Mirror.trustedSsid = text }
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
            Text {
                visible: Mirror.status !== ""
                width: parent.width; wrapMode: Text.WordWrap
                text: Mirror.status
                color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "The mirror window opens in the phone's own shape, titled MRX Mirror - (model), with the window class mrx-mirror, so a window rule can float it (see docs/WM-MIRROR-RULE.md). With a window rule, turn Lock window shape off so the window can follow the phone when it rotates. On the phone: Settings, About phone, tap Build number seven times, then Developer options, and turn on USB debugging."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Security: Go wireless uses adb over your network. Your PC's key still has to be approved once on the phone, but the screen is not encrypted on the way, and the phone keeps listening on port 5555 until it restarts or you press Back to USB only. Use it on a network you trust (that is why auto-connect only acts on the one hotspot you pick). Android's own Wireless debugging (Android 11 and later) is encrypted, but its switch stays greyed out unless the phone is connected to Wi-Fi (not mobile data or a hotspot). USB is always safe."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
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

            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "You see and control this PC from the phone's browser (touch is the mouse, the phone keyboard types). Everything goes over TLS, the page sits under a random one-time path, and the session needs the one-time password; the VNC server itself only listens on this PC. The first time, the browser warns that the certificate is self-signed: compare its fingerprint with the one above, then continue. Sharing stops by itself and when this app closes. X11 only."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }
    }
}
