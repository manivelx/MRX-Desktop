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
            title: "Phone as webcam (meetings)"; icon: "camera"
            DsDotText { text: Camera.live ? "LIVE" : Camera.running ? "STARTING" : "OFF"; pitch: DsTheme.px(5); color: Camera.running ? DsTheme.accent : DsTheme.ink }
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "Your phone's camera becomes a camera on this PC called \"MRX Phone Camera\". Choose it in Meet, Zoom, Teams, Discord or OBS and the people in the meeting see your phone's picture. Camera, size, frame rate, quality and rotation are all chosen here."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }
            Row {
                spacing: DsTheme.px(18)
                Row { spacing: DsTheme.px(6); DsIcon { name: Camera.scrcpyFound && Camera.scrcpyCameraOk ? "check" : "close"; size: DsTheme.px(14); color: Camera.scrcpyFound && Camera.scrcpyCameraOk ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                      Text { text: "scrcpy " + (Camera.scrcpyVersion !== "" ? Camera.scrcpyVersion : "") + (Camera.scrcpyFound && !Camera.scrcpyCameraOk ? " (too old, needs 2.2+)" : ""); color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
                Row { spacing: DsTheme.px(6); DsIcon { name: Camera.sinkReady ? "check" : "close"; size: DsTheme.px(14); color: Camera.sinkReady ? DsTheme.ink : DsTheme.accent; anchors.verticalCenter: parent.verticalCenter }
                      Text { text: Camera.sinkReady ? "virtual webcam " + Camera.sinkDevice : "virtual webcam"; color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall; anchors.verticalCenter: parent.verticalCenter } }
            }
            Text {
                visible: !Camera.scrcpyFound
                width: parent.width; wrapMode: Text.WordWrap
                text: "scrcpy is needed: sudo pacman -S --needed scrcpy android-tools"
                color: DsTheme.accent; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
            }

            // One-time setup of the virtual webcam. The app only shows these commands; it never runs them.
            Column {
                visible: Camera.virtualCam && !Camera.sinkReady
                width: parent.width; spacing: DsTheme.px(8)
                Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2; text: Camera.sinkNote; color: DsTheme.accent; font.pixelSize: DsTheme.textBody }
                Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                       text: "One-time setup (run in a terminal; the kernel module must match your kernel, so install the headers of the kernel you boot, for example linux-cachyos-lts-headers):"
                       color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody }
                TextEdit {
                    width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                    text: "sudo pacman -S --needed v4l2loopback-dkms v4l2loopback-utils"
                    color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                    selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                }
                TextEdit {
                    width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                    text: "sudo modprobe v4l2loopback devices=1 video_nr=10 card_label=\"MRX Phone Camera\" exclusive_caps=1"
                    color: DsTheme.ink; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textSmall
                    selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                }
                Text { width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                       text: "Optional, so it is there after every restart (these two lines write two small files in /etc, once):"
                       color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall }
                TextEdit {
                    width: parent.width; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                    text: "echo v4l2loopback | sudo tee /etc/modules-load.d/v4l2loopback.conf; echo 'options v4l2loopback devices=1 video_nr=10 card_label=\"MRX Phone Camera\" exclusive_caps=1' | sudo tee /etc/modprobe.d/v4l2loopback.conf"
                    color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                    selectionColor: DsTheme.accent; selectedTextColor: DsTheme.accentInk
                }
                CButton { label: "Check again"; icon: "refresh"; onClicked: Camera.refresh() }
            }

            // Phones on adb: one row each, with the start and stop button
            Repeater {
                model: Mirror.devices
                delegate: Rectangle {
                    required property var modelData
                    visible: modelData.state === "device"
                    width: col.width - DsTheme.px(36)
                    height: visible ? DsTheme.px(54) : 0
                    radius: DsTheme.radiusChip
                    color: DsTheme.surface
                    border.width: DsTheme.manga ? 1 : 0; border.color: DsTheme.outline
                    Column {
                        x: DsTheme.px(14); anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - DsTheme.px(190)
                        Text { width: parent.width; text: modelData.model; elide: Text.ElideRight; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; font.weight: Font.DemiBold }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.wireless ? "wireless (USB is steadier for meetings)" : "usb"
                            color: DsTheme.inkDim; font.family: DsTheme.monoFamily; font.pixelSize: DsTheme.textMicro
                        }
                    }
                    CButton {
                        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
                        visible: !Camera.running
                        enabled: Camera.scrcpyFound && Camera.scrcpyCameraOk && (!Camera.virtualCam || Camera.sinkReady)
                        label: "Start camera"; icon: "record"; primary: true
                        onClicked: Camera.start(modelData.serial, modelData.model)
                    }
                    CButton {
                        anchors.right: parent.right; anchors.rightMargin: DsTheme.px(10); anchors.verticalCenter: parent.verticalCenter
                        visible: Camera.running && Camera.serial === modelData.serial
                        label: "Stop camera"; icon: "close"; danger: true
                        onClicked: Camera.stop()
                    }
                }
            }
            Text {
                visible: Mirror.adbFound && Mirror.devices.length === 0
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "No phone found. Plug it in with USB debugging on, then press Refresh below."
                color: DsTheme.inkDim; font.pixelSize: DsTheme.textBody
            }

            CSection { text: "Camera" }
            Flow {
                width: parent.width; spacing: DsTheme.px(8)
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
                CButton { label: Camera.camBusy ? "Reading..." : "Read phone cameras"; icon: "refresh"; enabled: !Camera.camBusy && !Camera.running; onClicked: Camera.refreshCameras() }
            }
            CSection { text: "Size" }
            Flow {
                width: parent.width; spacing: DsTheme.px(8)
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
                      Text { text: "Send to the virtual webcam"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                Row { spacing: DsTheme.px(8); DsToggle { checked: Camera.preview; label: "Floating preview window"; onToggled: (v) => Camera.preview = v }
                      Text { text: "Floating preview window (small self-view in the corner)"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
                Row { spacing: DsTheme.px(8); DsToggle { checked: Camera.flip; label: "Flip left-right"; onToggled: (v) => Camera.flip = v }
                      Text { text: "Flip left-right (others see it flipped too)"; color: DsTheme.ink; font.pixelSize: DsTheme.textBody; anchors.verticalCenter: parent.verticalCenter } }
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
            Text {
                width: parent.width; wrapMode: Text.WordWrap; lineHeight: 1.2
                text: "For a meeting: use a USB cable (steadier, and the phone keeps charging), keep the phone screen on and unlocked, and close other apps that use the camera. A change you make here while live restarts the stream after a moment, so your meeting app may freeze for a second or two. Needs Android 12 or newer and scrcpy 2.2 or newer. Start it from a key with: mrx-connect --background --webcam toggle"
                color: DsTheme.inkFaint; font.pixelSize: DsTheme.textSmall
            }
        }
    }
}
