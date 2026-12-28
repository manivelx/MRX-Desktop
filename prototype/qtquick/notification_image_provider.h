#pragma once

#include "notification_images.h"

#include <QQuickImageProvider>

// image://notifimg/<id>-<generation>: the picture a notification came with, from memory.
// An unknown or evicted picture is a 1x1 transparent image, which DsAppIcon treats as "not
// found" and moves on to the icon theme.
class NotificationImageProvider : public QQuickImageProvider {
public:
    NotificationImageProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override {
        bool ok = false;
        const quint32 notification = id.section(QLatin1Char('-'), 0, 0).toUInt(&ok);
        QImage image = ok ? NotificationImages::instance().image(notification) : QImage();
        if (image.isNull()) {
            image = QImage(1, 1, QImage::Format_ARGB32_Premultiplied);
            image.fill(Qt::transparent);
        } else if (requested.width() > 0 && requested.height() > 0
                   && (requested.width() < image.width() || requested.height() < image.height())) {
            image = image.scaled(requested, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        }
        if (size)
            *size = image.size();
        return image;
    }
};
