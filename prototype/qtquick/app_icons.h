#pragma once

#include <QDir>
#include <QIcon>
#include <QQuickImageProvider>

// "image://appicon/<name>" looks a desktop-entry icon up in the icon theme.
// A missing icon gives a 1x1 transparent image; QML then draws a letter.
class AppIconProvider final : public QQuickImageProvider {
public:
    AppIconProvider() : QQuickImageProvider(QQuickImageProvider::Pixmap) {}

    // Without a desktop's platform plugin Qt may not know which theme to use.
    static void chooseTheme() {
        const QString chosen = qEnvironmentVariable("MRX_ICON_THEME");
        if (!chosen.isEmpty()) {
            QIcon::setThemeName(chosen);
        } else if (QIcon::themeName().isEmpty() ||
                   QIcon::themeName() == QStringLiteral("hicolor")) {
            for (const char *name : {"Papirus-Dark", "breeze-dark", "Adwaita"}) {
                if (QDir(QStringLiteral("/usr/share/icons/") + QLatin1String(name)).exists()) {
                    QIcon::setThemeName(QLatin1String(name));
                    break;
                }
            }
        }
        QIcon::setFallbackThemeName(QStringLiteral("hicolor"));
        QIcon::setFallbackSearchPaths({QStringLiteral("/usr/share/pixmaps")});
    }

    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requested) override {
        const QSize target = requested.isValid() ? requested : QSize(48, 48);
        const QString name = QString::fromUtf8(QByteArray::fromPercentEncoding(id.toUtf8()));
        QPixmap pixmap;
        if (name.startsWith(QLatin1Char('/'))) {
            if (pixmap.load(name))
                pixmap = pixmap.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        } else if (!name.isEmpty()) {
            QIcon icon = QIcon::fromTheme(name);
            if (icon.isNull())
                icon = QIcon::fromTheme(name.toLower());
            pixmap = icon.pixmap(target);
        }
        if (pixmap.isNull()) {
            pixmap = QPixmap(1, 1);
            pixmap.fill(Qt::transparent);
        }
        if (size)
            *size = pixmap.size();
        return pixmap;
    }
};
