#include "backend.h"
#include "camera.h"
#include "models.h"
#include "fileops.h"
#include "remote.h"
#include "screen.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QJSValue>
#include <QGuiApplication>
#include <QMouseEvent>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSslSocket>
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

// Starts mock.py and lets the backend load from it.
static void startMock(QProcess &mock)
{
    mock.setProcessChannelMode(QProcess::ForwardedErrorChannel);
    mock.start(QStringLiteral("python3"), {QStringLiteral(APP_DIR "/tests/regress/mock.py"), qEnvironmentVariable("FAKE_LOG")});
    for (int i = 0; i < 50 && !fakeLog().contains("ready"); ++i) wait(100);
    check(fakeLog().contains("ready"), "the mock daemon did not start");
}
static void mockDo(const QString &what)
{
    QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.kde.kdeconnect"), QStringLiteral("/modules/kdeconnect"), QStringLiteral("org.mrx.Test"), QStringLiteral("Do"));
    m << what;
    QDBusConnection::sessionBus().asyncCall(m);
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
    wait(6000);
    check(c.running(), qPrintable(QStringLiteral("a settings change turned the camera off: ") + c.status() + QStringLiteral(" | ") + fakeLog().right(500).replace('\n', QStringLiteral(" | "))));
    c.setSize(QStringLiteral("640x480"));
    wait(750);                       // the old stream is on its way out
    c.setSize(QStringLiteral("1280x720"));
    wait(6000);
    check(c.running(), qPrintable(QStringLiteral("a second change during a restart turned the camera off: ") + c.status() + QStringLiteral(" | ") + fakeLog().right(500).replace('\n', QStringLiteral(" | "))));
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

CASE(phone_state_is_not_stale)
{
    QProcess mock;
    startMock(mock);
    Backend b(false);
    wait(600);                       // the notification list is still being read
    mockDo(QStringLiteral("remove-n1"));
    wait(4000);
    check(b.notifications()->rowCount() == 1, "a removed notification came back");
    b.mountSftp();
    wait(300);
    mockDo(QStringLiteral("sftp-signal"));
    wait(400);
    check(b.sftp().value("busy").toBool(), "a mount signal cleared \"Mounting\"");
    b.select(QStringLiteral("phone_b"));
    wait(3000);
    check(b.sftp().value("error").toString().isEmpty(), "one phone's mount error was shown on the other");
    mockDo(QStringLiteral("quit"));
    wait(800);
    check(b.selected().isEmpty() || !b.selected().value("reachable").toBool(), "the phone is still shown after the daemon stopped");
    check(b.notifications()->rowCount() == 0, "notifications remain after the daemon stopped");
    mock.kill();
    mock.waitForFinished();
}

CASE(slow_viewer_holds_back_the_vnc_server)
{
    qputenv("DISPLAY", ":0");
    RemoteDesktop remote;
    remote.start();
    for (int i = 0; i < 100 && !remote.active(); ++i) wait(100);
    check(remote.active(), "the remote desktop did not start");
    if (!remote.active()) return;
    const QUrl url(remote.url());
    QSslSocket viewer;
    viewer.setPeerVerifyMode(QSslSocket::VerifyNone);
    viewer.setReadBufferSize(4096);   // and nothing ever reads it: a phone on a stalled link
    viewer.connectToHostEncrypted(QStringLiteral("127.0.0.1"), quint16(url.port()));
    for (int i = 0; i < 100 && !viewer.isEncrypted(); ++i) wait(100);
    const QByteArray token = url.path().section('/', 1, 1).toLatin1();
    viewer.write("GET /" + token + "/ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n");
    wait(5000);
    const QStringList lines = fakeLog().split('\n', Qt::SkipEmptyParts);
    const qint64 sent = lines.isEmpty() ? 0 : lines.last().section(' ', 1).toLongLong();
    check(sent > 0, "nothing was forwarded");
    check(sent < 40'000'000, qPrintable(QStringLiteral("%1 MB was buffered for a viewer that reads nothing").arg(sent / 1000000)));
    remote.stop();
    wait(500);
}

CASE(visualizer_idles_in_a_hidden_window)
{
    QQmlEngine engine;
    QQuickItem *v = loadQml(engine, "CVisualizer.qml", {});
    check(v, "CVisualizer.qml did not load");
    if (!v) return;
    QQuickWindow window;
    window.resize(300, 80);
    v->setParentItem(window.contentItem());
    v->setSize(QSizeF(300, 80));
    v->setProperty("playing", true);
    window.show();
    wait(600);
    const double shown = v->property("t").toDouble();
    check(shown > 0, "it does not move while shown");
    window.hide();
    wait(600);
    check(v->property("t").toDouble() - shown < 0.2, "it kept animating with the window hidden");
}

CASE(volume_drag_is_not_one_write_per_step)
{
    QProcess mock;
    startMock(mock);
    Backend b(false);
    wait(1500);
    for (int v = 1; v <= 40; ++v) { b.setMediaVolume(v); wait(5); }
    wait(800);
    const QStringList sets = fakeLog().split('\n').filter(QStringLiteral("Set volume"));
    check(!sets.isEmpty() && sets.last() == QStringLiteral("Set volume 40"), "the final volume was not sent");
    check(sets.size() <= 6, qPrintable(QStringLiteral("%1 writes for one drag").arg(sets.size())));
    mock.kill();
    mock.waitForFinished();
}

CASE(double_tap_is_two_clicks)
{
    QQmlEngine engine;
    QQmlComponent stub(&engine);
    stub.setData("import QtQml\nQtObject { property var clicks: []; function pointerClick(k) { clicks.push(k) }\n"
                 "function pointerMove(x, y) {} function pointerScroll(y) {} function pointerScrollStep(d) {} function hasPlugin(p) { return true } }", QUrl());
    QObject *backend = stub.create();
    check(backend, "the stub did not load");
    if (!backend) return;
    QQuickItem *page = loadQml(engine, "RemotePage.qml", {{"Backend", backend}});
    check(page, "RemotePage.qml did not load");
    if (!page) return;
    QQuickWindow window;
    window.resize(600, 900);
    page->setParentItem(window.contentItem());
    page->setSize(QSizeF(600, 900));
    window.show();
    wait(400);
    QQuickItem *pad = findItem(page, [](QQuickItem *i) { return i->property("preventStealing").toBool(); });
    check(pad, "the touchpad was not found");
    if (!pad) return;
    const QPointF at = pad->mapToScene(QPointF(pad->width() / 2, pad->height() / 2));
    ulong time = 1000;
    const auto send = [&](QEvent::Type type) {
        QMouseEvent e(type, at, at, at, Qt::LeftButton, type == QEvent::MouseButtonRelease ? Qt::NoButton : Qt::LeftButton, Qt::NoModifier);
        e.setTimestamp(time += 20);
        QCoreApplication::sendEvent(&window, &e);
    };
    send(QEvent::MouseButtonPress);
    send(QEvent::MouseButtonRelease);
    send(QEvent::MouseButtonPress);
    send(QEvent::MouseButtonDblClick);
    send(QEvent::MouseButtonRelease);
    wait(100);
    const QStringList clicks = backend->property("clicks").value<QJSValue>().toVariant().toStringList();
    const QStringList got = clicks.isEmpty() ? backend->property("clicks").toStringList() : clicks;
    check(got == QStringList({QStringLiteral("single"), QStringLiteral("single")}), qPrintable(QStringLiteral("the phone got: ") + got.join(' ')));
}

CASE(auto_size_is_always_explicit)
{
    const QVariantList none;
    check(PhoneCamera::pickAutoSize(none, QString(), QStringLiteral("front")) == QLatin1String("1280x720"), "no list: expected 1280x720");
    QVariantMap cam;
    cam["id"] = "1"; cam["facing"] = "front";
    cam["sizes"] = QVariantList{"4000x3000", "1920x1080", "1600x1200", "1280x720"};
    const QVariantList list{QVariant(cam)};
    check(PhoneCamera::pickAutoSize(list, QString(), QStringLiteral("front")) == QLatin1String("1920x1080"), "expected the largest 16:9 size up to 1080p");
    cam["sizes"] = QVariantList{"4000x3000", "1600x1200", "640x480"};
    check(PhoneCamera::pickAutoSize(QVariantList{QVariant(cam)}, QStringLiteral("1"), QString()) == QLatin1String("640x480"), "expected the largest size that fits 1920x1080 when none is 16:9");
    // A real start with Auto must hand scrcpy an explicit size.
    PhoneCamera c;
    c.setVirtualCam(false);
    c.setSize(QString());
    c.start(QStringLiteral("FAKE"));
    wait(800);
    check(fakeLog().contains("--camera-size=1280x720"), "Auto started scrcpy without --camera-size");
    c.stop();
    wait(600);
}

CASE(clipboard_sync_has_no_window)
{
    PhoneMirror m;
    m.refresh();
    wait(800);
    m.setClipSync(true);
    wait(800);
    check(fakeLog().contains("--no-video") && fakeLog().contains("--no-window"), "the clipboard session was not started with --no-window");
    check(!fakeLog().contains("MRX Clipboard Sync"), "the clipboard session asked for a window");
    m.setClipSync(false);
    wait(800);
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
