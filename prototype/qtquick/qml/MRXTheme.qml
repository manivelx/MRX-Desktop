pragma Singleton
import QtQuick

QtObject {
    // Centralized MRX dark design tokens. Keep presentation consistent across
    // panels, popups and future shell components.
    readonly property color background: "#0b0d11"
    readonly property color panel: "#111318"
    readonly property color panelTranslucent: "#ed111318"
    readonly property color elevated: "#191c23"
    readonly property color elevatedTranslucent: "#f0191c23"
    readonly property color interactive: "#242832"
    readonly property color interactiveHover: "#303541"

    readonly property color textPrimary: "#f4f4f5"
    readonly property color textSecondary: "#b8bac4"
    readonly property color textMuted: "#858995"

    readonly property color accent: "#e5484d"
    readonly property color positive: "#69b785"
    readonly property color warning: "#e5b85c"
    readonly property color borderSubtle: "#1fffffff"
    readonly property color borderStrong: "#36ffffff"

    readonly property int radiusSmall: 8
    readonly property int radiusMedium: 12
    readonly property int radiusLarge: 16
    readonly property int radiusPanel: 22
    readonly property int radiusPopup: 24
    readonly property int radiusPill: 28

    readonly property int space1: 4
    readonly property int space2: 8
    readonly property int space3: 12
    readonly property int space4: 16
    readonly property int space5: 20
    readonly property int space6: 24
    readonly property int space7: 32

    readonly property int textMeta: 11
    readonly property int textSmall: 12
    readonly property int textBody: 13
    readonly property int textSection: 16
    readonly property int textTitle: 20

    readonly property int motionFast: 120
    readonly property int motionNormal: 180
    readonly property int motionEmphasis: 240
}
