import QtQuick

Rectangle {
    id: root

    // Shared MRX surface contract. Alpha is supplied by the caller; the X11
    // visual and compositor remain responsible for desktop transparency.
    property int surfaceRadius: MRXTheme.radiusMedium
    property color surfaceColor: MRXTheme.elevated
    property color surfaceBorderColor: MRXTheme.borderSubtle
    property real surfaceBorderWidth: 1

    radius: surfaceRadius
    color: surfaceColor
    border.width: surfaceBorderWidth
    border.color: surfaceBorderColor
}
