#include "audio_levels.h"

#include <QCoreApplication>
#include <cstdio>

static int failures = 0;
static void check(bool ok, const char *what) {
    if (!ok) { std::fprintf(stderr, "FAIL: %s\n", what); ++failures; }
}

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    const QVariantList frame = AudioLevels::parseFrame("0;50;100;250;x;\n");
    check(frame.size() == AudioLevels::bars, "frame has one value per bar");
    check(frame.at(1).toDouble() == 0.5 && frame.at(2).toDouble() == 1.0, "values are scaled");
    check(frame.at(3).toDouble() == 1.0, "values are clamped");
    check(frame.at(4).toDouble() == 0.0 && frame.at(5).toDouble() == 0.0, "bad and missing are zero");

    // Without cava on PATH, listening must be harmless.
    qputenv("PATH", "/nonexistent");
    AudioLevels levels;
    auto *who = new QObject;
    levels.listen(who, true);
    check(!levels.running() && levels.level() == 0, "no cava, no process");
    delete who;
    levels.listen(nullptr, true);
    return failures ? 1 : 0;
}
