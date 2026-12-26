// qmllint disable import
pragma Singleton
import QtQuick

// Design base for the MRX shell.
QtObject {
    property string mode: "dark" // "dark", "light" or "manga"
    property real scale: 1.0
    property color accent: "#d71921"

    readonly property bool dark: mode === "dark"
    readonly property bool manga: mode === "manga"

    readonly property color surface: dark ? "#0b0b0b" : "#ffffff"
    readonly property color surface2: dark ? "#161616" : manga ? "#f4f4f2" : "#f1f1f1"
    readonly property color surface3: dark ? "#212121" : manga ? "#e8e8e4" : "#e4e4e4"
    readonly property color ink: dark ? "#dedede" : manga ? "#000000" : "#0b0b0b"
    readonly property color inkDim: dark ? "#8a8a8a" : manga ? "#4a4a4a" : "#6e6e6e"
    readonly property color inkFaint: dark ? "#454545" : "#b4b4b4"
    readonly property color outline: dark ? "#2a2a2a" : manga ? "#000000" : "#dcdcdc"
    // Ink on an accent fill is chosen by luminance, so a white accent stays legible.
    readonly property color accentInk:
        0.299 * accent.r + 0.587 * accent.g + 0.114 * accent.b > 0.6 ? "#000000" : "#ffffff"

    readonly property int radiusPanel: px(4)
    readonly property int radiusCard: px(manga ? 6 : 20)
    readonly property int radiusChip: px(manga ? 4 : 13)

    // Inter for text and JetBrains Mono for small labels; Qt falls back when missing.
    readonly property string sansFamily: "Inter"
    readonly property string monoFamily: "JetBrains Mono"

    readonly property int textMicro: px(9)
    readonly property int textSmall: px(11)
    readonly property int textBody: px(13)
    readonly property int textBig: px(16)

    // Motion: short, decelerating, no bounce. Nothing animates while idle.
    property bool animate: true
    readonly property int motionFast: animate ? 90 : 0
    readonly property int motionMedium: animate ? 160 : 0
    readonly property int motionSlow: animate ? 240 : 0

    function px(value) { return Math.round(value * scale) }
}
