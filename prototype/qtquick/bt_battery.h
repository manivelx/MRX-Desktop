#pragma once

#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

// One reading of the connected Bluetooth devices' batteries. The `bluetoothctl info`
// calls run in parallel and finish in any order, so each answer fills its own slot.
class BatteryRound {
public:
    BatteryRound(const QStringList &addresses, const QStringList &names)
        : addresses_(addresses), names_(names), battery_(addresses.size(), -1),
          answered_(addresses.size(), false), pending_(int(addresses.size())) {}

    // Takes the `info` text for device `index`. True when this answer completes the round.
    bool answer(int index, const QString &info) {
        if (index < 0 || index >= answered_.size() || answered_.at(index))
            return false;
        answered_[index] = true;
        battery_[index] = parse(info);
        return --pending_ == 0;
    }

    // [{name, address, battery}] in the order the devices were listed.
    QVariantList devices() const {
        QVariantList out;
        for (int i = 0; i < addresses_.size(); ++i)
            out.append(QVariantMap{{QStringLiteral("name"), names_.value(i)},
                                   {QStringLiteral("address"), addresses_.at(i)},
                                   {QStringLiteral("battery"), battery_.at(i)}});
        return out;
    }

    // "Battery Percentage: 0x50 (80)" gives 80; -1 when the device reports none.
    static int parse(const QString &info) {
        for (const QString &raw : info.split(QLatin1Char('\n'))) {
            const QString line = raw.trimmed();
            if (!line.startsWith(QStringLiteral("Battery Percentage:"))) continue;
            const int open = line.indexOf(QLatin1Char('(')), close = line.indexOf(QLatin1Char(')'));
            if (open > 0 && close > open)
                return line.mid(open + 1, close - open - 1).toInt();
        }
        return -1;
    }

private:
    QStringList addresses_, names_;
    QVector<int> battery_;
    QVector<bool> answered_;
    int pending_;
};

// Battery levels move slowly: read them often just after the connected set changes
// (a headset reports its level a few seconds late), then twice a minute.
class BatteryPoll {
public:
    bool due(const QStringList &addresses, qint64 nowMs) {
        if (addresses != addresses_) {
            addresses_ = addresses;
            changedAt_ = readAt_ = nowMs;
            return !addresses.isEmpty();
        }
        const bool settled = nowMs - changedAt_ >= 15000;
        if (addresses.isEmpty() || (settled && nowMs - readAt_ < 30000 - 500))
            return false;
        readAt_ = nowMs;
        return true;
    }

private:
    QStringList addresses_;
    qint64 changedAt_ = 0, readAt_ = 0;
};
