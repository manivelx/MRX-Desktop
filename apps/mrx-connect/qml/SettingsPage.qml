import QtQuick

// Two scopes in one page. "device": the selected device's own settings. "app": this PC and the app.
Flickable {
    id: root
    objectName: "settingsPage"
    property string scope: "device"
    readonly property bool deviceScope: scope === "device"
    readonly property bool isPhone: ["phone", "smartphone"].indexOf(dev.type || "phone") >= 0
    signal navigate(string page)
    readonly property var dev: Backend.selected
    readonly property var loaded: dev.plugins || []
    readonly property var supported: dev.supported || []
    readonly property var names: ({
        battery: "Battery status", ping: "Ping", findmyphone: "Find my phone", share: "Share files and text",
        clipboard: "Clipboard sync", notifications: "Notification mirroring", mprisremote: "Media remote",
        remotecontrol: "Remote input", remotekeyboard: "Remote keyboard", remotecommands: "Remote commands",
        sftp: "Storage browser", sms: "Messages", connectivity_report: "Network status",
        telephony: "Call alerts", contacts: "Contacts", presenter: "Presentation remote"
    })
    function pretty(p) { return names[p] !== undefined ? names[p] : p }

    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        // ---- this device -----------------------------------------------------------------
        CCard {
            width: parent.width
            visible: root.deviceScope
            title: "Device"; icon: "phone"
            Grid {
                columns: 2
                columnSpacing: DsTheme.px(18)
                rowSpacing: DsTheme.px(6)
                CSection { text: "Name" }
                Text { text: root.dev.name || ""; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
                CSection { text: "Type" }
                Text { text: root.dev.type || ""; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
                CSection { text: "ID" }
                Text { text: root.dev.id || ""; color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
                CSection { text: "Plugins" }
                Text { text: root.loaded.length + " active of " + root.supported.length; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
            }
        }

        // ---- this PC and the app ---------------------------------------------------------
        CCard {
            width: parent.width
            visible: !root.deviceScope
            title: "This PC"; icon: "laptop"
            Row {
                width: parent.width
                spacing: DsTheme.px(8)
                CField { id: nameField; width: parent.width - saveBtn.width - DsTheme.px(8); placeholder: "Name shown on your phone"; text: Backend.announcedName; onAccepted: Backend.rename(text) }
                CButton { id: saveBtn; label: "Save"; primary: true; enabled: nameField.text.trim().length > 0 && nameField.text !== Backend.announcedName; onClicked: Backend.rename(nameField.text) }
            }
        }

        CCard {
            width: parent.width
            visible: root.deviceScope && root.isPhone
            title: "Mobile network watch"; icon: "signal"
            Row {
                spacing: DsTheme.px(12)
                DsToggle { checked: NetWatch.enabled; label: "Show the phone's mobile network"; onToggled: (v) => NetWatch.enabled = v }
                Text { text: "Show the phone's mobile network (5G / 4G) using adb"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
            }
            Row {
                spacing: DsTheme.px(12)
                DsToggle { checked: NetWatch.notify; label: "Notify me when it changes"; onToggled: (v) => NetWatch.notify = v }
                Text { text: "Show a desktop notification when the network changes"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: NetWatch.live ? "Now: " + NetWatch.generation + " (" + NetWatch.detail + ")" : (NetWatch.note !== "" ? NetWatch.note : "Waiting for a reading")
                color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Connect the phone by USB or wireless debugging. MRX Connect checks its mobile network every five seconds and reports a change after the new network stays the same for about ten seconds."
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }

        CCard {
            width: parent.width
            visible: !root.deviceScope
            title: "Appearance"; icon: "sun"
            CSection { text: "Theme" }
            Row {
                spacing: DsTheme.px(8)
                Repeater {
                    model: ["dark", "light", "manga"]
                    delegate: DsChip {
                        required property var modelData
                        width: DsTheme.px(84); height: DsTheme.px(30)
                        label: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                        selected: Prefs.mode === modelData
                        onClicked: Prefs.mode = modelData
                    }
                }
            }
            CSection { text: "Accent" }
            Row {
                spacing: DsTheme.px(10)
                Repeater {
                    model: ["#d71921", "#d6a84b", "#ff6a00", "#3ddc84", "#4da3ff", "#b57bff"]
                    delegate: Rectangle {
                        required property var modelData
                        width: DsTheme.px(30); height: width; radius: width / 2
                        color: modelData
                        border.width: Prefs.accent.toLowerCase() === modelData ? 3 : 0
                        border.color: DsTheme.ink
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button; Accessible.name: "Accent " + modelData
                        Keys.onReturnPressed: Prefs.accent = modelData
                        Keys.onSpacePressed: Prefs.accent = modelData
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Prefs.accent = modelData }
                    }
                }
            }
            CSection { text: "Size" }
            Row {
                spacing: DsTheme.px(8)
                Repeater {
                    model: [0.9, 1.0, 1.15, 1.3]
                    delegate: DsChip {
                        required property var modelData
                        width: DsTheme.px(66); height: DsTheme.px(30)
                        label: Math.round(modelData * 100) + "%"
                        selected: Math.abs(Prefs.scale - modelData) < 0.01
                        onClicked: Prefs.scale = modelData
                    }
                }
            }
            Row {
                spacing: DsTheme.px(12)
                DsToggle { checked: Prefs.animate; label: "Animations"; onToggled: (v) => Prefs.animate = v }
                Text { text: "Animations"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
            }
        }

        CCard {
            width: parent.width
            visible: root.deviceScope && root.dev.paired === true
            title: "Plugins for " + (root.dev.name || ""); icon: "panel"
            Repeater {
                model: root.supported
                delegate: Item {
                    required property var modelData
                    width: col.width - DsTheme.px(36)
                    height: DsTheme.px(32)
                    Text { text: root.pretty(modelData); color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
                    DsToggle {
                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        label: root.pretty(modelData)
                        checked: root.loaded.indexOf(modelData) >= 0
                        onToggled: (v) => Backend.setPluginEnabled(modelData, v)
                    }
                }
            }
        }

        CCard {
            width: parent.width
            visible: root.deviceScope && root.dev.paired === true
            title: "Pairing"; icon: "unlink"
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Unpairing forgets " + (root.dev.name || "this device") + ". It has to be paired again before MRX Connect can use it."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            Row {
                spacing: DsTheme.px(10)
                CButton { label: "Unpair"; icon: "unlink"; danger: true; onClicked: Backend.unpair() }
            }
        }

        CCard {
            width: parent.width
            visible: !root.deviceScope
            title: "About"; icon: "essential"
            Text { width: parent.width; wrapMode: Text.WordWrap; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody; lineHeight: 1.25
                   text: "MRX Connect " + Qt.application.version + ". Discovery, pairing and encryption are handled by KDE Connect (kdeconnectd); this app is only the interface." }
        }
    }
}
