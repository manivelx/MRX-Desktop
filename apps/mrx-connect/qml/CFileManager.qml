import QtQuick
import QtQuick.Controls
import Qt.labs.folderlistmodel

// In-app file manager for the mounted phone storage: browse, copy to the PC, upload, new folder, rename, delete.
// It never leaves the mounted folder (the C++ side refuses changes outside it as well).
Item {
    id: root
    property string rootPath: ""            // the mount point
    property var storages: []               // [{ path, name }] storage locations offered by the phone
    signal pickFiles(string title, string action, var callback)

    property var selected: ({})             // filePath -> { dir }
    property int selCount: 0
    property string filter: ""
    property int sortBy: 0
    property bool flip: false               // toggled to force a re-read (sshfs sends no change notifications)
    property string mode: ""                // "", "mkdir", "rename", "delete"
    readonly property string currentPath: Tools.localPath(folderModel.folder)
    readonly property string downloadDir: (Tools.localPath(Tools.place("downloads")) || Tools.localPath(Tools.place("home"))) + "/MRX Phone"

    implicitHeight: DsTheme.px(560)
    onRootPathChanged: openStart()
    // The phone reports its storages after the mount: move off the bare mount point then.
    onStoragesChanged: if (currentPath === rootPath && storages.length > 0) go(storages[0].path)
    Component.onCompleted: openStart()

    Binding { target: Fm; property: "root"; value: root.rootPath }

    // Test aid (MRX_TEST_FM_RELOAD=ms): reload once and report how many entries the folder had before and after.
    Timer { running: TestFmReload > 0; interval: 800; onTriggered: console.log("FM count initial", folderModel.count) }
    Timer { running: TestFmReload > 0; interval: TestFmReload; onTriggered: { console.log("FM count before reload", folderModel.count); root.reload() } }
    Timer { running: TestFmReload > 0; interval: TestFmReload + 1500; onTriggered: console.log("FM count after reload", folderModel.count) }

    function openStart() {
        if (rootPath === "") return
        const first = storages.length > 0 ? storages[0].path : rootPath
        go(first)
    }
    function go(path) { clearSelection(); filter = ""; search.clear(); mode = ""; folderModel.folder = Tools.urlForPath(path) }
    function reload() { flip = !flip }
    function clearSelection() { selected = ({}); selCount = 0 }
    function toggle(path, isDir) {
        const s = Object.assign({}, selected)
        if (s[path] !== undefined) delete s[path]; else s[path] = { dir: isDir }
        selected = s
        let n = 0; for (const k in s) ++n
        selCount = n
    }
    function selectedPaths() { const a = []; for (const k in selected) a.push(k); return a }
    function fmtSize(b) {
        if (b < 1024) return b + " B"
        const u = ["KiB", "MiB", "GiB", "TiB"]; let v = b / 1024, i = 0
        while (v >= 1024 && i < u.length - 1) { v /= 1024; ++i }
        return v.toFixed(v < 10 ? 1 : 0) + " " + u[i]
    }
    function relPath() {
        const r = currentPath.startsWith(rootPath) ? currentPath.substring(rootPath.length) : currentPath
        return r === "" ? "/" : r
    }
    function oneName() { const p = selectedPaths(); return p.length === 1 ? p[0].split("/").pop() : "" }

    Connections {
        target: Fm
        function onFinished(ok) { root.reload(); if (ok) { root.clearSelection(); root.mode = "" } }
    }

    FolderListModel {
        id: folderModel
        showDirs: true
        showFiles: true
        showDotAndDotDot: false
        showHidden: false
        showDirsFirst: true
        // flip adds a duplicate pattern: same results, but it makes the model re-read the directory
        nameFilters: { const p = root.filter === "" ? "*" : "*" + root.filter + "*"; return root.flip ? [p, p] : [p] }
        sortField: root.sortBy === 1 ? FolderListModel.Size : root.sortBy === 2 ? FolderListModel.Time : FolderListModel.Name
        sortReversed: root.sortBy === 2
    }
    // Re-read the folder on demand (changes made on the phone side send no notification over sshfs).


    // ---- top bar: storages, up, path, filter, sort -----------------------------------------------------
    Column {
        id: headBar
        width: parent.width
        spacing: DsTheme.px(8)

        Flow {
            width: parent.width; spacing: DsTheme.px(6)
            visible: root.storages.length > 1
            Repeater {
                model: root.storages
                delegate: DsChip {
                    required property var modelData
                    height: DsTheme.px(28); width: sn.implicitWidth + DsTheme.px(24)
                    label: modelData.name
                    selected: root.currentPath === modelData.path || root.currentPath.startsWith(modelData.path + "/")
                    onClicked: root.go(modelData.path)
                    Text { id: sn; visible: false; text: modelData.name; font.pixelSize: DsTheme.textSmall; font.weight: Font.DemiBold }
                }
            }
        }
        Row {
            width: parent.width; spacing: DsTheme.px(8)
            CButton { id: upBtn; height: DsTheme.px(34); icon: "up"; enabled: root.currentPath !== root.rootPath && root.currentPath !== "/"; onClicked: root.go(Tools.localPath(folderModel.parentFolder)); Accessible.name: "Up one folder" }
            CButton { height: DsTheme.px(34); icon: "refresh"; onClicked: root.reload(); Accessible.name: "Reload" }
            Rectangle {
                width: parent.width - upBtn.width * 2 - DsTheme.px(24); height: DsTheme.px(34); radius: height / 2; color: DsTheme.surface3
                Text { anchors.verticalCenter: parent.verticalCenter; x: DsTheme.px(14); width: parent.width - DsTheme.px(28); elide: Text.ElideLeft; text: root.relPath(); color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
            }
        }
        Row {
            width: parent.width; spacing: DsTheme.px(8)
            CField { id: search; width: parent.width - sortRow.width - DsTheme.px(8); height: DsTheme.px(32); placeholder: "Filter this folder"; onTextChanged: root.filter = text.trim() }
            Row {
                id: sortRow; spacing: DsTheme.px(4)
                Repeater {
                    model: ["Name", "Size", "Date"]
                    delegate: DsChip { required property var modelData; required property int index; height: DsTheme.px(32); width: DsTheme.px(60); label: modelData; selected: root.sortBy === index; onClicked: root.sortBy = index }
                }
            }
        }
    }

    // ---- list ----------------------------------------------------------------------------------------------
    Rectangle {
        id: listBox
        y: headBar.height + DsTheme.px(10)
        width: parent.width
        height: parent.height - y - footBar.height - DsTheme.px(10)
        radius: DsTheme.radiusChip
        color: DsTheme.surface
        ListView {
            id: list
            anchors.fill: parent; anchors.margins: DsTheme.px(6)
            clip: true; spacing: DsTheme.px(2)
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
                width: ListView.view.width - DsTheme.px(10); height: DsTheme.px(38); radius: DsTheme.radiusChip
                color: isSel ? DsTheme.surface3 : rowArea.containsMouse ? DsTheme.surface2 : "transparent"
                border.width: isSel ? 1 : 0; border.color: DsTheme.accent
                Accessible.role: Accessible.ListItem
                Accessible.name: fileName + (fileIsDir ? ", folder" : "") + (isSel ? ", selected" : "")

                MouseArea { id: rowArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { if (row.fileIsDir) root.go(row.filePath); else root.toggle(row.filePath, false) }
                    onDoubleClicked: { if (!row.fileIsDir) Backend.openPath(row.filePath) } }
                Rectangle {   // selection mark: works for folders too, and sits above the row's own click area
                    id: mark
                    x: DsTheme.px(8); anchors.verticalCenter: parent.verticalCenter
                    width: DsTheme.px(18); height: width; radius: width / 2
                    color: row.isSel ? DsTheme.accent : "transparent"; border.width: 2; border.color: row.isSel ? DsTheme.accent : DsTheme.inkFaint
                    DsIcon { anchors.centerIn: parent; visible: row.isSel; name: "tick"; size: DsTheme.px(12); color: DsTheme.accentInk }
                    MouseArea { anchors.fill: parent; anchors.margins: -DsTheme.px(6); cursorShape: Qt.PointingHandCursor; onClicked: root.toggle(row.filePath, row.fileIsDir) }
                }
                DsIcon { x: DsTheme.px(36); anchors.verticalCenter: parent.verticalCenter; name: row.fileIsDir ? "folder" : "file"; size: DsTheme.px(16); color: row.fileIsDir ? DsTheme.accent : DsTheme.inkDim }
                Text { x: DsTheme.px(62); anchors.verticalCenter: parent.verticalCenter; width: parent.width - DsTheme.px(62) - DsTheme.px(200); text: row.fileName; elide: Text.ElideMiddle; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: row.fileIsDir ? Font.DemiBold : Font.Normal }
                Text { anchors.right: parent.right; anchors.rightMargin: DsTheme.px(112); anchors.verticalCenter: parent.verticalCenter; visible: !row.fileIsDir; text: root.fmtSize(row.fileSize); color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
                Text { anchors.right: parent.right; anchors.rightMargin: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter; text: Qt.formatDateTime(row.fileModified, "d MMM yyyy"); color: DsTheme.inkFaint; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro }
            }
            Text { anchors.centerIn: parent; visible: folderModel.count === 0; text: root.filter !== "" ? "Nothing matches the filter" : "This folder is empty"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
        }
    }

    // ---- actions ----------------------------------------------------------------------------------------------
    Column {
        id: footBar
        anchors.bottom: parent.bottom
        width: parent.width
        spacing: DsTheme.px(8)

        // progress
        Column {
            visible: Fm.busy || Fm.status !== ""
            width: parent.width; spacing: DsTheme.px(4)
            Row {
                visible: Fm.busy; spacing: DsTheme.px(3)
                Repeater {
                    model: 40
                    Rectangle {
                        required property int index
                        width: Math.max(DsTheme.px(3), (root.width - 39 * DsTheme.px(3)) / 40); height: DsTheme.px(5); radius: height / 2
                        color: Fm.progress >= 0 ? (index < Math.round(Fm.progress * 40) ? DsTheme.accent : DsTheme.outline)
                                                : ((index + Math.floor(Date.now() / 250)) % 8 < 3 ? DsTheme.accent : DsTheme.outline)
                    }
                }
            }
            Text { width: parent.width; elide: Text.ElideRight; text: Fm.status; color: Fm.error ? DsTheme.accent : DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
        }

        // inline prompts
        Row {
            visible: root.mode === "mkdir" || root.mode === "rename"
            width: parent.width; spacing: DsTheme.px(8)
            CField { id: nameField; width: parent.width - okBtn.width - cancelBtn.width - DsTheme.px(16); placeholder: root.mode === "mkdir" ? "New folder name" : "New name"
                     onAccepted: okBtn.clicked() }
            CButton { id: okBtn; label: root.mode === "mkdir" ? "Create" : "Rename"; primary: true; enabled: nameField.text.trim().length > 0 && !Fm.busy
                      onClicked: { if (root.mode === "mkdir") Fm.mkdir(root.currentPath, nameField.text); else Fm.rename(root.selectedPaths()[0], nameField.text) } }
            CButton { id: cancelBtn; label: "Cancel"; onClicked: root.mode = "" }
        }
        Row {
            visible: root.mode === "delete"
            width: parent.width; spacing: DsTheme.px(8)
            Text { width: parent.width - delBtn.width - delCancel.width - DsTheme.px(16); anchors.verticalCenter: parent.verticalCenter; wrapMode: Text.WordWrap
                   text: "Delete " + root.selCount + (root.selCount === 1 ? " item" : " items") + " from the phone? This cannot be undone."; color: DsTheme.accent; font.pixelSize: DsTheme.textBody }
            CButton { id: delBtn; label: "Delete"; danger: true; enabled: !Fm.busy; onClicked: Fm.remove(root.selectedPaths()) }
            CButton { id: delCancel; label: "Keep"; onClicked: root.mode = "" }
        }

        Flow {
            width: parent.width; spacing: DsTheme.px(8)
            CButton { enabled: root.selCount > 0 && !Fm.busy; label: "Copy to PC"; icon: "download"; primary: true; onClicked: Fm.copy(root.selectedPaths(), root.downloadDir) }
            CButton { enabled: !Fm.busy; label: "Upload files"; icon: "send"
                      onClicked: root.pickFiles("Upload to " + root.relPath(), "Upload", function(urls) { Fm.copy(urls, root.currentPath) }) }
            CButton { enabled: !Fm.busy; label: "New folder"; icon: "plus"; onClicked: { nameField.clear(); root.mode = "mkdir"; nameField.focusInput() } }
            CButton { enabled: root.selCount === 1 && !Fm.busy; label: "Rename"; onClicked: { nameField.text = root.oneName(); root.mode = "rename"; nameField.focusInput() } }
            CButton { enabled: root.selCount === 1 && !root.selected[root.selectedPaths()[0]].dir; label: "Open"; onClicked: Backend.openPath(root.selectedPaths()[0]) }
            CButton { enabled: root.selCount > 0 && !Fm.busy; label: "Delete"; danger: true; icon: "trash"; onClicked: root.mode = "delete" }
            CButton { visible: root.selCount > 0; label: "Clear"; onClicked: root.clearSelection() }
            CButton { label: "PC folder"; icon: "folder"; onClicked: Backend.openPath(root.downloadDir) }
        }
    }
}
