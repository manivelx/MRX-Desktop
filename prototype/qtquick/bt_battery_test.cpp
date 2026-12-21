#include "bt_battery.h"

#include <cstdio>

static int failures = 0;
#define CHECK(x) do { if (!(x)) { std::fprintf(stderr, "failed: %s (line %d)\n", #x, __LINE__); ++failures; } } while (0)

int main() {
    const QString info = QStringLiteral("Device AA\n\tBattery Percentage: 0x50 (80)\n");
    CHECK(BatteryRound::parse(info) == 80);
    CHECK(BatteryRound::parse(QStringLiteral("Device AA\n")) == -1);

    // The last device answers first: nothing may be lost.
    BatteryRound round({QStringLiteral("AA"), QStringLiteral("BB")}, {QStringLiteral("Buds"), QStringLiteral("Mouse")});
    CHECK(!round.answer(1, QString()));
    CHECK(!round.answer(1, info)); // a repeated answer is ignored
    CHECK(round.answer(0, info));
    const QVariantList devices = round.devices();
    CHECK(devices.size() == 2);
    CHECK(devices.at(0).toMap().value(QStringLiteral("name")).toString() == QLatin1String("Buds"));
    CHECK(devices.at(0).toMap().value(QStringLiteral("battery")).toInt() == 80);
    CHECK(devices.at(1).toMap().value(QStringLiteral("battery")).toInt() == -1);

    BatteryPoll poll;
    const QStringList one{QStringLiteral("AA")}, two{QStringLiteral("AA"), QStringLiteral("BB")};
    CHECK(poll.due(one, 0));
    CHECK(poll.due(one, 3000));       // still fresh
    CHECK(!poll.due(one, 18000));     // settled
    CHECK(poll.due(one, 33000));      // half a minute after the last read
    CHECK(!poll.due(one, 36000));
    CHECK(poll.due(two, 39000));      // a new device is read at once
    CHECK(!poll.due({}, 42000));
    CHECK(poll.due(two, 45000));      // reconnecting counts as a change
    return failures == 0 ? 0 : 1;
}
