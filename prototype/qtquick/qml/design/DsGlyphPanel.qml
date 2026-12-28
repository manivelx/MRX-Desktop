import QtQuick
import MRX.Probe 1.0

// Glyph settings: pick what the round Glyph Matrix on the desktop shows.
Item {
    id: root
    required property var store

    DsDotText { x: 16; y: 18; pitch: 2.6; text: "GLYPH" }

    Text {
        x: 16; y: 54
        text: "SHAPE"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }
    Row {
        x: 16; y: 72
        spacing: 8
        Repeater {
            model: [{ l: "MATRIX", v: "matrix" }, { l: "BAR", v: "bar" }, { l: "STRIP", v: "strip" }]
            delegate: DsChip {
                required property var modelData
                width: 96; height: 30
                label: modelData.l
                selected: root.store.glyphStyle === modelData.v
                onClicked: root.store.glyphStyle = modelData.v
            }
        }
    }
    Text {
        x: 16; y: 118
        text: "SHOWS"
        color: DsTheme.inkDim
        font.pixelSize: DsTheme.textMicro
        font.letterSpacing: 1.6
    }
    Row {
        x: 16; y: 136
        spacing: 8
        Repeater {
            model: [{ l: "CLOCK", v: "clock" }, { l: "FACE", v: "face" },
                    { l: "RHYTHM", v: "rhythm" }, { l: "LOAD", v: "load" }]
            delegate: DsChip {
                required property var modelData
                width: 68; height: 30
                label: modelData.l
                selected: root.store.glyphMode === modelData.v
                onClicked: root.store.glyphMode = modelData.v
            }
        }
    }
    Rectangle {
        x: 16; y: 184
        width: parent.width - 32
        height: parent.height - 184 - 16
        radius: DsTheme.radiusChip
        color: DsTheme.surface2
        DsGlyph {
            anchors.centerIn: parent
            mode: root.store.glyphMode
            style: root.store.glyphStyle
            dot: style === "matrix" ? 5 : style === "bar" ? 7.5 : 5
            visible: root.visible
        }
    }
}
