pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// The settings app: a page list on the left, a search box, and rows that write
// real settings. WM settings go through the WM (which validates and saves them);
// shell preferences live in the essential store.
Item {
    id: root

    property var mrxIpc: null
    property var store: null
    property var tools: null
    property var popupController: null
    property string monitorName: ""

    property string current: "appearance"
    property string query: ""

    // Display values are read from mrx-display once (not on every binding evaluation, each read
    // runs a process) and refreshed when the page opens and after every change.
    property int brightnessNow: 100
    property int kelvinNow: 6500
    property var ratesNow: []
    readonly property string activeOutput: mrxIpc ? (mrxIpc.activeMonitor || "") : ""
    // Manual backups and restores ask a second time; the question expires on its own.
    property string confirming: ""
    function reloadDisplay() {
        if (!tools)
            return
        brightnessNow = tools.brightnessLevel()
        kelvinNow = tools.nightTemperature()
        ratesNow = activeOutput !== "" ? tools.refreshRates(activeOutput) : []
    }
    Timer { id: confirmTimer; interval: 5000; onTriggered: root.confirming = "" }
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onDisplayChanged() { displayRefresh.restart() }
    }
    Timer { id: displayRefresh; interval: 900; onTriggered: root.reloadDisplay() }
    readonly property var refreshRow: ({
        page: "screen", kind: "choice", title: "Refresh rate", src: "tool", key: "rate",
        options: root.ratesNow.map(r => parseInt(r) + " Hz") })

    readonly property var wm: mrxIpc ? mrxIpc.settings || ({}) : ({})
    readonly property var prefs: store ? store.prefs || ({}) : ({})
    readonly property var machine: tools ? tools.machine || ({}) : ({})
    readonly property var update: tools ? tools.update || ({}) : ({})

    readonly property var pages: [
        { id: "appearance", title: "Appearance", group: "LOOK & FEEL", icon: "sun", desc: "Theme, size, accent and wallpaper" },
        { id: "bar", title: "Bar", group: "", icon: "panel", desc: "What the top bar shows" },
        { id: "windows", title: "Windows", group: "", icon: "focus", desc: "Tiling, gaps and focus" },
        { id: "screen", title: "Screen", group: "", icon: "lock", desc: "Lock and screen off" },
        { id: "dock", title: "Dock", group: "", icon: "essential", desc: "The dock and desktop widgets" },
        { id: "input", title: "Input", group: "DEVICES", icon: "keyboard", desc: "Key repeat" },
        { id: "keys", title: "Shortcuts", group: "", icon: "keyboard", desc: "Every key the desktop answers to" },
        { id: "sound", title: "Sound", group: "", icon: "speaker", desc: "Output volume" },
        { id: "network", title: "Network", group: "", icon: "wifi", desc: "Wi-Fi and Bluetooth" },
        { id: "essential", title: "Essential", group: "MRX", icon: "glyph", desc: "Essential Space and its apps" },
        { id: "game", title: "Game", group: "", icon: "bolt", desc: "Fewer effects while you play" },
        { id: "processes", title: "Processes", group: "SYSTEM", icon: "chart", desc: "What is running" },
        { id: "system", title: "System", group: "", icon: "gear", desc: "Versions, updates and backups" }
    ]
    // Section headings and one-line descriptions for the rows below.
    readonly property var sections: ({
        "Theme": "THEME", "Wallpaper": "WALLPAPER", "Animations": "MOTION", "Workspace animation": "MOTION",
        "Panel opacity": "SURFACES", "Window gaps": "SURFACES", "Border width": "SURFACES",
        "Tiling layout": "LAYOUT", "Master size": "LAYOUT", "Focus follows pointer": "FOCUS",
        "Enable dock": "DOCK", "Hide desktop widgets": "WIDGETS",
        "Lock and turn the screen off when idle": "IDLE", "Lock after": "IDLE", "Screen off after": "IDLE",
        "Night light": "NIGHT LIGHT", "Warmth": "NIGHT LIGHT",
        "Monitor brightness": "DISPLAYS", "Refresh rate": "DISPLAYS",
        "Custom key repeat": "REPEAT", "Repeat delay": "REPEAT", "Repeat rate": "REPEAT",
        "Output volume": "OUTPUT", "Muted": "OUTPUT", "Volume controls": "OUTPUT",
        "Wi-Fi": "RADIOS", "Bluetooth": "RADIOS", "Network panel": "RADIOS",
        "Processor": "THIS MACHINE", "Updates": "UPDATES", "Check for updates": "UPDATES", "Install updates": "UPDATES",
        "Back up settings": "BACKUPS", "Latest manual backup": "BACKUPS", "Restore latest manual backup": "BACKUPS",
        "Automatic backup": "BACKUPS", "Restore automatic backup": "BACKUPS",
        "Notes saved": "SPACE", "Apps built": "SPACE", "Assistant": "SPACE"
    })
    readonly property var descs: ({
        "Theme": "Dark is the signature. Light keeps the layout on white. Manga is ink on paper.",
        "Wallpaper": "The picture the shell draws behind your windows",
        "Animations": "Turn all motion off for a snappier feel",
        "Workspace animation": "How long a workspace switch takes",
        "Panel opacity": "How see-through the bars and panels are",
        "Window gaps": "Space between tiled windows",
        "Border width": "Thickness of the focus border",
        "Tiling layout": "How new windows are placed",
        "Master size": "Share of the screen the main window takes",
        "Focus follows pointer": "Focus the window under the mouse without a click",
        "Enable dock": "The dock hides on its own while windows are open",
        "Hide desktop widgets": "Hides them and keeps their order",
        "Lock and turn the screen off when idle": "Uses the screen locker you already run",
        "Custom key repeat": "Applies your own delay and rate on login",
        "Workspace 1-9": "Jump to a workspace, or send a window there with Shift",
        "Output volume": "Change it with the volume keys or the control centre",
        "Network panel": "Join networks and pair devices in the control centre",
        "Check for updates": "Looks at the repository, changes nothing",
        "Install updates": "Pulls the latest version and rebuilds",
        "Night light": "Warms the colours of every screen",
        "Warmth": "Lower is warmer and more yellow; 6500 K is no tint",
        "Monitor brightness": "Changes the monitor itself over DDC/CI (set up once with: mrx-display ddc-setup); software dimming otherwise",
        "Refresh rate": "Rates the active screen supports",
        "Back up settings": "Saves a new dated copy. Manual backups are kept until you remove them. Asks to confirm.",
        "Automatic backup": "Made once when MRX updates, and replaced by the next update",
        "Restore latest manual backup": "Puts your newest manual backup back. Asks to confirm.",
        "Restore automatic backup": "Puts back the settings from before the last update. Asks to confirm."
    })

    // Extra rows for the pages that only read what the shell already knows.
    readonly property var extraRows: [
        { page: "sound", kind: "info", title: "Output volume", srcInfo: "volume" },
        { page: "sound", kind: "info", title: "Muted", srcInfo: "muted" },
        { page: "sound", kind: "action", title: "Volume controls", label: "OPEN", act: "popup:control" },
        { page: "network", kind: "info", title: "Wi-Fi", srcInfo: "wifi" },
        { page: "network", kind: "info", title: "Bluetooth", srcInfo: "bluetooth" },
        { page: "network", kind: "action", title: "Network panel", label: "OPEN", act: "popup:control" },
        { page: "essential", kind: "toggle", title: "Hide desktop widgets", src: "dock", key: "widgetsHidden", dflt: false },
        { page: "essential", kind: "info", title: "Notes saved", srcInfo: "notes" },
        { page: "essential", kind: "info", title: "Apps built", srcInfo: "apps" }
    ]

    // kinds: toggle, stepper, choice, info, action
    readonly property var rows: [
        { page: "appearance", kind: "choice", title: "Theme", src: "set", key: "appearance.theme",
          options: ["dark", "light", "manga"] },
        { page: "appearance", kind: "choice", title: "Wallpaper", src: "set", key: "appearance.wallpaper",
          options: ["manga-dark", "manga-light", "none"] },
        { page: "appearance", kind: "toggle", title: "Animations", src: "set", key: "animation.enabled", dflt: true },
        { page: "appearance", kind: "stepper", title: "Workspace animation", src: "set",
          key: "animation.workspace_duration_ms", from: 100, to: 600, step: 50, scale: 1, unit: " ms", dflt: 280 },
        { page: "appearance", kind: "stepper", title: "Panel opacity", src: "set",
          key: "appearance.panel_opacity", from: 40, to: 100, step: 5, scale: 100, unit: "%", dflt: 94 },
        { page: "appearance", kind: "stepper", title: "Window gaps", src: "set",
          key: "appearance.gaps", from: 0, to: 32, step: 2, scale: 1, unit: " px", dflt: 8 },
        { page: "appearance", kind: "stepper", title: "Border width", src: "set",
          key: "appearance.border_width", from: 0, to: 8, step: 1, scale: 1, unit: " px", dflt: 2 },

        { page: "appearance", kind: "toggle", title: "Window shadows", src: "set", key: "compositor.shadows", dflt: true },
        { page: "appearance", kind: "toggle", title: "Blur behind glass windows (can flicker on slow GPUs)", src: "set", key: "compositor.blur", dflt: false },
        { page: "appearance", kind: "stepper", title: "Rounded corners (0 = square)", src: "set",
          key: "compositor.corner_radius", from: 0, to: 20, step: 2, scale: 1, unit: " px", dflt: 10 },

        { page: "bar", kind: "toggle", title: "Wi-Fi", src: "pref", key: "bar_wifi", dflt: true },
        { page: "bar", kind: "toggle", title: "Bluetooth", src: "pref", key: "bar_bluetooth", dflt: true },
        { page: "bar", kind: "toggle", title: "CPU", src: "pref", key: "bar_cpu", dflt: true },
        { page: "bar", kind: "toggle", title: "Memory", src: "pref", key: "bar_memory", dflt: true },
        { page: "bar", kind: "toggle", title: "Volume", src: "pref", key: "bar_volume", dflt: true },
        { page: "bar", kind: "toggle", title: "Battery", src: "pref", key: "bar_battery", dflt: true },
        { page: "bar", kind: "toggle", title: "Notifications", src: "pref", key: "bar_notifications", dflt: true },
        { page: "bar", kind: "toggle", title: "Kanji workspace numbers", src: "pref", key: "bar_kanji", dflt: true },

        { page: "windows", kind: "choice", title: "Tiling layout", src: "set", key: "window.layout",
          options: ["dwindle", "master-stack", "columns", "monocle"] },
        { page: "windows", kind: "stepper", title: "Master size", src: "set", key: "window.master_ratio",
          from: 20, to: 80, step: 5, scale: 100, unit: "%", dflt: 50 },
        { page: "windows", kind: "toggle", title: "Focus follows pointer", src: "set",
          key: "window.focus_follows_pointer", dflt: true },

        { page: "dock", kind: "toggle", title: "Enable dock", src: "dock", key: "dockEnabled", dflt: true,
          note: "The dock hides on its own while windows are open." },

        { page: "screen", kind: "toggle", title: "Lock and turn the screen off when idle", src: "pref",
          key: "idle_set", dflt: false, apply: "idle" },
        { page: "screen", kind: "stepper", title: "Lock after", src: "pref", key: "idle_lock_min",
          from: 1, to: 60, step: 1, scale: 1, unit: " min", dflt: 5, apply: "idle" },
        { page: "screen", kind: "stepper", title: "Screen off after", src: "pref", key: "idle_off_min",
          from: 1, to: 120, step: 1, scale: 1, unit: " min", dflt: 10, apply: "idle" },

        { page: "screen", kind: "toggle", title: "Night light", src: "tool", key: "nightOn", dflt: false },
        { page: "screen", kind: "stepper", title: "Warmth", src: "tool", key: "kelvin",
          from: 2500, to: 6500, step: 250, scale: 1, unit: " K", dflt: 4000 },
        { page: "screen", kind: "stepper", title: "Monitor brightness", src: "tool", key: "brightness",
          from: 5, to: 100, step: 5, scale: 1, unit: "%", dflt: 100 },

        { page: "input", kind: "toggle", title: "Custom key repeat", src: "pref", key: "repeat_set",
          dflt: false, apply: "repeat" },
        { page: "input", kind: "stepper", title: "Repeat delay", src: "pref", key: "repeat_delay",
          from: 150, to: 800, step: 50, scale: 1, unit: " ms", dflt: 300, apply: "repeat" },
        { page: "input", kind: "stepper", title: "Repeat rate", src: "pref", key: "repeat_rate",
          from: 10, to: 60, step: 5, scale: 1, unit: " /s", dflt: 30, apply: "repeat" },

        { page: "keys", kind: "info", title: "App launcher", value: "Super" },
        { page: "keys", kind: "info", title: "Terminal", value: "Super + Return" },
        { page: "keys", kind: "info", title: "Firefox", value: "Super + W" },
        { page: "keys", kind: "info", title: "Chromium", value: "Super + O" },
        { page: "keys", kind: "info", title: "Files", value: "Super + E" },
        { page: "keys", kind: "info", title: "Close window", value: "Super + Q" },
        { page: "keys", kind: "info", title: "Lock", value: "Super + L" },
        { page: "keys", kind: "info", title: "Settings", value: "Super + I" },
        { page: "keys", kind: "info", title: "Clipboard", value: "Super + V" },
        { page: "keys", kind: "info", title: "Workspace 1-9", value: "Super + 1-9" },
        { page: "keys", kind: "info", title: "Cycle layout", value: "Super + Alt + Space" },
        { page: "keys", kind: "info", title: "Screenshot / region", value: "Print / Super + Shift + S" },
        { page: "keys", kind: "info", title: "Volume", value: "Fn + Left/Right  or  Super + Alt + Left/Right" },
        { page: "keys", kind: "info", title: "Brightness", value: "Fn + Up/Down  or  Super + Alt + Up/Down" },

        { page: "system", kind: "info", title: "Processor", srcInfo: "cpuModel" },
        { page: "system", kind: "info", title: "Updates", srcInfo: "update" },
        { page: "system", kind: "action", title: "Check for updates", label: "CHECK", act: "check" },
        { page: "system", kind: "action", title: "Install updates", label: "UPDATE", act: "apply" },
        { page: "system", kind: "action", title: "Back up settings", label: "BACK UP", act: "backup", confirm: true },
        { page: "system", kind: "info", title: "Latest manual backup", srcInfo: "backup" },
        { page: "system", kind: "action", title: "Restore latest manual backup", label: "RESTORE", act: "restore", confirm: true },
        { page: "system", kind: "info", title: "Automatic backup", srcInfo: "autobackup" },
        { page: "system", kind: "action", title: "Restore automatic backup", label: "RESTORE", act: "restore-auto", confirm: true }
    ]

    readonly property var visibleRows: {
        const q = query.trim().toLowerCase()
        const all = rows.concat(extraRows, root.ratesNow.length > 1 ? [root.refreshRow] : [])
        const list = all.filter(r => q === "" ? r.page === current : r.title.toLowerCase().indexOf(q) >= 0)
        // Section headings between the cards, as in the original.
        const out = []
        let last = ""
        for (const r of list) {
            const sec = sections[r.title] || (pages.find(p => p.id === r.page) || {}).title.toUpperCase()
            if (sec !== last) {
                out.push({ kind: "header", title: sec })
                last = sec
            }
            out.push(r)
        }
        return out
    }
    readonly property var currentPage: pages.find(p => p.id === current) || pages[0]
    readonly property bool embedded: query.trim() === "" && (current === "processes" || current === "game")

    function read(row) {
        if (row.src === "set") {
            const parts = row.key.split(".")
            const group = wm[parts[0]] || ({})
            const value = group[parts[1]]
            if (value === undefined)
                return row.dflt !== undefined ? row.dflt : (row.options ? row.options[0] : false)
            return row.kind === "stepper" ? Math.round(value * row.scale) : value
        }
        if (row.src === "pref") {
            const value = prefs[row.key]
            return value === undefined ? row.dflt : value
        }
        if (row.src === "dock")
            return !store ? false : row.key === "dockEnabled" ? !store.dockDisabled : store.widgetsHidden
        if (row.src === "tool") {
            if (row.key === "brightness") return brightnessNow
            if (row.key === "nightOn") return kelvinNow < 6500
            if (row.key === "kelvin") return kelvinNow < 6500 ? kelvinNow : row.dflt
            if (row.key === "rate") {
                const current = ratesNow.find(r => String(r).endsWith("*"))
                return current !== undefined ? parseInt(current) + " Hz" : ""
            }
        }
        return false
    }

    function write(row, value) {
        if (row.src === "set") {
            mrxIpc.setSetting(row.key, row.kind === "stepper" ? value / row.scale : value)
        } else if (row.src === "pref") {
            store.setPref(row.key, value)
            if (row.apply === "idle") {
                if (row.key !== "idle_set")
                    store.setPref("idle_set", true)
                if (store.pref("idle_set", false))
                    tools.applyIdle(store.pref("idle_lock_min", 5) * 60, store.pref("idle_off_min", 10) * 60)
            } else if (row.apply === "repeat") {
                if (row.key !== "repeat_set")
                    store.setPref("repeat_set", true)
                if (store.pref("repeat_set", false))
                    tools.applyKeyRepeat(store.pref("repeat_delay", 300), store.pref("repeat_rate", 30))
            }
        } else if (row.src === "tool") {
            if (!tools)
                return
            if (row.key === "brightness") {
                brightnessNow = value
                tools.setBrightness(value)
            } else if (row.key === "kelvin") {
                kelvinNow = value
                tools.setNightTemperature(value)
            } else if (row.key === "nightOn") {
                if (value !== (kelvinNow < 6500))
                    tools.toggleNightLight()
                kelvinNow = value ? tools.nightTemperature() : 6500
            } else if (row.key === "rate" && activeOutput !== "") {
                tools.setRefreshRate(activeOutput, parseInt(value))
            }
        } else if (row.src === "dock") {
            if (row.key === "dockEnabled")
                store.dockDisabled = !value
            else
                store.widgetsHidden = value
        }
    }

    function infoText(row) {
        if (row.value !== undefined)
            return row.value
        if (row.srcInfo === "update") {
            if (update.state === "available")
                return update.behind + " update" + (update.behind === 1 ? "" : "s") + " available"
            return update.state === "current" ? "Up to date" : "Not checked yet"
        }
        if (row.srcInfo === "backup") {
            const manual = manualBackups()
            return manual.length > 0 ? manual[0].name + "  " + manual[0].when + "  (" + manual.length + " kept)" : "None yet"
        }
        if (row.srcInfo === "autobackup") {
            const auto = autoBackup()
            return auto ? auto.when : "None yet (made on the next update)"
        }
        const sys = mrxIpc ? mrxIpc.system || ({}) : ({})
        if (row.srcInfo === "volume")
            return sys.volume_percent !== undefined && sys.volume_percent !== null ? Math.round(sys.volume_percent) + "%" : "-"
        if (row.srcInfo === "muted")
            return sys.muted ? "Yes" : "No"
        if (row.srcInfo === "wifi")
            return sys.wifi_enabled ? "On" : "Off"
        if (row.srcInfo === "bluetooth")
            return sys.bluetooth_enabled ? "On" : "Off"
        if (row.srcInfo === "notes")
            return store ? String(store.notes.length) : "-"
        if (row.srcInfo === "apps")
            return store ? String(store.apps.length) : "-"
        const value = machine[row.srcInfo]
        return value === undefined || value === "" ? "-" : String(value)
    }

    function manualBackups() {
        return !tools ? [] : tools.backups.filter(b => String(b.name).indexOf("backup-") === 0)
    }
    function autoBackup() {
        return !tools ? null : (tools.backups.find(b => b.name === "auto-update") || null)
    }
    function act(name, confirm) {
        if (confirm && confirming !== name) {
            confirming = name
            confirmTimer.restart()
            return
        }
        confirming = ""
        confirmTimer.stop()
        if (name === "check") tools.checkUpdates()
        else if (name === "apply") tools.applyUpdate()
        else if (name === "backup") { tools.backupSettings(); tools.refreshBackups() }
        else if (name.indexOf("popup:") === 0 && popupController) popupController.showRequested(name.substring(6), monitorName)
        else if (name === "restore" && manualBackups().length > 0) tools.restoreBackup(manualBackups()[0].name)
        else if (name === "restore-auto" && autoBackup()) tools.restoreBackup("auto-update")
    }

    Component.onCompleted: Qt.callLater(function() {
        if (!root.tools)
            return
        root.tools.refreshMachine()
        root.tools.refreshUpdateInfo()
        root.tools.refreshBackups()
        root.reloadDisplay()
    })

    // Sidebar
    Rectangle {
        id: sidebar
        x: 0
        y: 0
        width: 275
        height: parent.height
        color: DsTheme.surface2
        radius: DsTheme.radiusCard

        Rectangle { // squares off the corners that touch the content
            anchors.right: parent.right
            width: parent.radius
            height: parent.height
            color: parent.color
        }

        Text {
            x: 22
            y: 22
            text: "M R X"
            color: DsTheme.inkFaint
            font.family: DsTheme.monoFamily
            font.pixelSize: 9
            font.letterSpacing: 3
        }
        DsDotText {
            x: 22
            y: 40
            pitch: 3
            text: "SETTINGS"
        }

        Rectangle {
            x: 14
            y: 92
            width: parent.width - 28
            height: 36
            radius: 17
            color: DsTheme.surface
            border.width: 1
            border.color: search.activeFocus ? DsTheme.ink : DsTheme.outline

            TextInput {
                id: search
                objectName: "mrxSettingsSearch"
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                verticalAlignment: TextInput.AlignVCenter
                color: DsTheme.ink
                font.family: DsTheme.sansFamily
                font.pixelSize: DsTheme.textBody
                clip: true
                onTextChanged: root.query = text
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                x: 14
                visible: search.text === "" && !search.activeFocus
                text: "Search settings"
                color: DsTheme.inkFaint
                font.family: DsTheme.sansFamily
                font.pixelSize: DsTheme.textBody
            }
        }

        Column {
            x: 10
            y: 136
            width: parent.width - 20
            spacing: 2

            Repeater {
                model: root.pages
                delegate: Item {
                    id: entry
                    required property var modelData
                    readonly property bool active: root.query === "" && root.current === modelData.id
                    readonly property int groupH: modelData.group !== "" ? 28 : 0
                    width: parent.width
                    height: 36 + groupH

                    Text {
                        visible: entry.groupH > 0
                        x: 12
                        y: 10
                        text: entry.modelData.group.split("").join(" ")
                        color: DsTheme.inkFaint
                        font.family: DsTheme.monoFamily
                        font.pixelSize: 9
                        font.letterSpacing: 1
                    }
                    Rectangle {
                        y: entry.groupH
                        width: parent.width
                        height: 36
                        radius: 14
                        color: entry.active ? DsTheme.ink : (hover.containsMouse ? DsTheme.surface3 : "transparent")
                        Behavior on color { ColorAnimation { duration: DsTheme.motionFast } }
                        DsIcon {
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            size: 15
                            name: entry.modelData.icon
                            color: entry.active ? DsTheme.surface : DsTheme.inkDim
                        }
                        Text {
                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.modelData.title
                            color: entry.active ? DsTheme.surface : DsTheme.ink
                            font.family: DsTheme.sansFamily
                            font.pixelSize: DsTheme.textBody
                        }
                        MouseArea {
                            id: hover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                search.text = ""
                                root.current = entry.modelData.id
                                if (entry.modelData.id === "screen")
                                    root.reloadDisplay()
                            }
                        }
                    }
                }
            }
        }
    }

    // Close
    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 22
        width: 34
        height: 34
        radius: 17
        color: closeArea.containsMouse ? DsTheme.surface3 : DsTheme.surface2
        Text {
            anchors.centerIn: parent
            text: "×"
            color: DsTheme.ink
            font.pixelSize: DsTheme.textBig
        }
        MouseArea {
            id: closeArea
            anchors.fill: parent
            hoverEnabled: true
            onClicked: if (root.popupController) root.popupController.closePopup()
        }
    }

    // Content
    DsDotText {
        id: heading
        x: sidebar.width + 32
        y: 26
        pitch: 3.4
        text: root.query !== "" ? "RESULTS" : root.currentPage.title.toUpperCase()
    }
    Text {
        x: sidebar.width + 32
        y: 62
        text: root.query !== "" ? "Settings that match your search" : root.currentPage.desc
        color: DsTheme.inkDim
        font.family: DsTheme.sansFamily
        font.pixelSize: DsTheme.textSmall
    }

    Flickable {
        id: scroller
        visible: !root.embedded
        x: sidebar.width + 32
        y: 96
        width: parent.width - x - 32
        height: parent.height - y - 16
        contentHeight: list.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Rectangle { // scroll indicator
            visible: scroller.contentHeight > scroller.height
            x: scroller.width - 4
            y: scroller.visibleArea.yPosition * scroller.height
            width: 3
            height: scroller.visibleArea.heightRatio * scroller.height
            radius: 2
            color: DsTheme.inkFaint
        }

        Column {
            id: list
            width: scroller.width - 12
            spacing: 6

            Rectangle {
                visible: root.current === "system" && root.query === ""
                width: list.width
                height: 130
                radius: DsTheme.px(16)
                color: DsTheme.surface2
                clip: true
                Text {
                    x: 20
                    y: 16
                    text: "T H I S   M A C H I N E"
                    color: DsTheme.inkFaint
                    font.family: DsTheme.monoFamily
                    font.pixelSize: 9
                }
                DsDotText {
                    x: 20
                    y: 36
                    pitch: 3.6
                    text: String(root.machine.os || "LINUX").toUpperCase().substring(0, 22)
                }
                Row {
                    x: 20
                    y: 86
                    spacing: 36
                    Repeater {
                        model: [{ k: "KERNEL", v: root.machine.kernel }, { k: "HOST", v: root.machine.host }, { k: "UP", v: root.machine.uptime }]
                        delegate: Column {
                            id: fact
                            required property var modelData
                            spacing: 3
                            Text { text: fact.modelData.k; color: DsTheme.inkFaint; font.family: DsTheme.monoFamily; font.pixelSize: 9; font.letterSpacing: 2 }
                            Text { text: fact.modelData.v || "-"; color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall }
                        }
                    }
                }
            }
            Text {
                visible: root.visibleRows.length === 0
                text: "Nothing matches."
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textBody
            }

            Repeater {
                model: root.visibleRows
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    readonly property var value: root.read(modelData)
                    readonly property string kind: modelData.kind
                    readonly property bool isHeader: kind === "header"
                    readonly property string desc: modelData.note || root.descs[modelData.title] || ""
                    width: list.width
                    height: isHeader ? 34 : 66
                    radius: DsTheme.px(16)
                    color: isHeader ? "transparent" : DsTheme.surface2

                    Rectangle {
                        visible: row.isHeader
                        x: 2
                        y: parent.height - 14
                        width: 5
                        height: 5
                        radius: 3
                        color: DsTheme.accent
                    }
                    Text {
                        visible: row.isHeader
                        x: 16
                        y: parent.height - 19
                        text: row.modelData.title.split("").join(" ")
                        color: DsTheme.inkDim
                        font.family: DsTheme.monoFamily
                        font.pixelSize: 10
                        font.letterSpacing: 1
                    }
                    Rectangle {
                        visible: !row.isHeader
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36
                        height: 36
                        radius: 18
                        color: DsTheme.surface3
                        DsIcon {
                            anchors.centerIn: parent
                            size: 16
                            name: (root.pages.find(p => p.id === row.modelData.page) || root.currentPage).icon
                            color: DsTheme.inkDim
                        }
                    }

                    Column {
                        visible: !row.isHeader
                        anchors.verticalCenter: parent.verticalCenter
                        x: 66
                        width: parent.width - 82 - (row.kind === "choice" ? choiceRow.width + 10
                                                    : row.kind === "stepper" ? 150 : 140)
                        spacing: 3
                        Text {
                            width: parent.width
                            text: row.modelData.title
                            color: DsTheme.ink
                            font.family: DsTheme.sansFamily
                            font.pixelSize: DsTheme.textBody
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: row.desc !== ""
                            width: parent.width
                            text: row.desc
                            color: DsTheme.inkDim
                            font.pixelSize: DsTheme.textSmall
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }

                    DsToggle {
                        visible: row.kind === "toggle"
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        label: row.modelData.title
                        checked: row.value === true
                        enabled: row.modelData.src !== "set" || root.mrxIpc.connected
                        onToggled: function(requested) { root.write(row.modelData, requested) }
                    }

                    Row {
                        id: choiceRow
                        visible: row.kind === "choice"
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        Repeater {
                            model: row.modelData.options || []
                            delegate: DsChip {
                                required property string modelData
                                width: Math.max(74, modelData.length * 8 + 24)
                                height: 28
                                label: modelData.toUpperCase()
                                selected: row.value === modelData
                                enabled: root.mrxIpc.connected
                                onClicked: root.write(row.modelData, modelData)
                            }
                        }
                    }

                    Row {
                        visible: row.kind === "stepper"
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        DsChip {
                            width: 34
                            height: 28
                            label: "-"
                            enabled: row.modelData.src !== "set" || root.mrxIpc.connected
                            onClicked: root.write(row.modelData,
                                Math.max(row.modelData.from, row.value - row.modelData.step))
                        }
                        Text {
                            width: 68
                            height: 28
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: row.value + row.modelData.unit
                            color: DsTheme.ink
                            font.family: DsTheme.monoFamily
                            font.pixelSize: DsTheme.textSmall
                        }
                        DsChip {
                            width: 34
                            height: 28
                            label: "+"
                            enabled: row.modelData.src !== "set" || root.mrxIpc.connected
                            onClicked: root.write(row.modelData,
                                Math.min(row.modelData.to, row.value + row.modelData.step))
                        }
                    }

                    Text {
                        visible: row.kind === "info"
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, parent.width * 0.6)
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideLeft
                        text: row.kind === "info" ? root.infoText(row.modelData) : ""
                        color: DsTheme.inkDim
                        font.family: DsTheme.monoFamily
                        font.pixelSize: DsTheme.textSmall
                    }

                    DsChip {
                        visible: row.kind === "action"
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 96
                        height: 28
                        label: root.confirming === row.modelData.act ? "CONFIRM?" : (row.modelData.label || "")
                        selected: root.confirming === row.modelData.act
                        onClicked: root.act(row.modelData.act, row.modelData.confirm === true)
                    }
                }
            }
        }
    }

    Item {
        visible: root.embedded
        x: sidebar.width + 32
        y: 96
        width: parent.width - x - 32
        height: parent.height - y - 16
        clip: true

        Loader {
            anchors.fill: parent
            active: root.embedded
            sourceComponent: root.current === "processes" ? processesPage : gamePage
        }
        Component {
            id: processesPage
            DsProcesses { tools: root.tools }
        }
        Component {
            id: gamePage
            DsGame { mrxIpc: root.mrxIpc; store: root.store }
        }
    }
}
