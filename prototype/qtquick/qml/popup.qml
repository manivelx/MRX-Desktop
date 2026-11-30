import QtQuick
import QtQuick.Effects

Item {
    width: 360
    height: 280

    Rectangle {
        id: surface
        anchors.fill: parent
        anchors.margins: 6
        radius: 24
        color: "#f0191b22"
        border.width: 1
        border.color: "#42ffffff"

        Item {
            anchors.fill: parent
            anchors.margins: 1
            layer.enabled: true
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: popupMask
                maskThresholdMin: 0.1
                maskSpreadAtMin: 1.0
            }
            Rectangle {
                id: popupMask
                anchors.fill: parent
                radius: surface.radius
                visible: false
            }
            Column {
                anchors.fill: parent
                anchors.margins: 24
                spacing: 14
                Text {
                    text: "MRX System Center"
                    color: "#fafafa"
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "Qt Quick · X11 · OpenGL"
                    color: "#b8bac4"
                    font.pixelSize: 12
                }
                Rectangle {
                    width: parent.width
                    height: 1
                    color: "#30ffffff"
                }
                Text {
                    text: "Popup focus and transient-parent test"
                    color: "#e4e4e7"
                    wrapMode: Text.WordWrap
                    font.pixelSize: 13
                }
                Text {
                    text: "Use Escape or click outside to test dismissal behavior."
                    color: "#a1a1aa"
                    wrapMode: Text.WordWrap
                    font.pixelSize: 12
                }
            }
        }
    }

    Keys.onEscapePressed: {
        // The native host controls window visibility; this event verifies input delivery.
        console.info("[MRX-POPUP] Escape received")
    }
    focus: true
}
