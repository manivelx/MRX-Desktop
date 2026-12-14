import QtQuick

Flickable {
    id: root
    signal navigate(string page)

    readonly property var dev: Backend.selected
    readonly property var plugins: dev.plugins || []
    readonly property var sims: dev.sims || []
    function has(p) { return plugins.indexOf(p) >= 0 }
    readonly property int battery: dev.battery === undefined ? -1 : dev.battery
    readonly property int columns: width > DsTheme.px(640) ? 2 : 1
    readonly property real cardW: (width - (columns - 1) * DsTheme.px(14)) / columns

    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        Flow {
            width: parent.width
            spacing: DsTheme.px(14)

            CCard {
                width: root.cardW
                title: "Battery"; icon: "batt"
                DsDotText { text: root.battery >= 0 ? root.battery + "%" : "--"; pitch: DsTheme.px(7); color: DsTheme.ink }
                Row {
                    spacing: DsTheme.px(5)
                    Repeater {
                        model: 20
                        Rectangle {
                            required property int index
                            width: DsTheme.px(9); height: width; radius: width / 2
                            color: root.battery >= 0 && index < Math.round(root.battery / 5)
                                   ? (root.dev.charging ? DsTheme.accent : DsTheme.ink) : DsTheme.surface3
                        }
                    }
                }
                Text {
                    text: root.battery < 0 ? "Not reported" : root.dev.charging ? "Charging" : "On battery"
                    color: DsTheme.inkDim
                    font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; font.letterSpacing: 1.2
                    font.capitalization: Font.AllUppercase
                }
            }

            CCard {
                width: root.cardW
                title: "Mobile network"; icon: "signal"
                DsDotText { text: root.sims.length > 0 ? (root.sims[0].type || "--") : "WIFI"; pitch: DsTheme.px(7); color: DsTheme.ink }
                Repeater {
                    model: root.sims
                    delegate: Row {
                        required property var modelData
                        required property int index
                        spacing: DsTheme.px(10)
                        Text { width: DsTheme.px(96); text: modelData.name !== "" ? modelData.name : "SIM " + (index + 1); elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
                        Text { width: DsTheme.px(44); text: modelData.type; color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                        Row {
                            spacing: DsTheme.px(5); anchors.verticalCenter: parent.verticalCenter
                            Repeater {
                                model: 4
                                Rectangle { required property int index; width: DsTheme.px(8); height: width; radius: width / 2; color: index < modelData.strength ? DsTheme.ink : DsTheme.surface3 }
                            }
                        }
                    }
                }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.15
                    text: root.sims.length > 1 ? "KDE Connect lists every SIM but does not say which one carries mobile data; your phone's status bar does. A 5G network in non-standalone mode is reported as LTE."
                                                 : root.sims.length === 1 ? "A 5G network in non-standalone mode is reported by Android as LTE."
                                                                           : "Linked over the local network"
                    color: DsTheme.inkFaint; font.pixelSize: DsTheme.textMicro
                }
            }
        }

        CCard {
            width: parent.width
            title: "Quick actions"; icon: "bolt"
            Flow {
                width: parent.width
                spacing: DsTheme.px(10)
                CTile { icon: "wifi"; title: "Ping"; detail: "Send a ping"; supported: root.has("ping"); onClicked: Backend.ping() }
                CTile { icon: "find"; title: "Find phone"; detail: "Make it ring"; supported: root.has("findmyphone"); onClicked: Backend.ring() }
                CTile { icon: "clipboard"; title: "Clipboard"; detail: "Send to phone"; supported: root.has("clipboard"); onClicked: Backend.sendClipboard() }
                CTile { icon: "send"; title: "Send files"; detail: "Drop or choose"; supported: root.has("share"); onClicked: root.navigate("share") }
                CTile { icon: "folder"; title: "Storage"; detail: "Browse phone"; supported: root.has("sftp"); onClicked: root.navigate("files") }
                CTile { icon: "bell"; title: "Notifications"; detail: Backend.notifications.count + " active"; supported: root.has("notifications"); onClicked: root.navigate("notifications") }
            }
        }

        CCard {
            width: parent.width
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
                Text { text: root.plugins.length + " active of " + (root.dev.supported ? root.dev.supported.length : 0); color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
            }
            Row {
                spacing: DsTheme.px(10)
                CButton { label: "Unpair"; icon: "unlink"; danger: true; onClicked: Backend.unpair() }
            }
        }
    }
}
