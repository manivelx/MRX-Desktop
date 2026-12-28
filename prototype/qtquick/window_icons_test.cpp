#include "window_icons.h"

#include <QCoreApplication>
#include <cstdio>

static int failures = 0;
static void expect(const QString &got, const QString &want, const char *what) {
    if (got != want) {
        std::fprintf(stderr, "FAIL %s: got '%s' want '%s'\n", what, qPrintable(got), qPrintable(want));
        ++failures;
    }
}

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    WindowIconResolver icons;
    icons.addEntry(QStringLiteral("firefox"),
                   QStringLiteral("[Desktop Entry]\nName=Firefox\nExec=/usr/lib/firefox/firefox %u\n"
                                  "Icon=firefox\nStartupWMClass=Navigator\n"));
    icons.addEntry(QStringLiteral("org.kde.kate"),
                   QStringLiteral("[Desktop Entry]\nName=Kate\nExec=kate %U\nIcon=kate\n"
                                  "[Desktop Action new]\nIcon=ignored\n"));
    icons.addEntry(QStringLiteral("Alacritty"),
                   QStringLiteral("[Desktop Entry]\nName=Alacritty\nExec=alacritty\nIcon=Alacritty\n"));
    // A later entry never replaces an earlier one with the same key.
    icons.addEntry(QStringLiteral("kate-other"),
                   QStringLiteral("[Desktop Entry]\nExec=kate\nIcon=other\n"));

    expect(icons.iconFor(QStringLiteral("Navigator")), QStringLiteral("firefox"), "StartupWMClass");
    expect(icons.iconFor(QStringLiteral("firefox")), QStringLiteral("firefox"), "file name");
    expect(icons.iconFor(QStringLiteral("kate")), QStringLiteral("kate"), "last segment of reverse-DNS id");
    expect(icons.iconFor(QStringLiteral("org.kde.kate")), QStringLiteral("kate"), "reverse-DNS id");
    expect(icons.iconFor(QStringLiteral("alacritty")), QStringLiteral("Alacritty"), "case-insensitive class");
    expect(icons.iconFor(QStringLiteral("SomethingNew")), QStringLiteral("somethingnew"), "unknown class falls back to itself");
    expect(icons.iconFor(QString()), QString(), "empty class");
    if (failures == 0)
        std::printf("PASS: window icon resolver\n");
    return failures == 0 ? 0 : 1;
}
