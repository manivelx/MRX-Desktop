import QtQuick
import MRX.Probe 1.0

// The application's own icon, or its first letter when none is found.
Item {
    id: root

    property string icon: ""
    property string fallback: "?"
    property color ink: DsTheme.ink
    // A picture that came with the notification ("image://notifimg/..."), tried before any name.
    property string imageUrl: ""
    // Further names to try when the first finds no icon (a notification's own icon name may be
    // unknown while its desktop entry or the application's name is not).
    property string iconAlt: ""
    property string iconAlt2: ""
    readonly property bool pictureFound: picture.status === Image.Ready && picture.implicitWidth > 1
    readonly property bool firstFound: image.status === Image.Ready && image.implicitWidth > 1
    readonly property bool altFound: alt.status === Image.Ready && alt.implicitWidth > 1
    readonly property bool alt2Found: alt2.status === Image.Ready && alt2.implicitWidth > 1
    readonly property bool found: pictureFound || firstFound || altFound || alt2Found

    implicitWidth: DsTheme.px(24)
    implicitHeight: DsTheme.px(24)

    Image {
        id: picture
        anchors.fill: parent
        visible: root.pictureFound
        sourceSize: image.sourceSize
        smooth: true
        mipmap: true
        antialiasing: true
        fillMode: Image.PreserveAspectFit
        asynchronous: false
        source: root.imageUrl
    }
    Image {
        id: image
        anchors.fill: parent
        visible: !root.pictureFound && root.firstFound
        // Rendered at twice the box and mip-mapped down: a fixed 48 px source shrunk to a
        // 14 px bar icon is what made the logos look pixel-broken.
        sourceSize: Qt.size(Math.max(32, Math.ceil(root.width * 2)), Math.max(32, Math.ceil(root.height * 2)))
        smooth: true
        mipmap: true
        antialiasing: true
        fillMode: Image.PreserveAspectFit
        asynchronous: false
        source: !root.pictureFound && root.icon ? "image://appicon/" + encodeURIComponent(root.icon) : ""
    }
    Image {
        id: alt
        anchors.fill: parent
        visible: !root.pictureFound && !root.firstFound && root.altFound
        sourceSize: image.sourceSize
        smooth: true
        mipmap: true
        antialiasing: true
        fillMode: Image.PreserveAspectFit
        asynchronous: false
        source: !root.pictureFound && !root.firstFound && root.iconAlt ? "image://appicon/" + encodeURIComponent(root.iconAlt) : ""
    }
    Image {
        id: alt2
        anchors.fill: parent
        visible: !root.pictureFound && !root.firstFound && !root.altFound && root.alt2Found
        sourceSize: image.sourceSize
        smooth: true
        mipmap: true
        antialiasing: true
        fillMode: Image.PreserveAspectFit
        asynchronous: false
        source: !root.pictureFound && !root.firstFound && !root.altFound && root.iconAlt2 ? "image://appicon/" + encodeURIComponent(root.iconAlt2) : ""
    }
    Text {
        anchors.centerIn: parent
        visible: !root.found
        text: root.fallback.charAt(0).toUpperCase()
        color: root.ink
        font.pixelSize: DsTheme.textBody
        font.weight: Font.DemiBold
    }
}
