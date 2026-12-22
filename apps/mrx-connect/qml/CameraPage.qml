import QtQuick

// The phone's camera as a webcam for video meetings. Its own tab, separate from screen mirroring.
Flickable {
    id: root
    signal navigate(string page)
    // Which camera chip is lit: the chosen id, or (when only a facing is chosen) the first camera of that facing.
    function cameraSelected(c) {
        if (Camera.cameraId !== "") return Camera.cameraId === c.id
        if (c.facing !== Camera.facing) return false
        if (Camera.cameras.length === 0) return true
        for (var i = 0; i < Camera.cameras.length; ++i)
            if (Camera.cameras[i].facing === c.facing) return Camera.cameras[i].id === c.id
        return false
    }
    contentWidth: width
    contentHeight: col.height + DsTheme.px(8)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // Phones for the Start button, the tools and the virtual webcam, and the phone's camera list: read when the tab opens.
    Component.onCompleted: { Mirror.refresh(); Camera.refresh(); if (Camera.cameras.length === 0 && !Camera.running) Camera.refreshCameras() }

    Column {
        id: col
        width: root.width
        spacing: DsTheme.px(14)

        // ---- phone camera as a webcam, for meetings -----------------------------------------------
        CCard {
            width: parent.width
            title: "Phone camera"; icon: "camera"
            DsDotText { text: Camera.live ? "LIVE" : Camera.running ? "STARTING" : "OFF"; pitch: DsTheme.px(5); color: Camera.running ? DsTheme.accent : DsTheme.ink }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Use your phone's camera in Meet, Zoom or Teams. There, pick the camera called MRX Phone Camera."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            // The phone, with Start / Stop at the right end of its row.
            Repeater {
                model: Mirror.devices
                delegate: Rectangle {
                    id: phoneRow
                    required property var modelData
                    visible: modelData.state === "device"
                    width: parent.width
                    height: visible ? DsTheme.px(64) : 0
                    radius: DsTheme.radiusChip
                    color: DsTheme.surface
                    border.width: DsTheme.manga ? 1 : 0; border.color: DsTheme.outline
                    Column {
                        x: DsTheme.px(16); anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - startButton.width - DsTheme.px(48)
                        spacing: DsTheme.px(2)
                        Text { width: parent.width; text: phoneRow.modelData.model; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: phoneRow.modelData.wireless ? "Wireless (a USB cable is steadier)" : "USB"
                            color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        }
                    }
                    CButton {
                        id: startButton
                        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(14)
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property bool mine: Camera.running && Camera.serial === phoneRow.modelData.serial
                        enabled: mine || (!Camera.running && Camera.scrcpyFound && Camera.scrcpyCameraOk && (!Camera.virtualCam || Camera.sinkReady))
                        label: mine ? "Stop camera" : "Start camera"
                        icon: mine ? "close" : "record"
                        primary: !mine
                        danger: mine
                        onClicked: mine ? Camera.stop() : Camera.start(phoneRow.modelData.serial, phoneRow.modelData.model)
                    }
                }
            }
            Text {
                visible: Mirror.adbFound && Mirror.devices.length === 0
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "No phone found. Plug it in with USB debugging on."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            // Which camera, and how big: a label on the left, the choices beside it.
            Row {
                width: parent.width; spacing: DsTheme.px(16)
                Text { width: DsTheme.px(84); height: DsTheme.px(30); verticalAlignment: Text.AlignVCenter
                       text: "Camera"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                Flow {
                    width: parent.width - DsTheme.px(100); spacing: DsTheme.px(8)
                    Repeater {
                        model: Camera.cameras.length > 0 ? Camera.cameras : [{ id: "", facing: "front", label: "Front" }, { id: "", facing: "back", label: "Back" }]
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(104)
                            label: modelData.label
                            selected: root.cameraSelected(modelData)
                            onClicked: Camera.selectCamera(Camera.cameras.length > 0 ? modelData.id : "", modelData.facing)
                        }
                    }
                }
            }
            Row {
                width: parent.width; spacing: DsTheme.px(16)
                Text { width: DsTheme.px(84); height: DsTheme.px(30); verticalAlignment: Text.AlignVCenter
                       text: "Size"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                Flow {
                    width: parent.width - DsTheme.px(100); spacing: DsTheme.px(8)
                    DsChip { height: DsTheme.px(30); width: DsTheme.px(80); label: "Auto"; selected: Camera.size === ""; onClicked: Camera.size = "" }
                    Repeater {
                        model: Camera.sizeChoices
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(104)
                            label: modelData === "1280x720" ? "720p" : modelData === "1920x1080" ? "1080p" : modelData === "3840x2160" ? "4K" : modelData === "2560x1440" ? "1440p" : modelData
                            selected: Camera.size === modelData
                            onClicked: Camera.size = modelData
                        }
                    }
                }
            }

            Text {
                visible: Camera.status !== ""
                width: parent.width; wrapMode: Text.WordWrap
                text: Camera.status
                color: Camera.running ? DsTheme.ink : DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }
            Text {
                visible: Camera.camNote !== ""
                width: parent.width; wrapMode: Text.WordWrap
                text: Camera.camNote
                color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }

            CFold {
                width: parent.width
                title: "More options"
                CSection { text: "Frame rate" }
                Flow {
                    width: parent.width; spacing: DsTheme.px(8)
                    DsChip { height: DsTheme.px(30); width: DsTheme.px(80); label: "Auto"; selected: Camera.fps === 0; onClicked: Camera.fps = 0 }
                    Repeater {
                        model: Camera.fpsChoices
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(80)
                            label: modelData + " fps"; selected: Camera.fps === modelData
                            onClicked: Camera.fps = modelData
                        }
                    }
                }
                CSection { text: "Quality" }
                Flow {
                    width: parent.width; spacing: DsTheme.px(8)
                    Repeater {
                        model: [{ l: "Light", v: 4 }, { l: "Balanced", v: 8 }, { l: "High", v: 16 }]
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(104)
                            label: modelData.l; selected: Camera.quality === modelData.v
                            onClicked: Camera.quality = modelData.v
                        }
                    }
                }
                CSection { text: "Rotate" }
                Flow {
                    width: parent.width; spacing: DsTheme.px(8)
                    Repeater {
                        model: [0, 90, 180, 270]
                        delegate: DsChip {
                            required property var modelData
                            height: DsTheme.px(30); width: DsTheme.px(80)
                            label: modelData + "\u00b0"; selected: Camera.rotation === modelData
                            onClicked: Camera.rotation = modelData
                        }
                    }
                }
                Flow {
                    width: parent.width
                    spacing: DsTheme.px(22)
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Camera.virtualCam; label: "Virtual webcam"; onToggled: (v) => Camera.virtualCam = v }
                          Text { text: "Send to meeting apps"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Camera.preview; label: "Preview window"; onToggled: (v) => Camera.preview = v }
                          Text { text: "Small preview window"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(8); DsToggle { checked: Camera.flip; label: "Flip left-right"; onToggled: (v) => Camera.flip = v }
                          Text { text: "Flip left-right"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                }
                CButton { label: Camera.camBusy ? "Reading..." : "Read phone cameras"; icon: "refresh"; enabled: !Camera.camBusy && !Camera.running; onClicked: Camera.refreshCameras() }
            }

            // Opens by itself when something is missing; the app only shows these commands, it never runs them.
            CFold {
                width: parent.width
                title: "Set up"
                open: !Camera.scrcpyFound || !Camera.scrcpyCameraOk || (Camera.virtualCam && !Camera.sinkReady)
                Row {
                    spacing: DsTheme.px(18)
                    Row { spacing: DsTheme.px(6); DsIcon { name: Camera.scrcpyFound && Camera.scrcpyCameraOk ? "check" : "close"; size: DsTheme.px(14); color: Camera.scrcpyFound && Camera.scrcpyCameraOk ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                          Text { text: "scrcpy " + (Camera.scrcpyVersion !== "" ? Camera.scrcpyVersion : "") + (Camera.scrcpyFound && !Camera.scrcpyCameraOk ? " (needs 2.2 or newer)" : ""); color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: DsTheme.px(6); DsIcon { name: Camera.sinkReady ? "check" : "close"; size: DsTheme.px(14); color: Camera.sinkReady ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                          Text { text: Camera.sinkReady ? "virtual webcam " + Camera.sinkDevice : "virtual webcam"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                }
                Text {
                    visible: !Camera.scrcpyFound
                    width: parent.width; wrapMode: Text.WordWrap
                    text: "1. Install scrcpy:  sudo pacman -S --needed scrcpy android-tools"
                    color: DsTheme.accent; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                }
                Column {
                    visible: Camera.virtualCam && !Camera.sinkReady
                    width: parent.width; spacing: DsTheme.px(8)
                    Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2; text: Camera.sinkNote; color: DsTheme.accent; font.pixelSize: DsTheme.textBody }
                    Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                           text: "2. Install the virtual webcam driver (headers of the kernel you boot are needed, for example linux-cachyos-lts-headers):"
                           color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                    TextEdit {
                        width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                        text: "sudo pacman -S --needed v4l2loopback-dkms v4l2loopback-utils"
                        color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                        selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                    }
                    Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2; text: "3. Turn it on:"; color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                    TextEdit {
                        width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                        text: "sudo modprobe v4l2loopback devices=1 video_nr=10 card_label=\"MRX Phone Camera\" exclusive_caps=1"
                        color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                        selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                    }
                    Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                           text: "Optional: keep it after a restart (writes two small files in /etc, once):"
                           color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall }
                    TextEdit {
                        width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                        text: "echo v4l2loopback | sudo tee /etc/modules-load.d/v4l2loopback.conf; echo 'options v4l2loopback devices=1 video_nr=10 card_label=\"MRX Phone Camera\" exclusive_caps=1' | sudo tee /etc/modprobe.d/v4l2loopback.conf"
                        color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                    }
                }
                CButton { label: "Check again"; icon: "refresh"; onClicked: { Mirror.refresh(); Camera.refresh() } }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                    text: "Tips: use a USB cable, keep the phone unlocked, and close other apps that use its camera. Changing a setting while live restarts the camera for a moment. Needs Android 12 or newer. Key shortcut command: mrx-connect --background --webcam toggle"
                    color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
                }
            }
        }
    }
}
