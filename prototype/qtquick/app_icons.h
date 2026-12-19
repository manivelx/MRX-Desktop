#pragma once

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QStandardPaths>
#include <QTextStream>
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

    // Applications name themselves loosely ("Chromium", "Google Chrome", "org.mozilla.firefox").
    // The desktop entries know the real icon: match the sender's name, the entry's file name,
    // its window class or the program it runs. Read once, on first use.
    static QString iconFromDesktopEntries(const QString &name) {
        static const QHash<QString, QString> table = [] {
            QHash<QString, QString> map;
            auto simple = [](QString text) {
                text = text.toLower();
                text.remove(QLatin1Char(' '));
                text.remove(QLatin1Char('-'));
                text.remove(QLatin1Char('_'));
                return text;
            };
            QStringList dirs = QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation);
            for (const QString &dirPath : std::as_const(dirs)) {
                const QFileInfoList files = QDir(dirPath).entryInfoList({QStringLiteral("*.desktop")}, QDir::Files);
                for (const QFileInfo &info : files) {
                    QFile file(info.filePath());
                    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
                        continue;
                    QTextStream in(&file);
                    QString icon, entryName, wmClass, exec;
                    bool inEntry = false;
                    while (!in.atEnd()) {
                        const QString line = in.readLine().trimmed();
                        if (line.startsWith(QLatin1Char('['))) { inEntry = line == QStringLiteral("[Desktop Entry]"); continue; }
                        if (!inEntry) continue;
                        if (icon.isEmpty() && line.startsWith(QStringLiteral("Icon="))) icon = line.mid(5);
                        else if (entryName.isEmpty() && line.startsWith(QStringLiteral("Name="))) entryName = line.mid(5);
                        else if (line.startsWith(QStringLiteral("StartupWMClass="))) wmClass = line.mid(15);
                        else if (exec.isEmpty() && line.startsWith(QStringLiteral("Exec="))) exec = line.mid(5);
                    }
                    if (icon.isEmpty())
                        continue;
                    const QString program = QFileInfo(exec.section(QLatin1Char(' '), 0, 0)).fileName();
                    for (const QString &key : {entryName, wmClass, program, info.completeBaseName(),
                                               info.completeBaseName().section(QLatin1Char('.'), -1)})
                        if (!key.isEmpty() && !map.contains(simple(key)))
                            map.insert(simple(key), icon);
                }
            }
            return map;
        }();
        QString key = name.toLower();
        key.remove(QLatin1Char(' ')); key.remove(QLatin1Char('-')); key.remove(QLatin1Char('_'));
        return table.value(key);
    }

    // A plain look in the hicolor folders and /usr/share/pixmaps, for icons the theme lookup missed
    // (a browser's own icon is often only there).
    static QString iconFile(const QString &name) {
        if (name.isEmpty() || name.contains(QLatin1Char('/')))
            return {};
        const QStringList dirs = {QStringLiteral("256x256"), QStringLiteral("128x128"), QStringLiteral("96x96"),
                                  QStringLiteral("64x64"), QStringLiteral("48x48"), QStringLiteral("scalable")};
        for (const QString &dir : dirs)
            for (const QString &ext : {QStringLiteral(".png"), QStringLiteral(".svg")}) {
                const QString path = QStringLiteral("/usr/share/icons/hicolor/") + dir + QStringLiteral("/apps/") + name + ext;
                if (QFile::exists(path))
                    return path;
            }
        for (const QString &ext : {QStringLiteral(".png"), QStringLiteral(".svg"), QStringLiteral(".xpm")}) {
            const QString path = QStringLiteral("/usr/share/pixmaps/") + name + ext;
            if (QFile::exists(path))
                return path;
        }
        return {};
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
            if (pixmap.isNull()) {
                // Browsers introduce themselves loosely: try the usual icon names for them.
                QStringList names = {name, lower, dashed, joined};
                if (lower.contains(QStringLiteral("chrom")))
                    names << QStringLiteral("chromium") << QStringLiteral("chromium-browser")
                          << QStringLiteral("google-chrome") << QStringLiteral("chrome");
                for (const QString &candidate : std::as_const(names)) {
                    const QString file = iconFile(candidate);
                    if (!file.isEmpty() && pixmap.load(file)) {
                        pixmap = pixmap.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                        break;
                    }
                }
            }
            if (pixmap.isNull()) {
                const QString entryIcon = iconFromDesktopEntries(name);
                if (entryIcon.startsWith(QLatin1Char('/'))) {
                    if (pixmap.load(entryIcon))
                        pixmap = pixmap.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                } else if (!entryIcon.isEmpty()) {
                    pixmap = QIcon::fromTheme(entryIcon).pixmap(target);
                    const QString file = pixmap.isNull() ? iconFile(entryIcon) : QString();
                    if (!file.isEmpty() && pixmap.load(file))
                        pixmap = pixmap.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                }
            }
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
