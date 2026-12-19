pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// The settings app: a page list on the left, a search box, and rows that write
// real settings. WM settings go through the WM (which validates and saves them);
// shell preferences live in the essential store.
Item {
    id: root
    readonly property bool awake: visible && Window.window !== null && Window.window.visible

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
    // Values of rows backed by MRX helper scripts, read when their page opens.
    property var helperVals: ({})
    property var startupList: []
    property var sinkList: []
    function loadHelpers() {
        if (!tools)
            return
        // Each answer arrives through applyHelperText(), so opening a page never waits for a helper.
        for (const r of rows.concat(extraRows)) {
            if (r.src === "helper" && r.page === current && r.getArgs)
                tools.helperTextAsync("helper:" + r.key, r.helper, r.getArgs)
        }
        if (current === "system")
            tools.helperTextAsync("startup-list", "mrx-startup", ["list"])
        if (current === "sound")
            tools.helperTextAsync("sound-sinks", "mrx-sound", ["sinks"])
    }
    function applyHelperText(tag, text) {
        if (tag.startsWith("helper:")) {
            const next = Object.assign({}, helperVals)
            next[tag.substring(7)] = text
            helperVals = next
        } else if (tag === "startup-list") {
            startupList = text.split("\n").filter(x => x !== "")
        } else if (tag === "sound-sinks") {
            sinkList = text.split("\n").filter(x => x !== "")
        } else if (tag === "shortcuts-apps") {
            customList = text.split("\n").filter(l => l.indexOf("|") > 0)
                .map(l => ({ combo: l.substring(0, l.indexOf("|")), cmd: l.substring(l.indexOf("|") + 1) }))
        } else if (tag === "shortcuts-all") {
            const map = {}
            for (const line of text.split("\n")) {
                const i = line.indexOf("=")
                if (i > 0) map[line.substring(0, i)] = line.substring(i + 1)
            }
            shortcutMap = map
        } else if (tag === "wifi-list") {
            if (text !== wifiRaw) {
                wifiRaw = text
                wifiList = text.split("\n").filter(l => l !== "").map(l => {
                    const f = l.split("|")
                    return { page: "network", kind: "wifi", section: "WI-FI NETWORKS", title: f[0],
                             ssid: f[0], signal: Number(f[1]) || 0, security: f[2] || "open",
                             active: f[3] === "1", saved: f[4] === "1" }
                })
            }
        } else if (tag === "wifi-status") {
            wifiStatus = text.trim()
        } else if (tag === "net-info") {
            const info = {}
            text.split("\n").forEach(l => {
                const i = l.indexOf("|")
                if (i > 0) info[l.substring(0, i)] = l.substring(i + 1)
            })
            netInfo = info
        } else if (tag === "bt-list") {
            if (text !== btRaw) {
                btRaw = text
                btList = text.split("\n").filter(l => l !== "").map(l => {
                    const f = l.split("|")
                    return { page: "network", kind: "bt", section: "BLUETOOTH", title: f[1] || f[0],
                             mac: f[0], connected: f[2] === "1", paired: f[3] === "1",
                             note: f[2] === "1" ? "Connected" : f[3] === "1" ? "Paired, not connected" : "Not paired - " + f[0] }
                })
            }
        } else if (tag === "phone-state") {
            try { phoneInfo = JSON.parse(text || "{}") } catch (e) { phoneInfo = ({}) }
        } else if (tag === "upd-progress") {
            try { upd = JSON.parse(text || "{}") } catch (e) { }
            if (upd.state === "running" || upd.state === "failed")
                tools.helperTextAsync("upd-log", "mrx-update", ["log", "5"])
            else
                updLog = ""
            if (upd.state === "done" || upd.state === "failed") tools.refreshUpdateInfo()
        } else if (tag === "upd-log") {
            updLog = text
        }
    }
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onHelperTextReady(tag, text) { root.applyHelperText(tag, text) }
        function onBrightnessReady(level) { root.brightnessNow = level }
        function onRefreshRatesReady(output, list) {
            if (output === root.activeOutput)
                root.ratesNow = list
        }
    }
    onCurrentChanged: {
        netView = "main"
        loadHelpers()
        if (current === "input" && tools) loadShortcuts()
        if (current === "network" && tools) { tools.helper("mrx-network", ["rescan"]); refreshNet() }
    }
    // A key combination drawn as separate key caps, always right-aligned.
    component KeyCaps: Row {
        id: caps
        property string combo: ""
        property bool active: false
        spacing: 5
        Repeater {
            model: caps.active ? ["PRESS THE KEY"] : String(caps.combo).split("+").filter(x => x !== "")
            delegate: Rectangle {
                required property string modelData
                height: 26
                width: capText.implicitWidth + 18
                radius: 8
                color: caps.active ? DsTheme.accent : DsTheme.surface3
                border.width: 1
                border.color: caps.active ? DsTheme.accent : DsTheme.outline
                Text {
                    id: capText
                    anchors.centerIn: parent
                    text: modelData
                    color: caps.active ? DsTheme.accentInk : DsTheme.ink
                    font.family: DsTheme.monoFamily
                    font.pixelSize: DsTheme.textSmall
                }
            }
        }
    }

    // ---- Shortcuts -------------------------------------------------------------------------
    property var shortcutMap: ({})
    property string capturingId: ""
    property var capMods: []
    property string shortcutNote: ""
    function comboOf(row) { return shortcutMap[row.id] || row.dflt || "" }
    function pretty(combo) { return String(combo).split("+").join("  +  ") }
    function keyName(k) {
        if (k >= Qt.Key_A && k <= Qt.Key_Z) return String.fromCharCode(k)
        if (k >= Qt.Key_0 && k <= Qt.Key_9) return String.fromCharCode(k)
        if (k >= Qt.Key_F1 && k <= Qt.Key_F12) return "F" + (k - Qt.Key_F1 + 1)
        const names = {}
        names[Qt.Key_Return] = "Return"; names[Qt.Key_Enter] = "Return"; names[Qt.Key_Space] = "Space"
        names[Qt.Key_Tab] = "Tab"; names[Qt.Key_Left] = "Left"; names[Qt.Key_Right] = "Right"
        names[Qt.Key_Up] = "Up"; names[Qt.Key_Down] = "Down"; names[Qt.Key_Print] = "Print"
        names[Qt.Key_Slash] = "/"
        return names[k] || ""
    }
    function normalCombo(c) { return String(c).split("+").map(x => x.toLowerCase()).sort().join("+") }
    function captureKey(row, event) {
        if (event.key === Qt.Key_Escape) { capturingId = ""; return }
        const name = keyName(event.key)
        if (name === "") return
        const mods = capMods.slice()
        if ((event.modifiers & Qt.ControlModifier) && mods.indexOf("Ctrl") < 0) mods.push("Ctrl")
        if ((event.modifiers & Qt.AltModifier) && mods.indexOf("Alt") < 0) mods.push("Alt")
        if ((event.modifiers & Qt.ShiftModifier) && mods.indexOf("Shift") < 0) mods.push("Shift")
        if ((event.modifiers & Qt.MetaModifier) && mods.indexOf("Super") < 0) mods.push("Super")
        const order = ["Super", "Ctrl", "Alt", "Shift"]
        const combo = order.filter(m => mods.indexOf(m) >= 0).concat([name]).join("+")
        if (mods.length === 0 && !/^F\d+$/.test(name) && name !== "Print") {
            shortcutNote = "Choose at least one modifier (Super, Ctrl, Alt) so typing keeps working"
            return
        }
        const clash = rows.find(r => r.kind === "shortcut" && r.id !== row.id
                                     && normalCombo(comboOf(r)) === normalCombo(combo))
                   || customList.map(c => ({ title: c.cmd, combo: c.combo })).find(c => normalCombo(c.combo) === normalCombo(combo))
        if (clash) { shortcutNote = combo + " is already used by " + clash.title; return }
        if (row.id === "__new") { newCombo = combo; capturingId = ""; shortcutNote = ""; return }
        const next = Object.assign({}, shortcutMap)
        next[row.id] = combo
        shortcutMap = next
        tools.helper("mrx-shortcuts", ["set", row.id, combo])
        shortcutNote = row.title + " is now " + combo
        capturingId = ""
    }
    function resetShortcut(row) {
        const next = Object.assign({}, shortcutMap)
        delete next[row.id]
        shortcutMap = next
        tools.helper("mrx-shortcuts", ["reset", row.id])
        shortcutNote = row.title + " is back to " + row.dflt
    }
    property var customList: []
    property string newCmd: ""
    property string newCombo: ""
    readonly property var customRows: {
        const out = [{ page: "input", kind: "addkey", id: "__new", title: "Add a shortcut", section: "YOUR OWN SHORTCUTS",
                       note: "Open any app or run any command with your own keys." }]
        for (const c of customList)
            out.push({ page: "input", kind: "custom", id: "custom:" + c.combo, title: c.cmd, combo: c.combo, section: "YOUR OWN SHORTCUTS" })
        return out
    }
    function addCustom() {
        const cmd = newCmd.trim()
        if (cmd === "" || newCombo === "") { shortcutNote = "Type a command and set its keys first"; return }
        tools.helper("mrx-shortcuts", ["add", newCombo, cmd])
        customList = customList.filter(c => c.combo !== newCombo).concat([{ combo: newCombo, cmd: cmd }])
        newCmd = ""; newCombo = ""; shortcutNote = "Added"
    }
    function removeCustom(combo) {
        tools.helper("mrx-shortcuts", ["remove", combo])
        customList = customList.filter(c => c.combo !== combo)
    }
    function loadShortcuts() {
        tools.helperTextAsync("shortcuts-apps", "mrx-shortcuts", ["apps"])
        tools.helperTextAsync("shortcuts-all", "mrx-shortcuts", ["all"])
    }

    // ---- Wi-Fi -----------------------------------------------------------------------------
    property string wifiRaw: ""
    property var wifiList: []
    property string wifiStatus: ""
    property string pwFor: ""
    property string pwText: ""
    function refreshWifi() {
        if (!tools) return
        tools.helperTextAsync("wifi-list", "mrx-network", ["list"])
        tools.helperTextAsync("wifi-status", "mrx-network", ["status"])
    }
    // ---- Network details, Bluetooth and the phone ----
    property var netInfo: ({})
    property var btList: []
    property var phoneInfo: ({})
    property string btRaw: ""
    function refreshNet() {
        if (!tools) return
        tools.helperTextAsync("net-info", "mrx-network", ["info"])
        tools.helperTextAsync("bt-list", "mrx-bluetooth", ["list"])
        tools.helper("mrx-phone", ["refresh"])
        tools.helperTextAsync("phone-state", "mrx-phone", ["state"])
    }
    function bars(sig) { return "▂▄▆█".substring(0, sig >= 75 ? 4 : sig >= 50 ? 3 : sig >= 25 ? 2 : 1) }
    function joinWifi(w) {
        if (w.security !== "open" && !w.saved && pwFor !== w.ssid) { pwFor = w.ssid; pwText = ""; return }
        const args = ["connect", w.ssid]
        if (pwFor === w.ssid && pwText !== "") args.push(pwText)
        tools.helper("mrx-network", args)
        wifiStatus = "Connecting to " + w.ssid + "..."
        pwFor = ""; pwText = ""
    }
    Timer {
        interval: 4000
        repeat: true
        running: root.current === "network" && root.awake
        triggeredOnStart: true
        onTriggered: { root.refreshWifi(); if (!root.netBusy) root.refreshNet() }
    }
    property bool netBusy: false
    Timer {
        interval: 12000
        repeat: true
        running: root.current === "network" && root.awake
        onTriggered: root.tools.helper("mrx-network", ["rescan"])
    }
    property string netView: "main"
    readonly property var wifiHead: [
        { page: "network", kind: "action", title: "Scan for networks", label: "RESCAN", act: "wifi-rescan", section: "WI-FI NETWORKS" }
    ]

    // ---- Updater ---------------------------------------------------------------------------
    property var upd: ({ state: "idle", percent: 0, message: "" })
    property string updLog: ""
    function pollUpdate() {
        if (!tools) return
        tools.helperTextAsync("upd-progress", "mrx-update", ["progress"])
    }
    Timer {
        interval: 1000
        repeat: true
        running: root.current === "system" && root.awake
        triggeredOnStart: true
        onTriggered: root.pollUpdate()
    }

    function reloadDisplay() {
        if (!tools)
            return
        tools.loadBrightness()
        kelvinNow = tools.nightTemperature()
        if (activeOutput !== "")
            tools.loadRefreshRates(activeOutput)
        else
            ratesNow = []
    }
    Timer { id: confirmTimer; interval: 5000; onTriggered: root.confirming = "" }
    Connections {
        target: root.tools
        ignoreUnknownSignals: true
        function onDisplayChanged() { displayRefresh.restart() }
    }
    Timer { id: displayRefresh; interval: 900; onTriggered: root.reloadDisplay() }
    readonly property var sinkRow: ({
        page: "sound", kind: "choice", title: "Output device", src: "tool", key: "output", section: "OUTPUT",
        options: root.sinkList.map(n => String(n).replace(/\*$/, "")) })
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
        { id: "input", title: "Input", group: "DEVICES", icon: "keyboard", desc: "Keyboard, mouse, touchpad and shortcuts" },
        { id: "sound", title: "Sound", group: "", icon: "speaker", desc: "Output, input and volume" },
        { id: "network", title: "Network", group: "", icon: "wifi", desc: "Wi-Fi, Bluetooth and your phone" },
        { id: "essential", title: "Essential", group: "MRX", icon: "glyph", desc: "Essential Space and its apps" },
        { id: "game", title: "Game", group: "", icon: "bolt", desc: "Fewer effects while you play" },
        { id: "hub", title: "Hub", group: "", icon: "chart", desc: "Power, temperatures and load" },
        { id: "processes", title: "Processes", group: "SYSTEM", icon: "chart", desc: "What is running" },
        { id: "system", title: "System", group: "", icon: "gear", desc: "Startup, updates and backups" }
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
        "Accent colour": "Highlights, active window border and buttons",
        "Interface size": "Scales the bar, panels and this app",
        "Mouse speed": "Pointer speed of external mice",
        "Touchpad speed": "Pointer speed of the touchpad",
        "Ignore touchpad while typing": "Stops palm touches while you type",
        "Wait after login": "Seconds before the startup apps open, so the desktop is ready first",
        "Power profile": "Needs power-profiles-daemon",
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
        { page: "bar", kind: "toggle", title: "GPU", src: "pref", key: "bar_gpu", dflt: true },
        { page: "bar", kind: "toggle", title: "Storage (SSD)", src: "pref", key: "bar_disk", dflt: true },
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

        { page: "input", section: "SHORTCUTS", kind: "action", title: "Reset all shortcuts", label: "RESET", act: "reset-shortcuts", confirm: true,
          note: "Pick a row's key, choose modifiers, then press the key. Changes apply at once." },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "App launcher", id: "launcher", dflt: "Super+Space" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Terminal", id: "terminal", dflt: "Super+Return" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Firefox", id: "run:firefox", dflt: "Super+W" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Chromium", id: "run:chromium", dflt: "Super+O" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Files", id: "run:thunar", dflt: "Super+E" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "VS Code", id: "run:code", dflt: "Super+C" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Kate", id: "run:kate", dflt: "Super+K" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Spotify (web)", id: "run:spotify", dflt: "Super+M" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "ChatGPT window", id: "run:mrx-chatgpt", dflt: "Super+G" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "System monitor (btop)", id: "run:btop", dflt: "Super+B" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Control centre", id: "shell:control", dflt: "Super+N" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "MRX Connect", id: "run:mrx-phone", dflt: "Super+D" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Displays", id: "shell:displays", dflt: "Super+P" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Close window", id: "close", dflt: "Super+Q" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Lock", id: "lock", dflt: "Super+L" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Settings", id: "shell:settings", dflt: "Super+I" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Clipboard", id: "shell:clipboard", dflt: "Super+V" },
        { page: "input", section: "SHORTCUTS", kind: "info", title: "Workspace 1-9", value: "Super + 1-9" },
        { page: "input", section: "SHORTCUTS", kind: "info", title: "Move window to workspace", value: "Super + Ctrl + Shift + Arrow" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Floating toggle", id: "float", dflt: "Super+Shift+Space" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Wallpaper picker", id: "shell:wallpaper", dflt: "Super+/" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Cycle layout", id: "layout", dflt: "Super+Alt+Space" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Screenshot (full screen)", id: "screenshot", dflt: "Print" },
        { page: "input", section: "SHORTCUTS", kind: "shortcut", title: "Screenshot (region)", id: "screenshot-region", dflt: "Super+Shift+S" },
        { page: "input", section: "SHORTCUTS", kind: "info", title: "Volume", value: "Fn + Left/Right  or  Super + Alt + Left/Right" },
        { page: "input", section: "SHORTCUTS", kind: "info", title: "Brightness", value: "Fn + Up/Down  or  Super + Alt + Up/Down" },

        { page: "appearance", kind: "choice", title: "Accent colour", src: "accent",
          options: ["red", "white", "orange", "yellow", "green", "teal", "purple", "pink"],
          map: { red: "#d71921", white: "#f2f2f2", orange: "#f26b1d", yellow: "#d6a84b", green: "#3fae6a",
                 teal: "#2aa6a0", purple: "#9b5de5", pink: "#e0568f" } },
        { page: "appearance", kind: "choice", title: "Interface size", src: "scale",
          options: ["compact", "normal", "comfortable", "large"],
          map: { compact: 85, normal: 100, comfortable: 110, large: 120 } },

        { page: "input", kind: "stepper", title: "Mouse speed", src: "helper", helper: "mrx-input", key: "mouse_speed",
          getArgs: ["get", "mouse_speed", "0"], setArgs: ["set", "mouse_speed"], from: -100, to: 100, step: 10, scale: 100, unit: "%", dflt: 0 },
        { page: "input", kind: "choice", title: "Mouse acceleration", src: "helper", helper: "mrx-input", key: "mouse_accel",
          getArgs: ["get", "mouse_accel", "adaptive"], setArgs: ["set", "mouse_accel"], options: ["adaptive", "flat"], dflt: "adaptive" },
        { page: "input", kind: "toggle", title: "Mouse natural scrolling", src: "helper", helper: "mrx-input", key: "mouse_natural",
          getArgs: ["get", "mouse_natural", "0"], setArgs: ["set", "mouse_natural"], dflt: false },
        { page: "input", kind: "stepper", title: "Touchpad speed", src: "helper", helper: "mrx-input", key: "pad_speed",
          getArgs: ["get", "pad_speed", "0"], setArgs: ["set", "pad_speed"], from: -100, to: 100, step: 10, scale: 100, unit: "%", dflt: 0 },
        { page: "input", kind: "toggle", title: "Touchpad natural scrolling", src: "helper", helper: "mrx-input", key: "pad_natural",
          getArgs: ["get", "pad_natural", "1"], setArgs: ["set", "pad_natural"], dflt: true },
        { page: "input", kind: "toggle", title: "Tap to click", src: "helper", helper: "mrx-input", key: "pad_tap",
          getArgs: ["get", "pad_tap", "1"], setArgs: ["set", "pad_tap"], dflt: true },
        { page: "input", kind: "toggle", title: "Ignore touchpad while typing", src: "helper", helper: "mrx-input", key: "pad_typing",
          getArgs: ["get", "pad_typing", "1"], setArgs: ["set", "pad_typing"], dflt: true },

        { page: "sound", kind: "stepper", title: "Output level", src: "helper", helper: "mrx-sound", key: "volume",
          getArgs: ["volume"], setArgs: ["volume"], from: 0, to: 100, step: 5, scale: 1, unit: "%", dflt: 50, section: "OUTPUT" },
        { page: "sound", kind: "action", title: "Mute output", label: "TOGGLE", act: "helper:mrx-sound:mute", section: "OUTPUT" },
        { page: "sound", kind: "stepper", title: "Microphone level", src: "helper", helper: "mrx-sound", key: "mic",
          getArgs: ["mic"], setArgs: ["mic"], from: 0, to: 100, step: 5, scale: 1, unit: "%", dflt: 50, section: "INPUT" },
        { page: "sound", kind: "action", title: "Mute microphone", label: "TOGGLE", act: "helper:mrx-sound:micmute", section: "INPUT" },

        { page: "network", kind: "toggle", title: "Wi-Fi", src: "helper", helper: "mrx-network", key: "wifi_radio",
          getArgs: ["get", "wifi", "1"], setArgs: ["set", "wifi"], dflt: true, section: "CONNECTION" },
        { page: "network", kind: "toggle", title: "Airplane mode", src: "helper", helper: "mrx-network", key: "airplane",
          getArgs: ["get", "airplane", "0"], setArgs: ["set", "airplane"], dflt: false, section: "CONNECTION" },
        { page: "network", kind: "info", title: "Connected to", srcInfo: "ssid", section: "CONNECTION" },
        { page: "network", kind: "action", title: "Advanced settings", label: "OPEN", act: "netview:advanced", section: "CONNECTION",
          note: "Addresses, DNS servers and connection details." },

        { page: "network", kind: "info", title: "Your phone", srcInfo: "phone", section: "MRX CONNECT" },
        { page: "network", kind: "action", title: "Open MRX Connect", label: "OPEN", act: "helper:mrx-phone:open", section: "MRX CONNECT" },

        { page: "network", adv: true, kind: "info", title: "IP address", srcInfo: "ni:ip", section: "DETAILS" },
        { page: "network", adv: true, kind: "info", title: "Gateway", srcInfo: "ni:gateway", section: "DETAILS" },
        { page: "network", adv: true, kind: "info", title: "Hardware address", srcInfo: "ni:mac", section: "DETAILS" },
        { page: "network", adv: true, kind: "info", title: "Link speed", srcInfo: "ni:rate", section: "DETAILS" },
        { page: "network", adv: true, kind: "info", title: "VPN", srcInfo: "ni:vpn", section: "DETAILS" },
        { page: "network", adv: true, kind: "info", title: "DNS in use", srcInfo: "ni:dns", section: "DNS" },
        { page: "network", adv: true, kind: "choice", title: "DNS provider", src: "helper", helper: "mrx-network", key: "dns",
          getArgs: ["dns", "get"], setArgs: ["dns", "set"], options: ["automatic", "cloudflare", "google", "quad9"], dflt: "automatic", section: "DNS" },
        { page: "network", adv: true, kind: "action", title: "Renew connection", label: "RENEW", act: "helper:mrx-network:renew", section: "DETAILS",
          note: "Reconnects and asks the router for a fresh address." },

        { page: "hub", kind: "choice", title: "Power profile", src: "profile", options: ["power-saver", "balanced", "performance"], section: "POWER" },
        { page: "hub", kind: "info", title: "Battery", srcInfo: "battery", section: "POWER" },
        { page: "hub", kind: "info", title: "Processor load", srcInfo: "m:cpu:%", section: "LOAD" },
        { page: "hub", kind: "info", title: "Memory", srcInfo: "m:ram:%", section: "LOAD" },
        { page: "hub", kind: "info", title: "Graphics load", srcInfo: "m:gpu:%", section: "LOAD" },
        { page: "hub", kind: "info", title: "Video memory", srcInfo: "m:vram:%", section: "LOAD" },
        { page: "hub", kind: "info", title: "Disk used", srcInfo: "m:disk:%", section: "LOAD" },
        { page: "hub", kind: "info", title: "Processor temperature", srcInfo: "m:cpuTemp:\u00b0C", section: "TEMPERATURE" },
        { page: "hub", kind: "info", title: "Graphics temperature", srcInfo: "m:gpuTemp:\u00b0C", section: "TEMPERATURE" },
        { page: "hub", kind: "info", title: "Download", srcInfo: "net:down", section: "NETWORK" },
        { page: "hub", kind: "info", title: "Upload", srcInfo: "net:up", section: "NETWORK" },

        { page: "system", kind: "stepper", title: "Wait after login", src: "helper", helper: "mrx-startup", key: "delay",
          getArgs: ["delay"], setArgs: ["delay"], from: 0, to: 30, step: 1, scale: 1, unit: " s", dflt: 3, section: "STARTUP APPS" },
        { page: "system", kind: "toggle", title: "Firefox", src: "startup", key: "firefox.desktop", dflt: false, section: "STARTUP APPS" },
        { page: "system", kind: "toggle", title: "Kate", src: "startup", key: "org.kde.kate.desktop", dflt: false, section: "STARTUP APPS" },
        { page: "system", kind: "toggle", title: "VS Code", src: "startup", key: "code.desktop", dflt: false, section: "STARTUP APPS" },
        { page: "system", kind: "toggle", title: "MRX Connect", src: "startup", key: "mrx-connect.desktop", dflt: false, section: "STARTUP APPS" },

        { page: "system", kind: "info", title: "Processor", srcInfo: "cpuModel" },
        { page: "system", kind: "updater", title: "Update MRX", section: "UPDATES" },
        { page: "system", kind: "action", title: "Back up settings", label: "BACK UP", act: "backup", confirm: true },
        { page: "system", kind: "info", title: "Latest manual backup", srcInfo: "backup" },
        { page: "system", kind: "action", title: "Restore latest manual backup", label: "RESTORE", act: "restore", confirm: true },
        { page: "system", kind: "info", title: "Automatic backup", srcInfo: "autobackup" },
        { page: "system", kind: "action", title: "Restore automatic backup", label: "RESTORE", act: "restore-auto", confirm: true }
    ]

    readonly property var visibleRows: {
        const q = query.trim().toLowerCase()
        const all = rows.concat(extraRows, root.ratesNow.length > 1 ? [root.refreshRow] : [],
            root.sinkList.length > 1 ? [root.sinkRow] : [])
        let list = all.filter(r => q === "" ? r.page === current : r.title.toLowerCase().indexOf(q) >= 0)
        if (q === "" && current === "input")
            list = list.concat(customRows)
        if (q === "" && current === "network") {
            if (netView === "advanced") {
                list = [{ page: "network", kind: "action", title: "Back to network", label: "BACK", act: "netview:main", section: "ADVANCED" }]
                    .concat(all.filter(r => r.page === "network" && r.adv))
            } else {
                const main = list.filter(r => !r.adv)
                const conn = main.filter(r => r.section === "CONNECTION")
                const phone = main.filter(r => r.section === "MRX CONNECT")
                const btHead = [{ page: "network", kind: "toggle", title: "Bluetooth", src: "helper", helper: "mrx-bluetooth", key: "bt_power",
                                  getArgs: ["get", "power", "0"], setArgs: ["set", "power"], dflt: false, section: "BLUETOOTH" },
                                { page: "network", kind: "action", title: "Look for devices", label: "SCAN", act: "helper:mrx-bluetooth:scan", section: "BLUETOOTH" }]
                list = conn.concat(wifiHead, wifiList, wifiList.length === 0
                    ? [{ page: "network", kind: "info", title: "No networks found yet", value: "Scanning...", section: "WI-FI NETWORKS" }] : [],
                    btHead, btList, btList.length === 0
                    ? [{ page: "network", kind: "info", title: "No devices yet", value: "Press SCAN to find devices", section: "BLUETOOTH" }] : [],
                    phone)
            }
        }
        // Section headings between the cards, as in the original.
        const out = []
        let last = ""
        for (const r of list) {
            const sec = r.section || sections[r.title] || (pages.find(p => p.id === r.page) || {}).title.toUpperCase()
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
        if (row.src === "accent" || row.src === "scale") {
            const key = row.src === "accent" ? "accent_hex" : "ui_scale"
            const stored = prefs[key] !== undefined ? prefs[key] : (row.src === "accent" ? "#d71921" : 100)
            for (const name of row.options)
                if (String(row.map[name]).toLowerCase() === String(stored).toLowerCase())
                    return name
            return row.options[row.src === "accent" ? 0 : 1]
        }
        if (row.src === "profile")
            return tools && tools.quick.profile ? tools.quick.profile : "balanced"
        if (row.src === "startup")
            return startupList.indexOf(row.key) >= 0
        if (row.src === "helper") {
            const text = helperVals[row.key]
            if (text === undefined || text === "")
                return row.dflt
            if (row.kind === "toggle")
                return text === "1"
            if (row.kind === "stepper")
                return Math.round(Number(text) * row.scale)
            return text
        }
        if (row.src === "tool") {
            if (row.key === "output") {
                const current = sinkList.find(n => String(n).endsWith("*"))
                return current !== undefined ? String(current) : ""
            }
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
            } else if (row.key === "output") {
                tools.helper("mrx-sound", ["default", "sink", String(value)])
                sinkList = sinkList.map(n => String(n).replace(/\*$/, "") === value ? value + "*" : String(n).replace(/\*$/, ""))
            } else if (row.key === "rate" && activeOutput !== "") {
                tools.setRefreshRate(activeOutput, parseInt(value))
            }
        } else if (row.src === "accent") {
            const hex = row.map[value]
            store.setPref("accent_hex", hex)
            mrxIpc.setSetting("appearance.accent", hex)
        } else if (row.src === "scale") {
            store.setPref("ui_scale", row.map[value])
        } else if (row.src === "profile") {
            tools.setPowerProfile(value)
        } else if (row.src === "startup") {
            tools.helper("mrx-startup", [value ? "add" : "remove", row.key])
            const list = startupList.filter(x => x !== row.key)
            startupList = value ? list.concat([row.key]) : list
        } else if (row.src === "helper") {
            const text = row.kind === "toggle" ? (value ? "1" : "0")
                       : row.kind === "stepper" ? String(value / row.scale) : String(value)
            tools.helper(row.helper, row.setArgs.concat([text]))
            const next = Object.assign({}, helperVals)
            next[row.key] = text
            helperVals = next
        } else if (row.src === "dock") {
            if (row.key === "dockEnabled")
                store.dockDisabled = !value
            else
                store.widgetsHidden = value
        }
    }

    function infoText(row) {
        if (row.srcInfo === "wifistatus")
            return wifiStatus !== "" ? wifiStatus : (wifiList.length + " networks in range")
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
        if (row.srcInfo && row.srcInfo.indexOf("m:") === 0) {
            const part = row.srcInfo.split(":")
            const v = tools ? tools.metrics[part[1]] : undefined
            return v === undefined || v < 0 ? "-" : v + (part[2] === "%" ? "%" : part[2])
        }
        if (row.srcInfo === "net:down" || row.srcInfo === "net:up") {
            const bytes = machine[row.srcInfo.substring(4)]
            return bytes === undefined ? "-" : bytes > 1048576 ? (bytes / 1048576).toFixed(1) + " MB/s" : Math.round(bytes / 1024) + " KB/s"
        }
        if (row.srcInfo === "ssid")
            return tools && tools.quick.ssid ? tools.quick.ssid : (netInfo.ethernet ? "Ethernet (" + netInfo.ethernet + ")" : "Not connected")
        if (row.srcInfo && row.srcInfo.indexOf("ni:") === 0) {
            const v = netInfo[row.srcInfo.substring(3)]
            return v === undefined || v === "" ? "-" : (row.srcInfo === "ni:rate" ? v + " Mbit/s" : v)
        }
        if (row.srcInfo === "phone")
            return phoneInfo.name ? phoneInfo.name + (phoneInfo.battery >= 0 ? "  -  " + phoneInfo.battery + "%" + (phoneInfo.charging ? "  charging" : "") : "") : "No phone connected"
        if (row.srcInfo === "btdevices") {
            const list = tools ? tools.bluetoothDevices : []
            return list.length === 0 ? "None" : list.map(d => d.name + (d.battery >= 0 ? " " + d.battery + "%" : "")).join(", ")
        }
        if (row.srcInfo === "battery") {
            const b = mrxIpc && mrxIpc.system ? mrxIpc.system.battery_percent : undefined
            return b === undefined || b === null ? "No battery" : Math.round(b) + "%"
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
        if (name === "netview:advanced") { netView = "advanced"; return }
        if (name === "netview:main") { netView = "main"; return }
        if (confirm && confirming !== name) {
            confirming = name
            confirmTimer.restart()
            return
        }
        confirming = ""
        confirmTimer.stop()
        if (name === "check") tools.checkUpdates()
        else if (name === "apply") { upd = ({ state: "running", percent: 1, message: "Starting" }); tools.applyUpdate() }
        else if (name === "wifi-rescan") { tools.helper("mrx-network", ["rescan"]); wifiStatus = "Scanning..." }
        else if (name === "reset-shortcuts") { tools.helper("mrx-shortcuts", ["reset-all"]); shortcutMap = ({}); shortcutNote = "All shortcuts are back to the defaults" }
        else if (name === "backup") { tools.backupSettings(); tools.refreshBackups() }
        else if (name.indexOf("helper:") === 0) { const p = name.split(":"); tools.helper(p[1], [p[2]]) }
        else if (name.indexOf("popup:") === 0 && popupController) popupController.showRequested(name.substring(6), monitorName)
        else if (name === "restore" && manualBackups().length > 0) tools.restoreBackup(manualBackups()[0].name)
        else if (name === "restore-auto" && autoBackup()) tools.restoreBackup("auto-update")
    }

    function refresh() {
        if (!root.tools)
            return
        root.tools.refreshMachine()
        root.tools.refreshUpdateInfo()
        root.tools.refreshBackups()
        root.reloadDisplay()
        root.loadHelpers()
    }
    Component.onCompleted: Qt.callLater(root.refresh)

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
                    height: isHeader ? 34 : (kind === "updater" ? (root.upd.state === "idle" ? 66 : 118) : 66)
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
                        visible: !row.isHeader && row.kind !== "updater"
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
                        visible: !row.isHeader && row.kind !== "updater"
                        anchors.verticalCenter: parent.verticalCenter
                        x: 66
                        width: parent.width - 82 - (row.kind === "choice" ? choiceRow.width + 10
                                                    : row.kind === "stepper" ? 150
                                                    : row.kind === "wifi" || row.kind === "bt" ? 380
                                                    : row.kind === "shortcut" || row.kind === "custom" ? 470
                                                    : row.kind === "addkey" ? 640 : 140)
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


                    // ---- shortcut row ----
                    Item {
                        id: keyCatcher
                        width: 0
                        height: 0
                        focus: root.capturingId === row.modelData.id
                        Keys.onPressed: event => { if ((row.kind === "shortcut" || row.kind === "addkey") && root.capturingId === row.modelData.id) { root.captureKey(row.modelData, event); event.accepted = true } }
                    }
                    Connections {
                        target: root
                        function onCapturingIdChanged() { if ((row.kind === "shortcut" || row.kind === "addkey") && root.capturingId === row.modelData.id) keyCatcher.forceActiveFocus() }
                    }
                    Row {
                        visible: row.kind === "shortcut" || row.kind === "addkey"
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Rectangle {
                            visible: row.kind === "addkey"
                            width: 250
                            height: 30
                            radius: 15
                            color: DsTheme.surface3
                            border.width: 1
                            border.color: cmdInput.activeFocus ? DsTheme.accent : DsTheme.outline
                            TextInput {
                                id: cmdInput
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                verticalAlignment: TextInput.AlignVCenter
                                color: DsTheme.ink
                                font.pixelSize: DsTheme.textSmall
                                clip: true
                                text: root.newCmd
                                onTextChanged: root.newCmd = text
                                onAccepted: root.addCustom()
                            }
                            Text {
                                visible: cmdInput.text === ""
                                anchors.verticalCenter: parent.verticalCenter
                                x: 14
                                text: "app or command, e.g. firefox"
                                color: DsTheme.inkFaint
                                font.pixelSize: DsTheme.textSmall
                            }
                        }
                        Repeater {
                            model: root.capturingId === row.modelData.id ? ["Super", "Ctrl", "Alt", "Shift"] : []
                            delegate: DsChip {
                                required property string modelData
                                width: 62
                                height: 28
                                label: modelData
                                selected: root.capMods.indexOf(modelData) >= 0
                                onClicked: {
                                    const m = root.capMods.slice()
                                    const i = m.indexOf(modelData)
                                    if (i >= 0) m.splice(i, 1); else m.push(modelData)
                                    root.capMods = m
                                    keyCatcher.forceActiveFocus()
                                }
                            }
                        }
                        DsChip {
                            visible: row.kind === "shortcut" && root.shortcutMap[row.modelData.id] !== undefined
                            width: 66
                            height: 28
                            label: "RESET"
                            onClicked: root.resetShortcut(row.modelData)
                        }
                        // The keys, as key caps; clicking them starts recording a new combination.
                        Item {
                            width: Math.max(caps.width, 40)
                            height: 30
                            KeyCaps {
                                id: caps
                                anchors.verticalCenter: parent.verticalCenter
                                active: root.capturingId === row.modelData.id
                                combo: row.kind === "addkey" ? (root.newCombo !== "" ? root.newCombo : "Set keys") : root.comboOf(row.modelData)
                            }
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.shortcutNote = ""
                                    root.capMods = []
                                    root.capturingId = root.capturingId === row.modelData.id ? "" : row.modelData.id
                                }
                            }
                        }
                        DsChip {
                            visible: row.kind === "addkey"
                            width: 70
                            height: 28
                            label: "ADD"
                            selected: root.newCmd.trim() !== "" && root.newCombo !== ""
                            onClicked: root.addCustom()
                        }
                    }
                    Row {
                        visible: row.kind === "custom"
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10
                        KeyCaps { anchors.verticalCenter: parent.verticalCenter; combo: row.kind === "custom" ? row.modelData.combo : "" }
                        DsChip {
                            width: 90
                            height: 28
                            label: "REMOVE"
                            onClicked: root.removeCustom(row.modelData.combo)
                        }
                    }
                    Text {
                        visible: (row.kind === "shortcut" || row.kind === "addkey") && root.shortcutNote !== "" && (root.capturingId === row.modelData.id || row.kind === "addkey")
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        text: root.shortcutNote
                        color: DsTheme.accent
                        font.pixelSize: 10
                    }

                    // ---- Wi-Fi row ----
                    Row {
                        visible: row.kind === "wifi"
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.kind === "wifi" ? root.bars(row.modelData.signal) + "  " + row.modelData.signal + "%  " + row.modelData.security : ""
                            color: row.kind === "wifi" && row.modelData.active ? DsTheme.accent : DsTheme.inkDim
                            font.family: DsTheme.monoFamily
                            font.pixelSize: DsTheme.textSmall
                        }
                        Rectangle {
                            visible: row.kind === "wifi" && root.pwFor === row.modelData.ssid
                            width: 150
                            height: 28
                            radius: 14
                            color: DsTheme.surface3
                            border.width: 1
                            border.color: DsTheme.accent
                            TextInput {
                                id: pwInput
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                verticalAlignment: TextInput.AlignVCenter
                                echoMode: TextInput.Password
                                color: DsTheme.ink
                                font.pixelSize: DsTheme.textSmall
                                focus: visible
                                onTextChanged: root.pwText = text
                                onAccepted: root.joinWifi(row.modelData)
                                Component.onCompleted: if (visible) forceActiveFocus()
                                onVisibleChanged: if (visible) forceActiveFocus()
                            }
                            Text {
                                visible: pwInput.text === ""
                                anchors.centerIn: parent
                                text: "password"
                                color: DsTheme.inkFaint
                                font.pixelSize: DsTheme.textSmall
                            }
                        }
                        DsChip {
                            visible: row.kind === "wifi" && !row.modelData.active
                            width: 96
                            height: 28
                            label: root.pwFor === row.modelData.ssid ? "JOIN" : "CONNECT"
                            onClicked: root.joinWifi(row.modelData)
                        }
                        DsChip {
                            visible: row.kind === "wifi" && row.modelData.active
                            width: 110
                            height: 28
                            label: "DISCONNECT"
                            selected: true
                            onClicked: tools.helper("mrx-network", ["disconnect"])
                        }
                        DsChip {
                            visible: row.kind === "wifi" && row.modelData.saved
                            width: 70
                            height: 28
                            label: "FORGET"
                            onClicked: tools.helper("mrx-network", ["forget", row.modelData.ssid])
                        }
                    }

                    // ---- Bluetooth device row ----
                    Row {
                        visible: row.kind === "bt"
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        DsChip {
                            visible: row.kind === "bt" && !row.modelData.connected
                            width: 100
                            height: 28
                            label: row.kind === "bt" && row.modelData.paired ? "CONNECT" : "PAIR"
                            onClicked: { tools.helper("mrx-bluetooth", [row.modelData.paired ? "connect" : "pair", row.modelData.mac]); root.btRaw = "" }
                        }
                        DsChip {
                            visible: row.kind === "bt" && row.modelData.connected
                            width: 110
                            height: 28
                            label: "DISCONNECT"
                            selected: true
                            onClicked: { tools.helper("mrx-bluetooth", ["disconnect", row.modelData.mac]); root.btRaw = "" }
                        }
                        DsChip {
                            visible: row.kind === "bt" && row.modelData.paired
                            width: 70
                            height: 28
                            label: "FORGET"
                            onClicked: { tools.helper("mrx-bluetooth", ["forget", row.modelData.mac]); root.btRaw = "" }
                        }
                    }

                    // ---- updater: one compact line; grows only while it runs or after it ends ----
                    Item {
                        visible: row.kind === "updater"
                        x: 20
                        y: 0
                        width: parent.width - 40
                        height: parent.height
                        readonly property bool busy: root.upd.state === "running"
                        readonly property bool open: root.upd.state !== "idle"
                        Behavior on height { NumberAnimation { duration: 180 } }
                        Text {
                            id: updTitle
                            y: 12
                            text: parent.busy ? "Updating MRX..." : root.upd.state === "done" ? "Update complete"
                                  : root.upd.state === "failed" ? "Update failed"
                                  : root.update.state === "available" ? root.update.behind + " update" + (root.update.behind === 1 ? "" : "s") + " available"
                                  : root.update.state === "current" ? "MRX is up to date" : "Not checked yet"
                            color: root.upd.state === "failed" ? DsTheme.accent : DsTheme.ink
                            font.family: DsTheme.sansFamily
                            font.pixelSize: DsTheme.textBig
                        }
                        Text {
                            y: updTitle.y + updTitle.height + 2
                            width: parent.width - 250
                            text: root.upd.message !== "" ? root.upd.message + (parent.busy ? "  -  " + root.upd.percent + "%" : "")
                                  : "Builds and installs from the repository. Settings are backed up first."
                            color: DsTheme.inkDim
                            font.pixelSize: DsTheme.textSmall
                            elide: Text.ElideRight
                        }
                        Row {
                            anchors.right: parent.right
                            y: 18
                            spacing: 8
                            DsChip {
                                visible: !parent.parent.busy
                                width: 78
                                height: 30
                                label: "CHECK"
                                onClicked: { root.upd = ({ state: "idle", percent: 0, message: "" }); tools.helper("mrx-update", ["dismiss"]); tools.checkUpdates() }
                            }
                            DsChip {
                                visible: !parent.parent.busy && root.upd.state !== "done"
                                width: 88
                                height: 30
                                label: "UPDATE"
                                selected: root.update.state === "available"
                                onClicked: { root.upd = ({ state: "running", percent: 1, message: "Starting" }); tools.applyUpdate() }
                            }
                            DsChip {
                                visible: root.upd.state === "done"
                                width: 120
                                height: 30
                                label: "LOG OUT"
                                selected: true
                                onClicked: root.mrxIpc.logout()
                            }
                        }
                        Rectangle {
                            visible: parent.open
                            y: 66
                            width: parent.width
                            height: 4
                            radius: 2
                            color: DsTheme.surface3
                            Rectangle {
                                width: parent.width * Math.max(0.02, Math.min(1, root.upd.percent / 100))
                                height: parent.height
                                radius: 2
                                color: root.upd.state === "failed" ? "#b00020" : DsTheme.accent
                                Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                            }
                        }
                        Text {
                            visible: parent.open && root.updLog !== ""
                            y: 78
                            width: parent.width
                            height: 28
                            text: root.updLog
                            color: DsTheme.inkFaint
                            font.family: DsTheme.monoFamily
                            font.pixelSize: 10
                            elide: Text.ElideLeft
                            wrapMode: Text.NoWrap
                            clip: true
                        }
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
