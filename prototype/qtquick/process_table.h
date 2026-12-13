#pragma once

#include "process_list.h"

#include <QByteArray>
#include <QDateTime>
#include <QFile>
#include <QHash>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>
#include <unistd.h>

// The Processes page: every process on the machine grouped by name, with the CPU each group
// used since the last refresh (100 = one full core), its resident memory, and whether the user
// may end it (their own programs) or it belongs to the session or the system.
class ProcessTable {
public:
    QVariantMap build(const QByteArray &psOutput) {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        const double seconds = lastMs_ > 0 ? double(now - lastMs_) / 1000.0 : 0.0;
        const double hz = double(sysconf(_SC_CLK_TCK));
        struct Group {
            QString name, kind;
            int count = 0;
            double cpu = 0, rssKb = 0;
            QVariantList pids;
        };
        QHash<QString, Group> groups;
        QHash<int, qint64> ticks;
        const uid_t self = getuid();
        for (const QByteArray &raw : psOutput.split('\n')) {
            const QStringList f = QString::fromUtf8(raw).trimmed().split(QLatin1Char(' '), Qt::SkipEmptyParts);
            if (f.size() < 4)
                continue;
            bool a = false, b = false, c = false;
            const int pid = f.at(0).toInt(&a);
            const uint uid = f.at(1).toUInt(&b);
            const double rss = f.at(2).toDouble(&c);
            if (!a || !b || !c || pid <= 1)
                continue;
            const QString name = f.mid(3).join(QLatin1Char(' '));
            QFile stat(QStringLiteral("/proc/%1/stat").arg(pid));
            qint64 t = -1;
            if (stat.open(QIODevice::ReadOnly))
                t = parseStatTicks(stat.readAll());
            double cpu = 0;
            if (t >= 0) {
                ticks.insert(pid, t);
                const auto it = previous_.constFind(pid);
                if (seconds > 0 && it != previous_.constEnd() && t >= it.value())
                    cpu = double(t - it.value()) / hz / seconds * 100.0;
            }
            QString kind = QStringLiteral("user");
            if (uid != self)
                kind = QStringLiteral("system");
            else if (isSession(name))
                kind = QStringLiteral("session");
            Group &g = groups[name + QLatin1Char('|') + kind];
            g.name = name;
            g.kind = kind;
            g.count += 1;
            g.cpu += cpu;
            g.rssKb += rss;
            g.pids.append(pid);
        }
        previous_ = ticks;
        lastMs_ = now;

        QVariantList rows;
        for (const Group &g : std::as_const(groups))
            rows.append(QVariantMap{{QStringLiteral("name"), g.name},
                                    {QStringLiteral("kind"), g.kind},
                                    {QStringLiteral("count"), g.count},
                                    {QStringLiteral("cpu"), g.cpu},
                                    {QStringLiteral("memMb"), g.rssKb / 1024.0},
                                    {QStringLiteral("pids"), g.pids}});
        double total = 0, available = 0;
        QFile mem(QStringLiteral("/proc/meminfo"));
        if (mem.open(QIODevice::ReadOnly)) {
            for (const QByteArray &line : mem.readAll().split('\n')) {
                const QList<QByteArray> p = line.simplified().split(' ');
                if (p.size() < 2)
                    continue;
                if (p.at(0) == "MemTotal:")
                    total = p.at(1).toDouble() / 1024.0;
                else if (p.at(0) == "MemAvailable:")
                    available = p.at(1).toDouble() / 1024.0;
            }
        }
        return QVariantMap{{QStringLiteral("rows"), rows},
                           {QStringLiteral("totalMb"), total},
                           {QStringLiteral("usedMb"), total - available},
                           {QStringLiteral("cores"), int(sysconf(_SC_NPROCESSORS_ONLN))}};
    }

    // Programs that keep the desktop itself running; ending them ends the session.
    static bool isSession(const QString &name) {
        static const QSet<QString> names = {
            QStringLiteral("mrx-wm"),        QStringLiteral("mrx-qtquick-p"), QStringLiteral("mrx-qtquick-probe"),
            QStringLiteral("mrx-session"),   QStringLiteral("Xorg"),          QStringLiteral("dbus-daemon"),
            QStringLiteral("dbus-broker"),   QStringLiteral("pipewire"),      QStringLiteral("pipewire-pulse"),
            QStringLiteral("wireplumber"),   QStringLiteral("systemd"),       QStringLiteral("(sd-pam)"),
            QStringLiteral("xdg-desktop-por"), QStringLiteral("xdg-document-po"), QStringLiteral("xdg-permission-"),
            QStringLiteral("at-spi-bus-laun"), QStringLiteral("at-spi2-registr"), QStringLiteral("gnome-keyring-d"),
            QStringLiteral("polkit-gnome-au"), QStringLiteral("mrx-lock")};
        return names.contains(name) || name.startsWith(QStringLiteral("gvfs"));
    }

private:
    QHash<int, qint64> previous_;
    qint64 lastMs_ = 0;
};
