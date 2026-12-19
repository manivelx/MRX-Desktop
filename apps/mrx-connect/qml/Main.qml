import QtQuick
import QtQuick.Window

Window {
    id: win

    readonly property var pages: [
        { id: "overview",      label: "Overview",      icon: "home",     plugin: "" },
        { id: "share",         label: "Share",         icon: "send",     plugin: "share" },
        { id: "notifications", label: "Notifications", icon: "bell",     plugin: "notifications" },
        { id: "media",         label: "Media",         icon: "speaker",  plugin: "mprisremote" },
        { id: "remote",        label: "Remote",        icon: "mouse",    plugin: "remotecontrol" },
        { id: "commands",      label: "Commands",      icon: "terminal", plugin: "remotecommands" },
        { id: "files",         label: "Files",         icon: "folder",   plugin: "sftp" },
        { id: "screen",        label: "Screen",        icon: "tv",       plugin: "" },
        { id: "messages",      label: "Messages",      icon: "message",  plugin: "sms" },
        { id: "settings",      label: "Settings",      icon: "gear",     plugin: "" }
    ]
    property var pickCallback: null
    property string page: StartPage !== "" ? StartPage : "overview"
    readonly property bool compact: width < DsTheme.px(760)
    readonly property var dev: Backend.selected
    readonly property bool hasDevice: Backend.selectedId !== ""
    // Pages that do not depend on a paired device.
    // "settings" is the selected device's own settings (plugins, phone network watch, unpair);
    // "appsettings" is this PC and the app (name shown to other devices, appearance, about).
    readonly property bool appScope: page === "appsettings"
    readonly property bool standalone: appScope || page === "screen"
    readonly property bool usable: hasDevice && dev.paired === true && dev.reachable === true

    width: StartPopup ? DsTheme.px(460) : DsTheme.px(1040)
    height: StartPopup ? DsTheme.px(700) : DsTheme.px(680)
    minimumWidth: DsTheme.px(400)
    minimumHeight: DsTheme.px(500)
    visible: !StartHidden
    color: DsTheme.surface
    title: "MRX Connect"

    function iconFor(type) {
        return type === "tablet" ? "tablet" : type === "laptop" ? "laptop"
             : (type === "desktop" || type === "tv") ? "tv" : "phone"
    }
    function stateLabel(s) {
        return s === "connected" ? "Connected" : s === "offline" ? "Offline"
             : s === "incoming" ? "Pair request" : s === "requested" ? "Waiting" : "Available"
    }
    // Reads dev.plugins directly so the binding re-evaluates when the plugin list changes.
    function pageAllowed(p) {
        if (p.plugin === "") return true
        return usable && (dev.plugins || []).indexOf(p.plugin) >= 0
    }
    readonly property var currentPage: { for (const p of pages) if (p.id === page) return p; return pages[0] }
    readonly property bool pageOk: pageAllowed(currentPage)
    // Full labels only when they all fit; otherwise icons, with the label kept on the selected tab.
    readonly property real labelsWidth: { let w = 0; for (const p of pages) w += p.label.length * DsTheme.px(6.8) + DsTheme.px(52); return w }
    readonly property bool iconsOnly: labelsWidth > content.width - DsTheme.px(56)
    function go(id) { page = id }
    function pageFile(id) { if (id === "appsettings") return "SettingsPage.qml"; return id.charAt(0).toUpperCase() + id.slice(1) + "Page.qml" }

    Binding { target: DsTheme; property: "mode"; value: Prefs.mode }
    Binding { target: DsTheme; property: "accent"; value: Prefs.accent }
    Binding { target: DsTheme; property: "scale"; value: Prefs.scale }
    Binding { target: DsTheme; property: "animate"; value: Prefs.animate }

    TransferWindow { id: transferWindow }
    Connections {
        target: Service
        function onSendRequested(files) { transferWindow.pick(files) }
        function onShowRequested() { win.show(); win.raise(); win.requestActivate() }
        function onHideRequested() { win.hide() }
        function onToggleRequested() {
            if (win.visible && win.active) win.hide()
            else { win.show(); win.raise(); win.requestActivate() }
        }
    }
    Connections {
        target: Backend
        function onToast(message, error) { toast.show(message, error) }
    }
    Connections {
        target: NetWatch
        function onGenerationChanged(from, to, text) { toast.show(text, to < from) }
    }
    Connections {
        target: Mirror
        function onHotspotConnected(address) { toast.show("Phone connected over your hotspot (" + address + ")", false) }
        function onInputError(message) { toast.show(message, true) }
        function onUrlOpened(ok, url, message) {
            if (ok) { toast.show("Opened on the phone", false); return }
            // No adb: send it through KDE Connect. Android may show that as a notification to tap.
            Backend.shareUrl(url)
        }
    }
    readonly property bool netLive: NetWatch.live && ["phone", "smartphone"].indexOf(win.dev.type || "phone") >= 0
    onVisibleChanged: Backend.setActive(visible)
    onActiveChanged: if (active) Backend.refresh()
    Component.onCompleted: {
        Backend.setActive(visible)
        if (StartSend.length > 0) transferWindow.pick(StartSend)
    }

    Shortcut { sequence: "Ctrl+Q"; onActivated: Qt.quit() }
    Shortcut { sequence: "Escape"; enabled: StartPopup || StartHidden; onActivated: win.hide() }

    // ---- device rail (wide) / device strip (compact) ----------------------------
    Rectangle {
        id: rail
        visible: !win.compact
        width: DsTheme.px(272)
        height: parent.height
        color: DsTheme.surface
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: DsTheme.outline }

        Column {
            id: brand
            x: DsTheme.px(20); y: DsTheme.px(22)
            spacing: DsTheme.px(6)
            Row {
                spacing: DsTheme.px(4)   // one dot gap, same as between letters
                DsDotText { text: "MR"; pitch: DsTheme.px(4); color: DsTheme.ink }
                DsDotText { text: "X"; pitch: DsTheme.px(4); color: DsTheme.accent }
            }
            Text {
                text: "CONNECT"
                color: DsTheme.inkDim
                font.family: DsTheme.monoFamily
                font.pixelSize: DsTheme.textSmall
                font.letterSpacing: 4
            }
        }

        CSection { id: devLabel; x: DsTheme.px(20); y: DsTheme.px(100); text: "Devices" }

        ListView {
            id: devList
            x: DsTheme.px(12); y: DsTheme.px(122)
            width: rail.width - DsTheme.px(24)
            height: rail.height - y - DsTheme.px(70)
            spacing: DsTheme.px(6)
            clip: true
            model: Backend.devices
            delegate: Rectangle {
                id: item
                readonly property bool current: Backend.selectedId === model.id
                width: ListView.view.width
                height: DsTheme.px(62)
                radius: DsTheme.radiusChip
                color: current ? DsTheme.ink : area.containsMouse ? DsTheme.surface3 : DsTheme.surface2
                border.width: DsTheme.manga ? 1 : 0
                border.color: DsTheme.outline
                Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                Accessible.role: Accessible.Button
                Accessible.name: model.name + ", " + win.stateLabel(model.state)

                Rectangle {
                    id: badge
                    x: DsTheme.px(12); anchors.verticalCenter: parent.verticalCenter
                    width: DsTheme.px(38); height: width; radius: width / 2
                    color: item.current ? DsTheme.surface : DsTheme.surface3
                    DsIcon {
                        anchors.centerIn: parent
                        name: win.iconFor(model.type)
                        size: DsTheme.px(18)
                        color: model.state === "connected" ? (item.current ? DsTheme.accent : DsTheme.ink) : DsTheme.inkDim
                    }
                }
                Column {
                    anchors.left: badge.right; anchors.leftMargin: DsTheme.px(10)
                    anchors.right: parent.right; anchors.rightMargin: DsTheme.px(10)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: DsTheme.px(2)
                    Text {
                        width: parent.width
                        text: model.name
                        elide: Text.ElideRight
                        color: item.current ? DsTheme.surface : DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                        font.weight: Font.DemiBold
                    }
                    Row {
                        spacing: DsTheme.px(8)
                        Text {
                            text: win.stateLabel(model.state)
                            color: model.state === "incoming" ? DsTheme.accent : (item.current ? DsTheme.surface3 : DsTheme.inkDim)
                            font.family: DsTheme.monoFamily
                            font.pixelSize: DsTheme.textMicro
                            font.letterSpacing: 1.2
                            font.capitalization: Font.AllUppercase
                        }
                        Text {
                            visible: model.battery >= 0
                            text: model.battery + "%" + (model.charging ? " +" : "")
                            color: item.current ? DsTheme.surface3 : DsTheme.inkDim
                            font.family: DsTheme.monoFamily
                            font.pixelSize: DsTheme.textMicro
                        }
                    }
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Backend.select(model.id)
                }
            }
        }

        Row {
            x: DsTheme.px(12)
            anchors.bottom: parent.bottom; anchors.bottomMargin: DsTheme.px(18)
            width: rail.width - DsTheme.px(24)
            spacing: DsTheme.px(8)
            CButton { width: (parent.width - parent.spacing) / 2; icon: "refresh"; label: "Rescan"; onClicked: Backend.refresh() }
            CButton { width: (parent.width - parent.spacing) / 2; icon: "gear"; label: "Settings"; primary: win.page === "appsettings"; onClicked: win.go("appsettings") }
        }
    }

    ListView {
        id: strip
        visible: win.compact
        x: DsTheme.px(12); y: DsTheme.px(12)
        width: parent.width - DsTheme.px(24)
        height: DsTheme.px(40)
        orientation: ListView.Horizontal
        spacing: DsTheme.px(6)
        clip: true
        model: Backend.devices
        delegate: DsChip {
            height: strip.height
            width: Math.max(DsTheme.px(100), lbl.implicitWidth + DsTheme.px(28))
            label: model.name
            selected: Backend.selectedId === model.id
            onClicked: Backend.select(model.id)
            Text { id: lbl; visible: false; text: model.name; font.pixelSize: DsTheme.textSmall; font.weight: Font.DemiBold }
        }
    }

    // ---- content ------------------------------------------------------------------
    Item {
        id: content
        x: win.compact ? 0 : rail.width
        y: win.compact ? strip.y + strip.height + DsTheme.px(6) : 0
        width: parent.width - x
        height: parent.height - y

        // Header
        Item {
            id: header
            visible: (win.hasDevice || win.appScope) && Backend.online
            x: DsTheme.px(28); y: DsTheme.px(22)
            width: parent.width - DsTheme.px(56)
            height: DsTheme.px(58)
            Row {
                spacing: DsTheme.px(14)
                Rectangle {
                    width: DsTheme.px(52); height: width; radius: width / 2; color: DsTheme.surface2
                    anchors.verticalCenter: parent.verticalCenter
                    DsIcon { anchors.centerIn: parent; name: win.appScope ? "laptop" : win.iconFor(win.dev.type); size: DsTheme.px(24); color: DsTheme.ink }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: DsTheme.px(4)
                    Text { text: win.appScope ? "MRX Connect" : (win.dev.name || ""); color: DsTheme.ink; font.pixelSize: DsTheme.px(24); font.weight: Font.DemiBold }
                    Text {
                        text: win.appScope ? "This PC and the app" : win.stateLabel(win.dev.state || "") + (win.netLive ? "  ·  " + NetWatch.generation : (win.dev.cellType ? "  ·  " + win.dev.cellType : ""))
                        color: (win.usable || win.appScope) ? DsTheme.ink : DsTheme.inkDim
                        font.family: DsTheme.monoFamily
                        font.pixelSize: DsTheme.textSmall
                        font.letterSpacing: 1.4
                        font.capitalization: Font.AllUppercase
                    }
                }
            }
            Row {
                visible: !win.appScope && win.usable && (win.dev.battery >= 0 || win.netLive)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: DsTheme.px(10)
                DsDotText { visible: win.netLive; text: NetWatch.generation; pitch: DsTheme.px(4); color: DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
                DsIcon { visible: win.dev.charging === true && win.dev.battery >= 0; name: "bolt"; size: DsTheme.px(18); color: DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                DsDotText { visible: win.dev.battery >= 0; text: win.dev.battery + "%"; pitch: DsTheme.px(4); color: DsTheme.ink; anchors.verticalCenter: parent.verticalCenter }
            }
        }

        // Tabs
        Flickable {
            id: tabs
            visible: !win.appScope && (win.usable || win.standalone)
            x: DsTheme.px(28); y: header.y + header.height + DsTheme.px(16)
            width: parent.width - DsTheme.px(56)
            height: DsTheme.px(34)
            contentWidth: tabRow.width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: (e) => tabs.contentX = Math.max(0, Math.min(tabs.contentWidth - tabs.width,
                                                          tabs.contentX - (e.angleDelta.y !== 0 ? e.angleDelta.y : e.angleDelta.x) / 2))
            }
            Row {
                id: tabRow
                spacing: DsTheme.px(6)
                Repeater {
                    model: win.pages
                    delegate: CTab {
                        required property var modelData
                        height: tabs.height
                        label: modelData.label
                        icon: modelData.icon
                        selected: win.page === modelData.id
                        available: win.pageAllowed(modelData)
                        showLabel: selected || !win.iconsOnly
                        onClicked: win.go(modelData.id)
                    }
                }
            }
        }

        // Page area
        Item {
            id: pageArea
            x: DsTheme.px(28)
            y: (tabs.visible ? tabs.y + tabs.height : header.y + header.height) + DsTheme.px(16)
            width: parent.width - DsTheme.px(56)
            height: parent.height - y - DsTheme.px(18)

            Loader {
                id: pageLoader
                anchors.fill: parent
                active: win.standalone || (Backend.online && win.hasDevice && win.usable && win.pageOk)
                source: win.pageFile(win.page)
            }
            // The settings page is one file shown in two scopes.
            Binding {
                target: pageLoader.item
                property: "scope"
                value: win.appScope ? "app" : "device"
                when: pageLoader.item !== null && pageLoader.item.objectName === "settingsPage"
            }
            Connections {
                target: pageLoader.item
                ignoreUnknownSignals: true
                function onNavigate(p) { win.go(p) }
                function onPickFiles(title, action, cb) { win.pickCallback = cb; picker.title = title; picker.actionLabel = action; picker.openPicker() }
            }

            // Connected, but this device does not offer the feature the page needs
            CEmpty {
                anchors.fill: parent
                visible: Backend.online && win.usable && !win.pageOk && !win.standalone
                icon: win.currentPage.icon
                title: "NOT AVAILABLE"
                detail: win.dev.name + " is not offering " + win.currentPage.label.toLowerCase() + " right now. Turn the plugin on under Settings, or enable it in the KDE Connect app on the phone (and grant its permissions)."
                actionLabel: "Open settings"
                onAction: win.go("settings")
            }

            // Not paired / pairing in progress / offline
            Loader {
                anchors.fill: parent
                active: Backend.online && win.hasDevice && !win.usable && !win.standalone
                sourceComponent: pairingView
            }

            CEmpty {
                anchors.fill: parent
                visible: Backend.online && !win.hasDevice && !win.standalone
                icon: "phone"
                title: "NO DEVICES"
                detail: "Open KDE Connect on your phone and join the same network as this PC. Devices appear here as soon as they are found."
                actionLabel: "Rescan"
                onAction: Backend.refresh()
            }
            CEmpty {
                anchors.fill: parent
                visible: !Backend.online && !win.standalone
                icon: "power"
                title: "DAEMON OFFLINE"
                detail: "kdeconnectd is not running. MRX Connect needs it for discovery, pairing and encryption."
                actionLabel: "Start kdeconnectd"
                onAction: Backend.startDaemon()
            }
        }
    }

    Component {
        id: pairingView
        Item {
            readonly property string st: win.dev.state || "available"
            CEmpty {
                anchors.fill: parent
                icon: win.iconFor(win.dev.type)
                title: st === "incoming" ? "PAIR REQUEST" : st === "requested" ? "WAITING" : st === "offline" ? "OFFLINE" : "NOT PAIRED"
                detail: st === "incoming" ? (win.dev.name + " wants to pair with this PC. Only accept if you started it.")
                      : st === "requested" ? "Pairing request sent. Accept it on " + win.dev.name + "."
                      : st === "offline" ? win.dev.name + " is paired but not on the network right now. It reconnects on its own."
                      : "Pair with " + win.dev.name + " to share files, mirror notifications and more."
                actionLabel: ""
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height / 2 + DsTheme.px(96)
                spacing: DsTheme.px(10)
                CButton { visible: st === "available"; label: "Pair"; icon: "link"; primary: true; onClicked: Backend.requestPairing() }
                CButton { visible: st === "incoming"; label: "Accept"; icon: "check"; primary: true; onClicked: Backend.acceptPairing() }
                CButton { visible: st === "incoming"; label: "Reject"; icon: "close"; onClicked: Backend.rejectPairing() }
                CButton { visible: st === "requested"; label: "Cancel"; icon: "close"; onClicked: Backend.rejectPairing() }
                CButton { visible: st === "offline"; label: "Forget device"; icon: "unlink"; danger: true; onClicked: Backend.unpair() }
            }
        }
    }

    CFilePicker { id: picker; onPicked: (urls) => { if (win.pickCallback) win.pickCallback(urls) } }

    // ---- toast ----------------------------------------------------------------------
    Rectangle {
        id: toast
        property bool isError: false
        property alias text: toastText.text
        function show(msg, err) { text = msg; isError = err; opacity = 1; hideTimer.restart() }
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: DsTheme.px(22)
        width: Math.min(parent.width - DsTheme.px(40), toastText.implicitWidth + DsTheme.px(36))
        height: DsTheme.px(38)
        radius: height / 2
        color: DsTheme.ink
        border.width: isError ? 2 : 0
        border.color: DsTheme.accent
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: DsTheme.motionMedium } }
        Text {
            id: toastText
            anchors.centerIn: parent
            width: parent.width - DsTheme.px(24)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            color: DsTheme.surface
            font.pixelSize: DsTheme.textSmall
            font.weight: Font.DemiBold
        }
        Timer { id: hideTimer; interval: 3000; onTriggered: toast.opacity = 0 }
    }

    Timer { id: preselect; interval: 350; onTriggered: picker.selectAllHere() }

    Timer {
        interval: SnapDelay
        running: SnapFile !== ""
        onTriggered: { Tools.save(win, SnapFile); Tools.quit() }
    }

    // ---- screenshot driver (test aid: mrx-connect --demo --screenshots DIR) ---------------
    Timer {
        id: shotTimer
        interval: Backend.demo ? 750 : 1100
        repeat: true
        running: ShotsDir !== ""
        property string firstId: ""
        property int step: -1
        property string originalMode: Prefs.mode
        property var plan: {
            const out = []
            for (const m of ["dark", "light", "manga"])
                for (const p of win.pages)
                    out.push({ m: m, p: p.id, dev: "demo_pixel", w: 1040 })
            if (Backend.demo) {
                out.push({ m: "dark", p: "overview", dev: "demo_redmi", w: 1040, tag: "pair-request" })
                out.push({ m: "dark", p: "overview", dev: "demo_tab", w: 1040, tag: "offline" })
                out.push({ m: "dark", p: "overview", dev: "demo_laptop", w: 1040, tag: "not-paired" })
            }
            if (Backend.demo) {
                out.push({ m: "dark", p: "media", dev: "demo_old", w: 1040, tag: "not-available" })
                out.push({ m: "dark", p: "overview", dev: "demo_pixel", w: 860, tag: "tiled" })
            }
            out.push({ m: "dark", p: "screen", dev: "demo_pixel", w: 1040, h: 1500, tag: "tall" })
            out.push({ m: "dark", p: "files", dev: "demo_pixel", w: 1040, h: 1300, tag: "tall", mount: true })
            out.push({ m: "dark", p: "remote", dev: "demo_pixel", w: 1040, h: 900, tag: "tall" })
            out.push({ m: "dark", p: "share", dev: "demo_pixel", w: 1040, tag: "picker", pick: true })
            out.push({ m: "dark", p: "share", dev: "demo_pixel", w: 1040, tag: "picker-selected", pick: true, sel: true })
            out.push({ m: "light", p: "share", dev: "demo_pixel", w: 1040, tag: "picker", pick: true })
            out.push({ m: "dark", p: "overview", dev: "demo_pixel", w: 440, tag: "popup" })
            out.push({ m: "dark", p: "notifications", dev: "demo_pixel", w: 440, tag: "popup" })
            return out
        }
        onTriggered: {
            if (step >= 0) {
                const s = plan[step]
                Tools.save(win, ShotsDir + "/" + s.m + "-" + s.p + (s.tag ? "-" + s.tag : "") + ".png")
            }
            step++
            if (step >= plan.length) { Prefs.mode = originalMode; Tools.quit(); return }
            const n = plan[step]
            picker.close()
            if (firstId === "") firstId = Backend.selectedId
            Prefs.mode = n.m
            Backend.select(Backend.demo ? n.dev : firstId)
            win.width = DsTheme.px(n.w)
            win.height = DsTheme.px(n.h || 680)
            win.page = n.p
            if (n.mount) Backend.mountSftp()
            if (n.pick) {
                picker.title = "Send files to Pixel 8 Pro"; picker.openPicker()
                if (n.sel) { picker.go(Tools.place("downloads")); preselect.start() }
            }
        }
    }
}
