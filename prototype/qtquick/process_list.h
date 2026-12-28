#pragma once

#include <QByteArray>
#include <QFile>
#include <QHash>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>

// Turns the output of `ps -eo pid=,pcpu=,pmem=,comm= --sort=-pcpu` into rows
// for the process panel. Lines that do not parse are skipped.
inline QVariantList parseProcessList(const QByteArray &output, int limit = 12) {
    QVariantList rows;
    const QList<QByteArray> lines = output.split('\n');
    for (const QByteArray &raw : lines) {
        if (rows.size() >= limit)
            break;
        const QString line = QString::fromUtf8(raw).trimmed();
        const QStringList parts = line.split(QLatin1Char(' '), Qt::SkipEmptyParts);
        if (parts.size() < 4)
            continue;
        bool pidOk = false, cpuOk = false, memOk = false;
        const int pid = parts.at(0).toInt(&pidOk);
        const double cpu = parts.at(1).toDouble(&cpuOk);
        const double mem = parts.at(2).toDouble(&memOk);
        if (!pidOk || !cpuOk || !memOk || pid <= 1)
            continue;
        rows.append(QVariantMap{{QStringLiteral("pid"), pid},
                                {QStringLiteral("cpu"), cpu},
                                {QStringLiteral("mem"), mem},
                                {QStringLiteral("name"), parts.mid(3).join(QLatin1Char(' '))}});
    }
    return rows;
}

// ps reports CPU time divided by the process's whole lifetime, which is not what the
// process is doing now (a browser opened hours ago keeps its busy start for ever).
// This measures the CPU used since the previous refresh, as a share of the whole
// machine, which is the same scale as the CPU bar.

// utime + stime in clock ticks from the text of /proc/<pid>/stat; -1 when it cannot be read.
inline qint64 parseStatTicks(const QByteArray &stat) {
    const int close = stat.lastIndexOf(')');   // the name may hold spaces and brackets
    if (close < 0)
        return -1;
    const QList<QByteArray> f = stat.mid(close + 1).trimmed().split(' ');
    bool a = false, b = false;
    const qint64 user = f.value(11).toLongLong(&a);
    const qint64 sys = f.value(12).toLongLong(&b);
    return (a && b) ? user + sys : -1;
}

// Sum of every CPU time counter on the first line of /proc/stat.
inline qint64 parseTotalTicks(const QByteArray &procStat) {
    const QList<QByteArray> f = procStat.left(procStat.indexOf('\n')).simplified().split(' ');
    if (f.size() < 5 || f.at(0) != "cpu")
        return -1;
    qint64 total = 0;
    for (int i = 1; i < f.size(); ++i)
        total += f.at(i).toLongLong();
    return total;
}

class ProcessCpu {
public:
    // Replace each row's "cpu" with the share used since the last call and sort by it.
    // The first call has nothing to compare with, so every share is 0.
    QVariantList measure(QVariantList rows, int limit = 12) {
        QFile file(QStringLiteral("/proc/stat"));
        const qint64 total = file.open(QIODevice::ReadOnly) ? parseTotalTicks(file.read(512)) : -1;
        QHash<int, qint64> now;
        const qint64 span = total - lastTotal_;
        for (QVariant &row : rows) {
            QVariantMap m = row.toMap();
            const int pid = m.value(QStringLiteral("pid")).toInt();
            QFile stat(QStringLiteral("/proc/%1/stat").arg(pid));
            const qint64 ticks = stat.open(QIODevice::ReadOnly) ? parseStatTicks(stat.read(1024)) : -1;
            double share = 0;
            if (ticks >= 0) {
                now.insert(pid, ticks);
                if (lastTotal_ > 0 && span > 0 && last_.contains(pid))
                    share = qBound(0.0, 100.0 * double(ticks - last_.value(pid)) / double(span), 100.0);
            }
            m.insert(QStringLiteral("cpu"), share);
            row = m;
        }
        last_ = now;
        lastTotal_ = total;
        std::stable_sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value(QStringLiteral("cpu")).toDouble() > b.toMap().value(QStringLiteral("cpu")).toDouble();
        });
        while (rows.size() > limit)
            rows.removeLast();
        return rows;
    }

private:
    QHash<int, qint64> last_;
    qint64 lastTotal_ = 0;
};
