import QtQuick
import MRX.Probe 1.0

// Static component sheet for visual review. Sample values only.
Rectangle {
    id: root
    width: 540
    height: 360
    radius: DsTheme.radiusPanel
    color: DsTheme.surface

    Column {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 16

        DsDotText { text: "12:45"; pitch: 7 }
        DsDotText { text: "ABCDEFGHIJKLMNOPQRSTUVWXYZ"; pitch: 3 }
        DsDotText { text: "0123456789 %.-?"; pitch: 3; color: DsTheme.accent }

        Row {
            spacing: 8
            DsTile { title: "Active"; detail: "On"; active: true }
            DsTile { title: "Inactive"; detail: "Off" }
            DsTile { title: "No backend"; supported: false }
        }
        Row {
            spacing: 16
            DsToggle { checked: true; label: "On" }
            DsToggle { label: "Off" }
            DsDotSlider { value: 0.6; label: "Sample" }
        }
        Rectangle {
            width: parent.width
            height: 70
            radius: DsTheme.radiusCard
            color: DsTheme.surface2
            border.width: 1
            border.color: DsTheme.outline
            Text {
                anchors.centerIn: parent
                text: "CARD"
                color: DsTheme.inkDim
                font.pixelSize: DsTheme.textMicro
                font.letterSpacing: 1.4
            }
        }
    }
}
