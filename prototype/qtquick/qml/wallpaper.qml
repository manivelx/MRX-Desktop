import QtQuick

// One per monitor. Decoded at monitor size to bound memory use.
Image {
    asynchronous: true
    cache: false
    fillMode: Image.PreserveAspectCrop
    sourceSize: Qt.size(width, height)
}
