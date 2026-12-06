#pragma once

#include <QByteArray>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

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
