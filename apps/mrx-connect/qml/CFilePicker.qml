import QtQuick
import QtQuick.Controls
import Qt.labs.folderlistmodel

// In-app file picker in the MRX style (replaces the stock dialog): places, clickable path, search,
// sorting, multi-select across folders, and a footer that says what will be sent.
Popup {
    id: root
    property string title: "Choose files"
    property string actionLabel: "Send"
    signal picked(var urls)

    property var selected: ({})        // filePath -> { url, size }
    property int selCount: 0
    property real selBytes: 0
    property string filter: ""
    property bool showHidden: false
    property int sortBy: 0             // 0 name, 1 size, 2 date

    readonly property string currentPath: Tools.localPath(folderModel.folder)

    function fmtSize(b) {
        if (b < 1024) return b + " B"
        const u = ["KiB", "MiB", "GiB", "TiB"]; let v = b / 1024, i = 0
        while (v >= 1024 && i < u.length - 1) { v /= 1024; ++i }
        return v.toFixed(v < 10 ? 1 : 0) + " " + u[i]
    }
    function fmtDate(d) { return Qt.formatDateTime(d, "d MMM yyyy") }
    function toggle(path, url, size) {
        const s = Object.assign({}, selected)
        if (s[path] !== undefined) delete s[path]; else s[path] = { url: url, size: size }
        selected = s
        recount()
    }
    function recount() {
        let n = 0, b = 0
        for (const k in selected) { ++n; b += selected[k].size }
        selCount = n; selBytes = b
    }
    function selectAllHere() {
        const s = Object.assign({}, selected)
        for (let i = 0; i < folderModel.count; ++i) {
            if (folderModel.get(i, "fileIsDir")) continue
            s[folderModel.get(i, "filePath")] = { url: folderModel.get(i, "fileUrl"), size: folderModel.get(i, "fileSize") }
        }
        selected = s; recount()
    }
    function clearSelection() { selected = ({}); recount() }
    function go(url) { filter = ""; searchField.clear(); folderModel.folder = url }
    function confirm() {
        if (selCount === 0) return
        const urls = []
        for (const k in selected) urls.push(selected[k].url)
        Prefs.lastDir = folderModel.folder.toString()
        picked(urls)
        close()
    }
    function openPicker() {
        clearSelection()
        const last = Prefs.lastDir
        folderModel.folder = last !== "" ? last : Tools.place("home")
        open()
    }

    parent: Overlay.overlay
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    padding: 0
    width: Math.min(parent.width - DsTheme.px(40), DsTheme.px(920))
    height: Math.min(parent.height - DsTheme.px(40), DsTheme.px(640))
    x: Math.round((parent.width - width) / 2)
    y: Math.round((parent.height - height) / 2)
    onClosed: Prefs.lastDir = folderModel.folder.toString()

    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.62) }
    background: Rectangle {
        radius: DsTheme.radiusCard
        color: DsTheme.surface2
        border.width: 1
        border.color: DsTheme.outline
    }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: DsTheme.motionMedium } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: DsTheme.motionFast } }

    FolderListModel {
        id: folderModel
        showDirs: true
        showFiles: true
        showDotAndDotDot: false
        showHidden: root.showHidden
        showDirsFirst: true
        nameFilters: root.filter === "" ? ["*"] : ["*" + root.filter + "*"]
        sortField: root.sortBy === 1 ? FolderListModel.Size : root.sortBy === 2 ? FolderListModel.Time : FolderListModel.Name
        sortReversed: root.sortBy === 2           // newest first when sorting by date
        onFolderChanged: crumbs.scrollToEnd()
    }

    contentItem: FocusScope {
        focus: true
        Keys.onReturnPressed: root.confirm()
        Keys.onEnterPressed: root.confirm()

        // ---- header -------------------------------------------------------------------
        Item {
            id: head
            x: DsTheme.px(20); y: DsTheme.px(16)
            width: parent.width - DsTheme.px(40); height: DsTheme.px(36)
            Row {
                spacing: DsTheme.px(10)
                anchors.verticalCenter: parent.verticalCenter
                DsIcon { name: "folder"; size: DsTheme.px(18); color: DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                Text { text: root.title; color: DsTheme.ink; font.pixelSize: DsTheme.px(18); font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
            }
            CButton { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; icon: "close"; onClicked: root.close(); Accessible.name: "Close" }
        }

        // ---- path bar ---------------------------------------------------------------------
        Row {
            id: bar
            x: DsTheme.px(20); y: head.y + head.height + DsTheme.px(10)
            width: parent.width - DsTheme.px(40); height: DsTheme.px(36)
            spacing: DsTheme.px(8)
            CButton { id: upBtn; height: parent.height; icon: "up"; enabled: root.currentPath !== "/"; onClicked: root.go(folderModel.parentFolder); Accessible.name: "Up one folder" }
            Rectangle {
                width: parent.width - upBtn.width - DsTheme.px(8); height: parent.height
                radius: height / 2; color: DsTheme.surface3
                ListView {
                    id: crumbs
                    anchors.fill: parent; anchors.leftMargin: DsTheme.px(8); anchors.rightMargin: DsTheme.px(8)
                    orientation: ListView.Horizontal
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    function scrollToEnd() { positionViewAtEnd() }
                    model: {
                        const parts = root.currentPath.split("/").filter(p => p !== "")
                        const out = [{ label: "/", path: "/" }]
                        let acc = ""
                        for (const p of parts) { acc += "/" + p; out.push({ label: p, path: acc }) }
                        return out
                    }
                    onModelChanged: Qt.callLater(positionViewAtEnd)
                    delegate: Item {
                        required property var modelData
                        required property int index
                        width: crumbRow.implicitWidth; height: crumbs.height
                        Row {
                            id: crumbRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: DsTheme.px(2)
                            DsIcon { visible: index > 0; name: "chev"; size: DsTheme.px(12); color: DsTheme.inkFaint; anchors.verticalCenter: parent.verticalCenter }
                            Text {
                                text: modelData.label
                                color: index === crumbs.count - 1 ? DsTheme.ink : DsTheme.inkDim
                                font.pixelSize: DsTheme.textBody
                                font.weight: index === crumbs.count - 1 ? Font.DemiBold : Font.Normal
                                leftPadding: DsTheme.px(4); rightPadding: DsTheme.px(4)
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.go(Tools.urlForPath(modelData.path)) }
                    }
                }
            }
        }

        // ---- body --------------------------------------------------------------------------
        Item {
            id: body
            x: DsTheme.px(20); y: bar.y + bar.height + DsTheme.px(12)
            width: parent.width - DsTheme.px(40)
            height: foot.y - y - DsTheme.px(12)

            // places
            Column {
                id: places
                width: DsTheme.px(168)
                spacing: DsTheme.px(4)
                CSection { text: "Places"; bottomPadding: DsTheme.px(4) }
                Repeater {
                    model: [{ l: "Home", k: "home", i: "home" }, { l: "Desktop", k: "desktop", i: "tv" }, { l: "Documents", k: "documents", i: "file" },
                            { l: "Downloads", k: "downloads", i: "download" }, { l: "Pictures", k: "pictures", i: "find" },
                            { l: "Music", k: "music", i: "speaker" }, { l: "Videos", k: "videos", i: "play" }]
                    delegate: Rectangle {
                        id: placeItem
                        required property var modelData
                        readonly property string url: Tools.place(modelData.k)
                        visible: url !== ""
                        width: places.width; height: visible ? DsTheme.px(34) : 0
                        radius: DsTheme.radiusChip
                        color: folderModel.folder.toString() === url ? DsTheme.ink : placeArea.containsMouse ? DsTheme.surface3 : "transparent"
                        Row {
                            x: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter; spacing: DsTheme.px(10)
                            DsIcon { name: modelData.i; size: DsTheme.px(15); color: folderModel.folder.toString() === placeItem.url ? DsTheme.surface : DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
                            Text { text: modelData.l; color: folderModel.folder.toString() === placeItem.url ? DsTheme.surface : DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
                        }
                        MouseArea { id: placeArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.go(placeItem.url) }
                    }
                }
                Rectangle {
                    width: places.width; height: DsTheme.px(34); radius: DsTheme.radiusChip
                    color: root.currentPath === "/" ? DsTheme.ink : rootArea.containsMouse ? DsTheme.surface3 : "transparent"
                    Row {
                        x: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter; spacing: DsTheme.px(10)
                        DsIcon { name: "panel"; size: DsTheme.px(15); color: root.currentPath === "/" ? DsTheme.surface : DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
                        Text { text: "File system"; color: root.currentPath === "/" ? DsTheme.surface : DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter }
                    }
                    MouseArea { id: rootArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.go(Tools.rootUrl()) }
                }
            }

            // list side
            Item {
                x: places.width + DsTheme.px(16)
                width: parent.width - x
                height: parent.height

                Row {
                    id: tools
                    width: parent.width; height: DsTheme.px(34)
                    spacing: DsTheme.px(8)
                    CField { id: searchField; width: parent.width - sortRow.width - hiddenBtn.width - DsTheme.px(16); height: parent.height; placeholder: "Filter this folder"; onTextChanged: root.filter = text.trim() }
                    Row {
                        id: sortRow
                        spacing: DsTheme.px(4)
                        Repeater {
                            model: ["Name", "Size", "Date"]
                            delegate: DsChip {
                                required property var modelData
                                required property int index
                                height: tools.height; width: DsTheme.px(62)
                                label: modelData; selected: root.sortBy === index
                                onClicked: root.sortBy = index
                            }
                        }
                    }
                    CButton { id: hiddenBtn; height: parent.height; label: "Hidden"; primary: root.showHidden; onClicked: root.showHidden = !root.showHidden }
                }

                ListView {
                    id: list
                    y: tools.height + DsTheme.px(10)
                    width: parent.width; height: parent.height - y
                    clip: true
                    spacing: DsTheme.px(2)
                    model: folderModel
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { implicitWidth: DsTheme.px(5); radius: width / 2; color: DsTheme.outline }
                        background: Item {}
                    }
                    delegate: Rectangle {
                        id: row
                        required property string fileName
                        required property string filePath
                        required property url fileUrl
                        required property bool fileIsDir
                        required property double fileSize
                        required property date fileModified
                        readonly property bool isSel: root.selected[filePath] !== undefined
                        width: ListView.view.width - DsTheme.px(10)
                        height: DsTheme.px(42)
                        radius: DsTheme.radiusChip
                        color: isSel ? DsTheme.surface3 : rowArea.containsMouse ? Qt.rgba(1, 1, 1, 0.04) : "transparent"
                        border.width: isSel ? 1 : 0
                        border.color: DsTheme.accent
                        Accessible.role: Accessible.ListItem
                        Accessible.name: fileName + (fileIsDir ? ", folder" : isSel ? ", selected" : "")

                        Rectangle {   // selection dot (files) / nothing for folders
                            id: mark
                            x: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
                            width: DsTheme.px(18); height: width; radius: width / 2
                            visible: !row.fileIsDir
                            color: row.isSel ? DsTheme.accent : "transparent"
                            border.width: 2; border.color: row.isSel ? DsTheme.accent : DsTheme.inkFaint
                            DsIcon { anchors.centerIn: parent; visible: row.isSel; name: "tick"; size: DsTheme.px(12); color: DsTheme.accentInk }
                        }
                        DsIcon {
                            x: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
                            visible: row.fileIsDir; name: "folder"; size: DsTheme.px(18); color: DsTheme.accent
                        }
                        DsIcon { x: DsTheme.px(38); anchors.verticalCenter: parent.verticalCenter; visible: !row.fileIsDir; name: "file"; size: DsTheme.px(16); color: DsTheme.inkDim }
                        Text {
                            x: row.fileIsDir ? DsTheme.px(40) : DsTheme.px(66); anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - DsTheme.px(210)
                            text: row.fileName; elide: Text.ElideMiddle
                            color: DsTheme.ink; font.pixelSize: DsTheme.textBody
                            font.weight: row.fileIsDir ? Font.DemiBold : Font.Normal
                        }
                        Text {
                            anchors.right: parent.right; anchors.rightMargin: DsTheme.px(122)
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !row.fileIsDir
                            text: root.fmtSize(row.fileSize)
                            color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                        }
                        Text {
                            anchors.right: parent.right; anchors.rightMargin: DsTheme.px(12)
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.fmtDate(row.fileModified)
                            color: DsTheme.inkFaint; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        }
                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { if (row.fileIsDir) root.go(row.fileUrl); else root.toggle(row.filePath, row.fileUrl.toString(), row.fileSize) }
                            onDoubleClicked: { if (!row.fileIsDir) { if (!row.isSel) root.toggle(row.filePath, row.fileUrl.toString(), row.fileSize); root.confirm() } }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: folderModel.count === 0
                        text: root.filter !== "" ? "Nothing matches the filter" : "This folder is empty"
                        color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
                    }
                }
            }
        }

        // ---- footer ----------------------------------------------------------------------------
        Item {
            id: foot
            x: DsTheme.px(20)
            y: parent.height - height - DsTheme.px(16)
            width: parent.width - DsTheme.px(40); height: DsTheme.px(40)
            Row {
                spacing: DsTheme.px(10)
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: root.selCount === 0 ? "Choose files to continue" : root.selCount + (root.selCount === 1 ? " file" : " files") + "  ·  " + root.fmtSize(root.selBytes)
                    color: root.selCount === 0 ? DsTheme.inkDim : DsTheme.ink
                    font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                    anchors.verticalCenter: parent.verticalCenter
                }
                CButton { label: "Select all here"; height: DsTheme.px(30); onClicked: root.selectAllHere() }
                CButton { visible: root.selCount > 0; label: "Clear"; height: DsTheme.px(30); onClicked: root.clearSelection() }
            }
            Row {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                spacing: DsTheme.px(8)
                CButton { label: "Cancel"; onClicked: root.close() }
                CButton { label: root.actionLabel + (root.selCount > 0 ? " " + root.selCount : ""); icon: "send"; primary: true; enabled: root.selCount > 0; onClicked: root.confirm() }
            }
        }
    }
}
