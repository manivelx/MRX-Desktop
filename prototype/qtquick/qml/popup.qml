import QtQuick
import MRX.Probe 1.0

Item {
    id: root
    required property var mrxIpc
    required property bool compositingAvailable
    width: 360
    height: 280

    MRXSurface {
        anchors.fill: parent
        anchors.margins: 6
        surfaceRadius: MRXTheme.radiusPopup
        surfaceColor: root.compositingAvailable ? MRXTheme.elevatedTranslucent : MRXTheme.elevated
        surfaceBorderWidth: 1
        surfaceBorderColor: MRXTheme.borderStrong

        Column {
            anchors.fill: parent
            anchors.margins: MRXTheme.space6
            spacing: MRXTheme.space3

            Text {
                text: "MRX System Center"
                color: MRXTheme.textPrimary
                font.pixelSize: MRXTheme.textSection
                font.weight: Font.DemiBold
            }
            Text {
                text: root.mrxIpc.connected && root.mrxIpc.activeMonitor.length > 0
                      ? root.mrxIpc.compositor + " · " + root.mrxIpc.activeMonitor
                      : root.mrxIpc.status
                color: MRXTheme.textSecondary
                font.pixelSize: MRXTheme.textSmall
            }
            Rectangle {
                width: parent.width
                height: 1
                color: MRXTheme.borderSubtle
            }
            Text {
                text: root.mrxIpc.connected
                      ? "Workspace " + root.mrxIpc.activeWorkspace + " · " + root.mrxIpc.windowCount + " windows"
                      : "Waiting for the Rust window manager"
                color: MRXTheme.textPrimary
                wrapMode: Text.WordWrap
                font.pixelSize: MRXTheme.textBody
            }
            Text {
                text: "Use Escape or click outside to dismiss this popup."
                color: MRXTheme.textMuted
                wrapMode: Text.WordWrap
                font.pixelSize: 12
            }
        }
    }
}
