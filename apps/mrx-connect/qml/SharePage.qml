import QtQuick

Flickable {
    id: root
    signal navigate(string page)
    signal pickFiles(string title, string action, var callback)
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
            title: "Send files"; icon: "send"
            Rectangle {
                id: drop
                width: parent.width
                height: DsTheme.px(150)
                radius: DsTheme.radiusCard
                color: dropArea.containsDrag ? DsTheme.surface3 : DsTheme.surface
                border.width: 2
                border.color: dropArea.containsDrag ? DsTheme.accent : DsTheme.outline
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Column {
                    anchors.centerIn: parent
                    spacing: DsTheme.px(12)
                    DsDotText { anchors.horizontalCenter: parent.horizontalCenter; text: dropArea.containsDrag ? "RELEASE" : "DROP FILES"; pitch: DsTheme.px(3); color: dropArea.containsDrag ? DsTheme.accent : DsTheme.ink }
                    CButton { anchors.horizontalCenter: parent.horizontalCenter; label: "Choose files"; icon: "folder"; primary: true; onClicked: root.pickFiles("Send files to " + (Backend.selected.name || "device"), "Send", function(urls) { Backend.shareFiles(urls) }) }
                }
                DropArea {
                    id: dropArea
                    anchors.fill: parent
                    onDropped: (ev) => { if (ev.hasUrls) Backend.shareFiles(ev.urls) }
                }
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "Files go straight to the phone over the encrypted KDE Connect link."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
        }

        CCard {
            width: parent.width
            title: "Text or link"; icon: "message"
            CField { id: txt; width: parent.width; placeholder: "Type text or paste a link"; onAccepted: Backend.shareText(txt.text) }
            Row {
                spacing: DsTheme.px(10)
                CButton { label: "Send text"; icon: "send"; enabled: txt.text.length > 0; onClicked: { Backend.shareText(txt.text); txt.clear() } }
                CButton { label: "Open link on phone"; icon: "link"; enabled: txt.text.length > 0; onClicked: { Backend.shareUrl(txt.text); txt.clear() } }
            }
        }

        CCard {
            width: parent.width
            title: "Clipboard"; icon: "clipboard"
            Text {
                width: parent.width; wrapMode: Text.WordWrap
                text: "Copy something on this PC, then send it to the phone's clipboard."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textSmall
            }
            CButton { label: "Send clipboard"; icon: "clipboard"; enabled: (Backend.selected.plugins || []).indexOf("clipboard") >= 0; onClicked: Backend.sendClipboard() }
        }
    }
}
