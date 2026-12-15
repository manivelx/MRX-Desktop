#pragma once

#include <QDir>
#include <QFile>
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
            bool found = QDir(QDir::homePath() + QStringLiteral("/.local/share/icons/MRX")).exists();
            if (found)
                QIcon::setThemeName(QStringLiteral("MRX"));
            for (const char *name : {"Papirus-Dark", "Papirus", "breeze-dark", "breeze", "Adwaita", "Numix-Circle",
                                     "Tela-circle-dark", "Colloid-dark", "elementary", "gnome"}) {
                if (!found && QDir(QStringLiteral("/usr/share/icons/") + QLatin1String(name)).exists()) {
                    QIcon::setThemeName(QLatin1String(name));
                    found = true;
                    break;
                }
            }
            // Any installed theme that actually carries application icons beats bare hicolor.
            if (!found) {
                const QDir root(QStringLiteral("/usr/share/icons"));
                for (const QString &theme : root.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
                    if (theme == QLatin1String("hicolor") || theme == QLatin1String("default"))
                        continue;
                    if (QFile::exists(root.filePath(theme + QStringLiteral("/index.theme"))) &&
                        (QDir(root.filePath(theme + QStringLiteral("/apps"))).exists() ||
                         QDir(root.filePath(theme + QStringLiteral("/48x48/apps"))).exists() ||
                         QDir(root.filePath(theme + QStringLiteral("/scalable/apps"))).exists())) {
                        QIcon::setThemeName(theme);
                        break;
                    }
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
            // Notifications name the sender ("MRX Connect"), icons are named "mrx-connect".
            const QString lower = name.toLower();
            QString dashed = lower, joined = lower;
            dashed.replace(QLatin1Char(' '), QLatin1Char('-'));
            joined.remove(QLatin1Char(' '));
            QIcon icon;
            for (const QString &candidate : {name, lower, dashed, joined}) {
                icon = QIcon::fromTheme(candidate);
                if (!icon.isNull())
                    break;
            }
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
