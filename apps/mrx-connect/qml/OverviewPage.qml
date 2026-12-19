import QtQuick

Flickable {
    id: root
    signal navigate(string page)

    readonly property var dev: Backend.selected
    readonly property var plugins: dev.plugins || []
    readonly property var sims: dev.sims || []

    // The type KDE Connect gives a SIM, replaced by the live one when the phone is on adb.
    function simType(sim) {
        if (!(NetWatch.live && ["phone", "smartphone"].indexOf(root.dev.type || "phone") >= 0)) return sim.type
        var slots = NetWatch.simSlots, k
        if (!slots || slots.length === 0) return sim.type
        if (root.sims.length === 1) {
            for (k = 0; k < slots.length; ++k) if (slots[k].data) return slots[k].gen
            return slots[0].gen
        }
        var nm = (sim.name || "").toLowerCase()
        if (nm !== "") for (k = 0; k < slots.length; ++k) {
            var op = (slots[k].op || "").toLowerCase()
            if (op !== "" && (op.indexOf(nm) >= 0 || nm.indexOf(op) >= 0)) return slots[k].gen
        }
        return sim.type
    }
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
            id: topCards
            width: parent.width
            spacing: DsTheme.px(14)
            // Side by side the two cards share the taller height, so no empty gap is left.
            readonly property real rowH: Math.max(battCard.implicitHeight, netCard.implicitHeight)

            CCard {
                id: battCard
                width: root.cardW
                height: root.columns === 2 ? topCards.rowH : implicitHeight
                stretch: true
                title: "Battery"; icon: "batt"
                Row {
                    width: parent.width
                    spacing: DsTheme.px(32)
                    DsDotText { id: battNum; text: root.battery >= 0 ? root.battery + "%" : "--"; pitch: DsTheme.px(7); color: DsTheme.ink }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: DsTheme.px(3)
                        CSection { text: "State" }
                        Text { text: root.battery < 0 ? "Not reported" : root.dev.charging ? "Charging" : "On battery"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: DsTheme.px(3)
                        CSection { text: "Level" }
                        Text {
                            text: root.battery < 0 ? "--" : root.battery >= 95 ? "Full" : root.battery > 40 ? "Good" : root.battery > 15 ? "Low" : "Critical"
                            color: root.battery >= 0 && root.battery <= 15 && !root.dev.charging ? DsTheme.accent : DsTheme.ink
                            font.pixelSize: DsTheme.textBody
                        }
                    }
                }
                // Twenty segments that share the card's whole width.
                Row {
                    id: segments
                    width: parent.width
                    spacing: DsTheme.px(4)
                    readonly property real segW: (width - 19 * spacing) / 20
                    Repeater {
                        model: 20
                        Rectangle {
                            required property int index
                            width: segments.segW; height: DsTheme.px(12); radius: DsTheme.px(3)
                            color: root.battery >= 0 && index < Math.round(root.battery / 5)
                                   ? (root.dev.charging ? DsTheme.accent : (root.battery <= 15 ? DsTheme.accent : DsTheme.ink)) : DsTheme.surface3
                        }
                    }
                }
            }

            CCard {
                id: netCard
                width: root.cardW
                height: root.columns === 2 ? topCards.rowH : implicitHeight
                stretch: true
                title: "Mobile network"; icon: "signal"
                // The live reading belongs to the phone on adb; only use it for a phone.
                readonly property bool live: NetWatch.live && ["phone", "smartphone"].indexOf(root.dev.type || "phone") >= 0

                // Same four parts in the same order whether or not the live reading is there, so the card never changes shape.
                Row {
                    width: parent.width
                    spacing: DsTheme.px(32)
                    DsDotText { id: netNum; text: netCard.live ? NetWatch.generation : (root.sims.length > 0 ? (root.sims[0].type || "--") : "WIFI"); pitch: DsTheme.px(7); color: DsTheme.ink }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - netNum.width - parent.spacing
                        elide: Text.ElideRight
                        text: netCard.live ? NetWatch.detail + (NetWatch.operatorName !== "" ? "  ·  " + NetWatch.operatorName : "") : "From KDE Connect"
                        color: netCard.live ? DsTheme.ink : DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                    }
                }
                Repeater {
                    model: root.sims
                    delegate: Row {
                        required property var modelData
                        required property int index
                        spacing: DsTheme.px(10)
                        Text { width: DsTheme.px(96); text: modelData.name !== "" ? modelData.name : "SIM " + (index + 1); elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
                        Text { width: DsTheme.px(44); text: root.simType(modelData); color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                        Row {
                            spacing: DsTheme.px(5); anchors.verticalCenter: parent.verticalCenter
                            Repeater {
                                model: 4
                                Rectangle { required property int index; width: DsTheme.px(8); height: width; radius: width / 2; color: index < modelData.strength ? DsTheme.ink : DsTheme.surface3 }
                            }
                        }
                    }
                }
                Item {   // as tall as its text, so no empty band is left under it
                    width: parent.width; height: noteText.implicitHeight
                    Text {
                        id: noteText
                        width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.15
                        text: netCard.live ? "Live from the phone over adb (read from " + NetWatch.via + "). " + NetWatch.note
                                           : "Not live. KDE Connect shows 5G in non-standalone mode as LTE. Connect the phone with adb (USB, or Go wireless on the Screen page) for the real state. " + NetWatch.note
                        color: DsTheme.inkFaint; font.pixelSize: DsTheme.textMicro
                    }
                }
            }
        }

        CCard {
            width: parent.width
            title: "Quick actions"; icon: "bolt"
            Grid {
                id: tiles
                width: parent.width
                spacing: DsTheme.px(10)
                // Equal tiles in whole rows; a Grid has a fixed column count, so the last tile never wraps early.
                columns: width > DsTheme.px(1000) ? 3 : (width > DsTheme.px(440) ? 2 : 1)
                readonly property real tw: Math.floor((width - (columns - 1) * spacing) / columns)
                CTile { icon: "wifi"; title: "Ping"; width: tiles.tw; detail: "Send a ping"; supported: root.has("ping"); onClicked: Backend.ping() }
                CTile { icon: "find"; title: "Find phone"; width: tiles.tw; detail: "Make it ring"; supported: root.has("findmyphone"); onClicked: Backend.ring() }
                CTile { icon: "clipboard"; title: "Clipboard"; width: tiles.tw; detail: "Send to phone"; supported: root.has("clipboard"); onClicked: Backend.sendClipboard() }
                CTile { icon: "send"; title: "Send files"; width: tiles.tw; detail: "Drop or choose"; supported: root.has("share"); onClicked: root.navigate("share") }
                CTile { icon: "folder"; title: "Storage"; width: tiles.tw; detail: "Browse phone"; supported: root.has("sftp"); onClicked: root.navigate("files") }
                CTile { icon: "bell"; title: "Notifications"; width: tiles.tw; detail: Backend.notifications.count + " active"; supported: root.has("notifications"); onClicked: root.navigate("notifications") }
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
                CButton { label: "Device settings"; icon: "gear"; onClicked: root.navigate("settings") }
            }
        }
    }
}
