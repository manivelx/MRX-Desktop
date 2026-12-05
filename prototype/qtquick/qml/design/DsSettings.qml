pragma ComponentBehavior: Bound
import QtQuick
import MRX.Probe 1.0

// Every control writes a setting the WM validates and saves; the page shows
// only what the WM reports back.
Item {
    id: root

    required property var mrxIpc
    readonly property var windowSettings: mrxIpc.settings.window || ({})
    readonly property var appearance: mrxIpc.settings.appearance || ({})
    readonly property var animation: mrxIpc.settings.animation || ({})

    component Caption: Text {
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.4
    }

    DsDotText {
        x: 12
        y: 16
        text: "SETTINGS"
        pitch: 2.6
    }

    Caption { x: 12; y: 52; text: "THEME" }
    Row {
        x: 12
        y: 68
        spacing: 8
        Repeater {
            model: ["dark", "light", "manga"]
            delegate: DsChip {
                required property string modelData
                width: 103
                height: 28
                label: modelData.toUpperCase()
                selected: DsTheme.mode === modelData
                enabled: root.mrxIpc.connected
                onClicked: root.mrxIpc.setSetting("appearance.theme", modelData)
            }
        }
    }

    Column {
        x: 12
        y: 112
        spacing: 10

        Repeater {
            model: [
                { title: "WINDOW GAPS", key: "appearance.gaps", group: "appearance",
                  name: "gaps", step: 2, from: 0, to: 32, scale: 1, unit: " PX" },
                { title: "BORDER WIDTH", key: "appearance.border_width", group: "appearance",
                  name: "border_width", step: 1, from: 0, to: 8, scale: 1, unit: " PX" },
                { title: "MASTER SIZE", key: "window.master_ratio", group: "window",
                  name: "master_ratio", step: 5, from: 20, to: 80, scale: 100, unit: "%" }
            ]
            delegate: Item {
                id: stepper
                required property var modelData
                readonly property var source: modelData.group === "window"
                                              ? root.windowSettings : root.appearance
                readonly property int current: source[modelData.name] === undefined
                    ? modelData.from : Math.round(source[modelData.name] * modelData.scale)
                width: 324
                height: 28

                function change(delta) {
                    const next = Math.max(modelData.from,
                                          Math.min(modelData.to, current + delta))
                    if (next !== current)
                        root.mrxIpc.setSetting(modelData.key, next / modelData.scale)
                }

                Caption {
                    anchors.verticalCenter: parent.verticalCenter
                    text: stepper.modelData.title
                }
                Row {
                    anchors.right: parent.right
                    spacing: 6
                    DsChip {
                        width: 40
                        height: 28
                        label: "-"
                        enabled: root.mrxIpc.connected
                        onClicked: stepper.change(-stepper.modelData.step)
                    }
                    Text {
                        width: 56
                        height: 28
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: DsTheme.ink
                        font.pixelSize: DsTheme.textBody
                        text: stepper.current + stepper.modelData.unit
                    }
                    DsChip {
                        width: 40
                        height: 28
                        label: "+"
                        enabled: root.mrxIpc.connected
                        onClicked: stepper.change(stepper.modelData.step)
                    }
                }
            }
        }

        Repeater {
            model: [
                { title: "ANIMATIONS", key: "animation.enabled",
                  on: root.animation.enabled === true },
                { title: "FOCUS FOLLOWS POINTER", key: "window.focus_follows_pointer",
                  on: root.windowSettings.focus_follows_pointer === true }
            ]
            delegate: Item {
                id: option
                required property var modelData
                width: 324
                height: 28

                Caption {
                    anchors.verticalCenter: parent.verticalCenter
                    text: option.modelData.title
                }
                DsToggle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    label: option.modelData.title
                    checked: option.modelData.on
                    enabled: root.mrxIpc.connected
                    onToggled: function(requested) {
                        root.mrxIpc.setSetting(option.modelData.key, requested)
                    }
                }
            }
        }
    }

    Caption {
        x: 12
        y: 312
        lineHeight: 1.6
        text: "SUPER+SPACE APPS    SUPER+D DASHBOARD\nSUPER+I SETTINGS    SUPER+V CLIPBOARD\n"
              + "SUPER+RETURN TERMINAL    SUPER+Q CLOSE\nPRINT SCREENSHOT    SUPER+SHIFT+S REGION\n"
              + "SUPER+L LOCK    SUPER+1-9 WORKSPACE"
    }
}
