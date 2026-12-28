#include "notification_images.h"

#include <QBuffer>
#include <QCoreApplication>
#include <QDir>
#include <QTemporaryDir>
#include <cstdio>

static int failures = 0;
static void check(bool ok, const char *what) {
    if (!ok) { std::fprintf(stderr, "FAIL: %s\n", what); ++failures; }
}

static QByteArray raw(int w, int h, const QByteArray &pixels) {
    QByteArray out("MRXRGBA1");
    for (int v : {w, h}) {
        out.append(char(v & 0xff)); out.append(char((v >> 8) & 0xff));
        out.append(char((v >> 16) & 0xff)); out.append(char((v >> 24) & 0xff));
    }
    return out + pixels;
}

static QByteArray png(int side, const QColor &colour) {
    QImage image(side, side, QImage::Format_ARGB32);
    image.fill(colour);
    QByteArray bytes;
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::WriteOnly);
    image.save(&buffer, "PNG");
    return bytes;
}

static void write(const QString &path, const QByteArray &bytes) {
    QFile file(path);
    if (file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        file.write(bytes);
}

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);

    // Raw pixels from image-data: RGBA in, the same colours out.
    QString why;
    QImage red = NotificationImages::decode(raw(1, 2, QByteArray("\xff\x00\x00\xff\x00\xff\x00\xff", 8)), &why);
    check(!red.isNull() && red.width() == 1 && red.height() == 2, "raw picture decodes");
    check(red.pixelColor(0, 0) == QColor(255, 0, 0) && red.pixelColor(0, 1) == QColor(0, 255, 0), "raw colours survive");
    check(NotificationImages::decode(raw(1, 2, QByteArray(7, 0)), &why).isNull() && !why.isEmpty(), "short raw picture is refused");
    check(NotificationImages::decode(raw(0, 2, QByteArray()), &why).isNull(), "zero-sized raw picture is refused");
    check(NotificationImages::decode(raw(513, 1, QByteArray(513 * 4, 0)), &why).isNull(), "oversized raw picture is refused");
    check(NotificationImages::decode(QByteArray("MRXRGB"), &why).isNull(), "cut-short header is refused");
    check(NotificationImages::decode(QByteArray("not a picture"), &why).isNull() && !why.isEmpty(), "garbage is refused with a reason");
    check(NotificationImages::decode(QByteArray(), &why).isNull(), "empty is refused");

    // Large pictures are shrunk, keeping the aspect ratio.
    QImage big = NotificationImages::decode(png(400, Qt::blue));
    check(big.width() == NotificationImages::maxSide && big.height() == NotificationImages::maxSide, "large pictures are scaled down");

    QTemporaryDir dir;
    check(dir.isValid(), "temp dir");
    auto &cache = NotificationImages::instance();
    cache.clear();
    const QString file = dir.filePath("7");
    write(file, png(32, Qt::green));
    const QString first = cache.ensure(7, file);
    check(!first.isEmpty() && first.startsWith("7-"), "ensure returns a key");
    check(!cache.image(7).isNull(), "picture is cached");
    check(cache.ensure(7, file) == first, "an unchanged file keeps its key");

    // The sender's/WM's file vanishing must not lose the picture.
    QFile::remove(file);
    check(cache.ensure(7, file) == first && !cache.image(7).isNull(), "picture outlives its file");

    // A replacement with a different picture gets a new key.
    write(file, png(48, Qt::red));
    const QString second = cache.ensure(7, file);
    check(!second.isEmpty() && second != first, "a changed picture gets a new key");
    check(cache.image(7).pixelColor(0, 0) == QColor(255, 0, 0), "and shows the new picture");

    // Nothing to read, nothing cached.
    check(cache.ensure(8, dir.filePath("missing")).isEmpty() && cache.image(8).isNull(), "missing file gives no picture");
    check(cache.ensure(9, QString()).isEmpty(), "no path gives no picture");

    // A bad file is remembered, not retried, and gives no key.
    const QString bad = dir.filePath("10");
    write(bad, QByteArray("garbage"));
    check(cache.ensure(10, bad).isEmpty() && cache.image(10).isNull(), "unreadable picture gives no key");

    // The cache is bounded.
    cache.clear();
    for (quint32 id = 100; id < 100 + NotificationImages::maxEntries + 10; ++id) {
        const QString path = dir.filePath(QString::number(id));
        write(path, png(8, Qt::white));
        cache.ensure(id, path);
    }
    check(cache.size() == NotificationImages::maxEntries, "cache is bounded");
    check(cache.image(100).isNull() && !cache.image(100 + NotificationImages::maxEntries + 9).isNull(), "oldest picture is dropped first");
    return failures ? 1 : 0;
}
