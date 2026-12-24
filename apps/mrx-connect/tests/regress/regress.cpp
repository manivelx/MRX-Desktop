#include "camera.h"
#include "fileops.h"
#include "screen.h"
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QtCore>
#include <cstdio>
#include <map>

static std::map<std::string, void (*)()> &cases() { static std::map<std::string, void (*)()> c; return c; }
struct Add { Add(const char *n, void (*f)()) { cases()[n] = f; } };
#define CASE(name) static void name(); static const Add add_##name(#name, name); static void name()
static int failures = 0;
static void check(bool ok, const char *what) { if (!ok) { printf("  %s\n", what); fflush(stdout); ++failures; } }
static void wait(int ms) { QEventLoop l; QTimer::singleShot(ms, &l, &QEventLoop::quit); l.exec(); }
static bool writeFile(const QString &path, const QByteArray &data) { QFile f(path); return f.open(QIODevice::WriteOnly) && f.write(data) == data.size(); }

static QString fakeLog() { QFile f(qEnvironmentVariable("FAKE_LOG")); return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString(); }

// Loads one of the app's own QML files with the given objects as its context.
static QQuickItem *loadQml(QQmlEngine &engine, const char *file, std::initializer_list<std::pair<const char *, QObject *>> context)
{
    for (const auto &c : context) engine.rootContext()->setContextProperty(QString::fromLatin1(c.first), c.second);
    QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(APP_DIR "/qml/") + QString::fromLatin1(file)));
    auto *item = qobject_cast<QQuickItem *>(component.create());
    if (!item) printf("  %s\n", qPrintable(component.errorString()));
    return item;
}
static QQuickItem *findItem(QQuickItem *root, const std::function<bool(QQuickItem *)> &match)
{
    if (match(root)) return root;
    for (QQuickItem *child : root->childItems()) if (QQuickItem *found = findItem(child, match)) return found;
    return nullptr;
}

CASE(new_folder_during_a_copy)
{
    QTemporaryDir d;
    QDir(d.path()).mkdir(QStringLiteral("phone"));
    writeFile(d.path() + "/a", "x");
    FileOps o;
    o.setRoot(d.path() + "/phone");
    o.copy({d.path() + "/a"}, d.path() + "/phone");
    wait(200);
    check(o.busy(), "the copy did not start");
    o.mkdir(d.path() + "/phone", QStringLiteral("n"));   // Enter in the name prompt
    o.rename(d.path() + "/phone", QStringLiteral("m"));
    check(o.busy(), "the running copy was marked finished");
    wait(2000);
}

CASE(stop_cancels_a_pending_start_or_restart)
{
    PhoneCamera c;
    c.setVirtualCam(false);
    c.start(QStringLiteral("FAKE"));
    wait(600);
    c.setSize(QStringLiteral("640x480"));
    wait(850);                       // the old stream is stopping, the new one not yet started
    c.stop();
    wait(2000);
    check(!c.running(), "the camera came back after Stop during a restart");
    c.start(QStringLiteral("FAKE"));
    wait(600);
    c.setSize(QStringLiteral("1920x1080"));
    wait(2500);
    check(c.running(), "a settings change turned the camera off");
    c.setSize(QStringLiteral("640x480"));
    wait(750);                       // the old stream is on its way out
    c.setSize(QStringLiteral("1280x720"));
    wait(2500);
    check(c.running(), "a second change during a restart turned the camera off");
    c.stop();
    wait(600);
    c.stop();
    wait(600);
    c.startAuto();
    c.command(QStringLiteral("stop"));
    wait(1000);
    check(!c.running(), "the camera started although Stop followed");
    c.stop();
    PhoneMirror m;
    m.start(QStringLiteral("FAKE"));
    m.stop();
    wait(1500);
    check(!m.running(), "the mirror started although Stop followed");
    m.stop();
    wait(600);
}

CASE(secrets_stay_off_command_lines)
{
    PhoneMirror m;
    m.pairWireless(QStringLiteral("10.0.0.2:37000"), QStringLiteral("123456"));
    m.adbType(QStringLiteral("hunter2 secret"));
    m.openUrlOnPhone(QStringLiteral("https://10.0.0.1:8443/t/vnc.html#password=ABCD2345"));
    wait(2000);
    const QString log = fakeLog();
    int sent = 0;
    for (const QString &line : log.split('\n')) {
        const bool secret = line.contains("123456") || line.contains("hunter2") || line.contains("ABCD2345");
        if (!secret) continue;
        check(line.startsWith("stdin: "), "a secret was on adb's command line");
        ++sent;
    }
    check(sent == 3, "the secrets did not reach adb");
}

CASE(network_watch_stays_off_after_disabling)
{
    NetWatch n;
    wait(2000);                      // the first poll is waiting for dumpsys
    n.setEnabled(false);
    wait(1500);
    check(!n.live() && n.generation().isEmpty(), "a late reply showed a reading although the watch is off");
}

CASE(file_list_errors_and_order)
{
    AdbFiles a;
    a.list(QStringLiteral("GONE"), QStringLiteral("/sdcard"));
    wait(600);
    check(a.entries().isEmpty(), "adb's error message was listed as a file");
    a.list(QStringLiteral("FAKE"), QStringLiteral("/slow"));
    a.list(QStringLiteral("FAKE"), QStringLiteral("/fast"));
    wait(1800);
    check(a.path() == QStringLiteral("/fast"), "an older, slower listing replaced the newer one");
}

CASE(input_reaches_the_phone_in_order)
{
    PhoneMirror m;
    m.adbType(QStringLiteral("hello"));
    wait(100);
    m.adbKey(66);
    wait(2000);
    QStringList done;
    for (const QString &line : fakeLog().split('\n')) if (line.startsWith("done ")) done << line;
    check(done == QStringList({QStringLiteral("done text"), QStringLiteral("done key")}), "Enter overtook the typed text");
}

CASE(hotspot_name_survives_unrelated_changes)
{
    PhoneMirror m;
    m.setTrustedSsid(QStringLiteral("home"));
    QQmlEngine engine;
    QQuickItem *page = loadQml(engine, "ScreenPage.qml", {{"Mirror", &m}});
    QQuickItem *field = page ? findItem(page, [](QQuickItem *i) { return i->property("placeholder").toString().startsWith("Hotspot name"); }) : nullptr;
    check(field, "the hotspot name field was not found");
    if (!field) return;
    check(field->property("text").toString() == "home", "the field does not show the saved name");
    field->setProperty("text", QStringLiteral("typing"));
    m.setKeyMethod(QStringLiteral("adb"));   // any other change of the phone mirror
    check(field->property("text").toString() == "typing", "an unrelated change wiped what was being typed");
    m.setTrustedSsid(QStringLiteral("office"));
    check(field->property("text").toString() == "office", "a newly saved name is not shown");
}

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("mrx"));
    app.setApplicationName(QStringLiteral("regress"));
    if (argc < 2) return 2;
    if (QByteArray(argv[1]) == "--list") { for (const auto &c : cases()) puts(c.first.c_str()); return 0; }
    const auto it = cases().find(argv[1]);
    if (it == cases().end()) return 2;
    it->second();
    return failures ? 1 : 0;
}
