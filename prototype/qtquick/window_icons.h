#pragma once

#include <QDir>
#include <QFile>
#include <QHash>
#include <QStandardPaths>
#include <QString>
#include <QStringList>

// Finds the icon for a window from its WM_CLASS by reading desktop entries.
//
// A window class rarely equals the icon name ("Alacritty" -> "Alacritty" works,
// but "Navigator" -> "firefox" does not), so the desktop entries are read once:
// StartupWMClass, the file name and the executable name all map to the entry's
// Icon value. An unknown class falls back to its own lower-case name.
class WindowIconResolver {
public:
    static QString lookupKey(const QString &text) { return text.trimmed().toLower(); }

    // Fill the map from one desktop entry's text. Existing keys are kept, so
    // earlier (higher priority) directories win.
    void addEntry(const QString &fileBaseName, const QString &text) {
        QString icon;
        QString wmClass;
        QString exec;
        bool inEntry = false;
        const QStringList lines = text.split(QLatin1Char('\n'));
        for (const QString &raw : lines) {
            const QString line = raw.trimmed();
            if (line.startsWith(QLatin1Char('['))) {
                inEntry = (line == QLatin1String("[Desktop Entry]"));
                continue;
            }
            if (!inEntry)
                continue;
            if (line.startsWith(QLatin1String("Icon=")))
                icon = line.mid(5).trimmed();
            else if (line.startsWith(QLatin1String("StartupWMClass=")))
                wmClass = line.mid(15).trimmed();
            else if (line.startsWith(QLatin1String("Exec=")))
                exec = line.mid(5).trimmed();
        }
        if (icon.isEmpty())
            return;
        auto remember = [&](const QString &key) {
            const QString k = lookupKey(key);
            if (!k.isEmpty() && !m_icons.contains(k))
                m_icons.insert(k, icon);
        };
        remember(wmClass);
        remember(fileBaseName);
        // "org.kde.kate" is often reported as "kate".
        const int dot = fileBaseName.lastIndexOf(QLatin1Char('.'));
        if (dot >= 0)
            remember(fileBaseName.mid(dot + 1));
        // First word of Exec, without a path.
        const QString program = exec.section(QLatin1Char(' '), 0, 0);
        remember(program.section(QLatin1Char('/'), -1));
    }

    void load() {
        QStringList dirs;
        dirs << QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/applications");
        for (const QString &dir : QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation))
            if (!dirs.contains(dir))
                dirs << dir;
        for (const QString &dirPath : std::as_const(dirs)) {
            const QDir dir(dirPath);
            const QStringList files = dir.entryList({QStringLiteral("*.desktop")}, QDir::Files);
            for (const QString &file : files) {
                QFile handle(dir.filePath(file));
                if (!handle.open(QIODevice::ReadOnly))
                    continue;
                addEntry(file.chopped(8), QString::fromUtf8(handle.readAll()));
            }
        }
    }

    // The icon name or absolute path for a window class, or an empty string.
    QString iconFor(const QString &wmClass) const {
        const QString key = lookupKey(wmClass);
        if (key.isEmpty())
            return {};
        return m_icons.value(key, key);
    }

    qsizetype size() const { return m_icons.size(); }

private:
    QHash<QString, QString> m_icons;
};
