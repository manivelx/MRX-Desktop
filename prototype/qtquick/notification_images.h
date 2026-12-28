#pragma once

#include <QByteArray>
#include <QDebug>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QImage>
#include <QList>
#include <QMutex>
#include <QMutexLocker>
#include <QString>
#include <QtEndian>

// Pictures that came with notifications (Chromium's logo and page icon, an avatar, a screenshot).
//
// The window manager reads the sender's picture while it handles the notification and keeps a
// copy for a few seconds in $XDG_RUNTIME_DIR (RAM, never the SSD). The shell decodes that copy
// as soon as the notification shows up in a snapshot and keeps the decoded image here, in
// memory, so a card (and the notification centre's history) never depends on a file that can
// vanish. The cache is bounded; an evicted picture simply falls back to the icon lookup.
class NotificationImages {
public:
    static constexpr int maxEntries = 64;       // the history keeps 50, the pop-ups 5
    static constexpr int maxSide = 128;         // cards show 26 to 36 px
    static constexpr qint64 maxFileBytes = 4 * 1024 * 1024;

    static NotificationImages &instance() {
        static NotificationImages cache;
        return cache;
    }

    // A raw RGBA container from the window manager (magic, width, height, pixels), or any
    // format Qt reads. A null image comes with the reason in `why`.
    static QImage decode(const QByteArray &bytes, QString *why = nullptr) {
        auto fail = [why](const QString &reason) {
            if (why)
                *why = reason;
            return QImage();
        };
        if (bytes.isEmpty())
            return fail(QStringLiteral("empty"));
        QImage image;
        if (bytes.startsWith("MRXRGBA1")) {
            if (bytes.size() < 16)
                return fail(QStringLiteral("raw picture header is cut short"));
            const auto *p = reinterpret_cast<const uchar *>(bytes.constData());
            const quint32 w = qFromLittleEndian<quint32>(p + 8);
            const quint32 h = qFromLittleEndian<quint32>(p + 12);
            if (w == 0 || h == 0 || w > 512 || h > 512)
                return fail(QStringLiteral("raw picture size is not supported"));
            if (static_cast<quint64>(bytes.size()) != 16 + static_cast<quint64>(w) * h * 4)
                return fail(QStringLiteral("raw picture length does not match its size"));
            image = QImage(p + 16, static_cast<int>(w), static_cast<int>(h),
                           static_cast<int>(w) * 4, QImage::Format_RGBA8888)
                        .copy();
        } else {
            image = QImage::fromData(bytes);
            if (image.isNull())
                return fail(QStringLiteral("not a picture Qt can read"));
        }
        if (image.width() > maxSide || image.height() > maxSide)
            image = image.scaled(maxSide, maxSide, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        return image.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    }

    // Make sure the picture at `path` is decoded and cached for notification `id`. Returns the
    // key for the image URL ("<id>-<generation>", new whenever the picture changed), or an
    // empty string when there is no usable picture. A file that has vanished since it was
    // decoded is fine: the cached image stays.
    QString ensure(quint32 id, const QString &path) {
        if (path.isEmpty())
            return {};
        const QFileInfo info(path);
        const bool exists = info.exists();
        const QString signature = QString::number(info.size()) + QLatin1Char(':')
                                  + QString::number(info.lastModified().toMSecsSinceEpoch());
        {
            QMutexLocker lock(&mutex_);
            const auto it = entries_.constFind(id);
            if (it != entries_.constEnd() && (!exists || it->signature == signature))
                return it->image.isNull() ? QString() : key(id, it->generation);
        }
        if (!exists)
            return {};
        QString why;
        QImage image;
        if (info.size() > maxFileBytes) {
            why = QStringLiteral("larger than the limit");
        } else {
            QFile file(path);
            if (file.open(QIODevice::ReadOnly))
                image = decode(file.read(maxFileBytes), &why);
            else
                why = file.errorString();
        }
        if (image.isNull())
            qWarning().noquote() << "[MRX-NOTIFY] picture not used:" << path << "-" << why;
        QMutexLocker lock(&mutex_);
        Entry &entry = entries_[id];
        entry.image = image; // a failure is remembered too, so it is not retried every snapshot
        entry.signature = signature;
        entry.generation = ++generation_;
        order_.removeAll(id);
        order_.append(id);
        while (order_.size() > maxEntries)
            entries_.remove(order_.takeFirst());
        return image.isNull() ? QString() : key(id, entry.generation);
    }

    QImage image(quint32 id) const {
        QMutexLocker lock(&mutex_);
        const auto it = entries_.constFind(id);
        return it == entries_.constEnd() ? QImage() : it->image;
    }

    int size() const {
        QMutexLocker lock(&mutex_);
        return static_cast<int>(entries_.size());
    }

    void clear() {
        QMutexLocker lock(&mutex_);
        entries_.clear();
        order_.clear();
    }

private:
    struct Entry {
        QImage image;
        QString signature;
        int generation = 0;
    };
    static QString key(quint32 id, int generation) {
        return QString::number(id) + QLatin1Char('-') + QString::number(generation);
    }

    mutable QMutex mutex_;
    QHash<quint32, Entry> entries_;
    QList<quint32> order_; // oldest first
    int generation_ = 0;
};
