#include "appobjects.h"
#include "backend.h"
#include "camera.h"
#include "fileops.h"
#include "remote.h"
#include "screen.h"
#include "transfers.h"
#include <QCommandLineParser>
#include <cstdio>
#include <csignal>
#include <QDir>
#include <QFileInfo>
#include <QFile>
#include <functional>
#include <memory>
#include <unistd.h>
#include <QSocketNotifier>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QGuiApplication>
#include <QFont>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QElapsedTimer>
#include <QQuickWindow>
#include <QTimer>

// SIGTERM / SIGINT / SIGHUP end the app through the normal quit path so child processes are cleaned up.
static int g_sigPipe[2] = {-1, -1};
static void onSignal(int) { const char b = 1; if (g_sigPipe[1] >= 0) { ssize_t r = write(g_sigPipe[1], &b, 1); (void)r; } }

int main(int argc, char *argv[])
{
    // MRX_CONNECT_TRACE=1 prints where the first start spends its time (stderr only, nothing is saved).
    QElapsedTimer startClock; startClock.start();
    const bool trace = qEnvironmentVariableIntValue("MRX_CONNECT_TRACE") == 1;
    auto mark = [&](const char *what) { if (trace) std::fprintf(stderr, "[MRX-CONNECT] %6lld ms  %s\n", static_cast<long long>(startClock.elapsed()), what); };
    // NVIDIA's GLX crashed when the render thread and the window teardown met on exit (two core dumps in
    // coredumpctl). The basic loop draws on the GUI thread, so there is no second thread to race.
    if (!qEnvironmentVariableIsSet("QSG_RENDER_LOOP"))
        qputenv("QSG_RENDER_LOOP", "basic");
    QGuiApplication app(argc, argv);
    if (pipe(g_sigPipe) == 0) {
        auto *sn = new QSocketNotifier(g_sigPipe[0], QSocketNotifier::Read, &app);
        QObject::connect(sn, &QSocketNotifier::activated, &app, []() { char b; ssize_t r = read(g_sigPipe[0], &b, 1); (void)r; QGuiApplication::quit(); });
        struct sigaction sa{};
        sa.sa_handler = onSignal;
        sigemptyset(&sa.sa_mask);
        for (int sig : {SIGTERM, SIGINT, SIGHUP}) sigaction(sig, &sa, nullptr);
    }
    app.setApplicationName(QStringLiteral("mrx-connect"));
    app.setOrganizationName(QStringLiteral("mrx"));
    app.setApplicationVersion(QStringLiteral(MRX_CONNECT_VERSION));
    app.setFont(QFont(QStringLiteral("Inter")));
    QIcon appIcon;
    for (int s : {16, 32, 48, 64, 128, 256, 512})
        appIcon.addFile(QStringLiteral(":/icons/%1.png").arg(s), QSize(s, s));
    app.setWindowIcon(appIcon);   // sets _NET_WM_ICON, so bars and switchers show the logo even before installation
    app.setDesktopFileName(QStringLiteral("mrx-connect"));

    QCommandLineParser cli;
    cli.setApplicationDescription(QStringLiteral("MRX Connect - phone integration for MRX Desktop, powered by KDE Connect"));
    cli.addHelpOption();
    cli.addVersionOption();
    QCommandLineOption oDemo("demo", "Run with built-in fake devices; no phone or daemon needed.");
    QCommandLineOption oBg("background", "Start hidden; show later with --show or --toggle.");
    QCommandLineOption oShow("show", "Show the running instance (starts one if none).");
    QCommandLineOption oToggle("toggle", "Toggle the running instance's visibility.");
    QCommandLineOption oPopup("popup", "Compact popup-sized window.");
    QCommandLineOption oTheme("theme", "Theme mode: dark, light or manga (not saved).", "mode");
    QCommandLineOption oAccent("accent", "Accent colour, e.g. #d71921 (not saved).", "colour");
    QCommandLineOption oScale("scale", "UI scale 0.8 to 1.6 (not saved).", "factor");
    QCommandLineOption oShots("screenshots", "Write a PNG of every page into DIR and exit (test aid).", "dir");
    QCommandLineOption oSnap("snapshot", "Save one screenshot to FILE after --snapshot-delay ms, then exit (test aid).", "file");
    QCommandLineOption oSnapDelay("snapshot-delay", "Delay before the snapshot, in milliseconds (default 3000).", "ms", "3000");
    QCommandLineOption oPage("page", "Open on a page: overview, share, notifications, media, remote, commands, files, screen, camera, messages, settings.", "name");
    QCommandLineOption oShare("share-screen", "Start the remote desktop at launch and print its link and password.");
    QCommandLineOption oFiles("fileops-test", "Run the file-operation checks inside DIR and print the results (test aid).", "dir");
    QCommandLineOption oMirror("mirror", "Start mirroring the first phone that adb sees.");
    QCommandLineOption oNetParse("netparse", "Parse a saved 'adb shell dumpsys telephony.registry' file, print what the network watcher reads, and exit (test aid).", "file");
    QCommandLineOption oIpParse("ipparse", "Parse a saved 'ip -4 -o addr show' file, print the address 'Go wireless' would use, and exit (test aid).", "file");
    QCommandLineOption oSelf("selftest", "Fire every action once at the selected device, then exit (test aid).");
    QCommandLineOption oSend("send", "Ask which phone to send the given files to.");
    QCommandLineOption oWebcam("webcam", "Phone camera as a webcam: start, stop or toggle (on a running instance too).", "action");
    QCommandLineOption oCamParse("camparse", "Parse a saved 'scrcpy --list-cameras' file (and FILE.sizes if present), print what the camera page reads, and exit (test aid).", "file");
    QCommandLineOption oCamExplain("camexplain", "Print the plain-language reason for a saved scrcpy log, and exit (test aid).", "file");
    cli.addPositionalArgument("files", "Files for --send.", "[files...]");
    cli.addOptions({oWebcam, oCamParse, oCamExplain, oSend, oNetParse, oIpParse, oFiles, oSnap, oSnapDelay, oMirror, oShare, oSelf, oDemo, oBg, oShow, oToggle, oPopup, oTheme, oAccent, oScale, oShots, oPage});
    cli.process(app);

    if (cli.isSet(oNetParse) || cli.isSet(oIpParse)) {
        QFile f(cli.isSet(oNetParse) ? cli.value(oNetParse) : cli.value(oIpParse));
        if (!f.open(QIODevice::ReadOnly)) { fprintf(stderr, "cannot read %s\n", qPrintable(f.fileName())); return 2; }
        const QString text = QString::fromUtf8(f.readAll());
        if (cli.isSet(oIpParse)) { printf("ADDRESS=%s\n", qPrintable(PhoneMirror::pickPhoneAddress(text))); return 0; }
        const QList<NetWatch::Info> all = NetWatch::parse(text);
        for (const NetWatch::Info &i : all)
            printf("SLOT=%d GEN=%s DETAIL=%s OP=%s VIA=%s DATA=%d\n", i.slot, qPrintable(i.gen), qPrintable(i.detail), qPrintable(i.op), qPrintable(i.via), int(i.dataSim));
        const NetWatch::Info d = NetWatch::chooseData(all);
        printf("CHOSEN=%s (%s)\n", qPrintable(d.gen), qPrintable(d.detail));
        return 0;
    }

    if (cli.isSet(oCamParse) || cli.isSet(oCamExplain)) {
        QFile f(cli.isSet(oCamParse) ? cli.value(oCamParse) : cli.value(oCamExplain));
        if (!f.open(QIODevice::ReadOnly)) { fprintf(stderr, "cannot read %s\n", qPrintable(f.fileName())); return 2; }
        const QString text = QString::fromUtf8(f.readAll());
        if (cli.isSet(oCamExplain)) { printf("EXPLAIN=%s\n", qPrintable(PhoneCamera::explain(text))); return 0; }
        QString sizes;
        if (QFile sf(f.fileName() + QStringLiteral(".sizes")); sf.open(QIODevice::ReadOnly)) sizes = QString::fromUtf8(sf.readAll());
        for (const QVariant &v : PhoneCamera::parseCameras(text, sizes)) {
            const QVariantMap c = v.toMap();
            QStringList fps; for (const QVariant &x : c.value("fps").toList()) fps << x.toString();
            QStringList sz; for (const QVariant &x : c.value("sizes").toList()) sz << x.toString();
            printf("CAMERA id=%s facing=%s label=%s max=%s fps=%s sizes=%s\n", qPrintable(c.value("id").toString()), qPrintable(c.value("facing").toString()),
                   qPrintable(c.value("label").toString()), qPrintable(c.value("maxSize").toString()), qPrintable(fps.join(',')), qPrintable(sz.join(',')));
        }
        return 0;
    }

    const bool shots = cli.isSet(oShots);
    const bool demo = cli.isSet(oDemo);

    // --send takes paths or file:// links, relative to the caller's folder.
    QStringList sendFiles;
    if (cli.isSet(oSend)) {
        for (const QString &arg : cli.positionalArguments()) {
            const QUrl url = QUrl::fromUserInput(arg, QDir::currentPath(), QUrl::AssumeLocalFile);
            if (url.isLocalFile() && QFileInfo::exists(url.toLocalFile())) sendFiles << url.toString();
        }
        if (sendFiles.isEmpty()) { fprintf(stderr, "nothing to send: no such file\n"); return 2; }
    }

    // Single instance. Test runs (demo/screenshots) skip it so they never fight a real session.
    AppService service;
    if (!shots && !demo) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (!bus.registerService(QStringLiteral("org.mrx.Connect"))) {
            QDBusInterface other(QStringLiteral("org.mrx.Connect"), QStringLiteral("/"), QStringLiteral("org.mrx.Connect"), bus);
            if (other.isValid()) {
                if (!sendFiles.isEmpty()) {
                    // An older running copy has no Send; report it so the caller can fall back.
                    const QDBusMessage reply = other.call(QStringLiteral("Send"), sendFiles);
                    return reply.type() == QDBusMessage::ErrorMessage ? 3 : 0;
                }
                if (cli.isSet(oWebcam)) {
                    const QDBusMessage reply = other.call(QStringLiteral("Webcam"), cli.value(oWebcam));
                    return reply.type() == QDBusMessage::ErrorMessage ? 3 : 0;   // an older running copy has no Webcam
                }
                other.call(cli.isSet(oToggle) ? QStringLiteral("Toggle") : QStringLiteral("Show"));
                return 0;
            }
        }
        bus.registerObject(QStringLiteral("/"), &service, QDBusConnection::ExportScriptableSlots);
    }

    QQuickStyle::setStyle(QStringLiteral("Basic"));
    Prefs prefs;
    prefs.override(cli.value(oTheme), cli.value(oAccent), cli.value(oScale).toDouble());
    Tools tools;
    mark("before Backend");
    Backend backend(demo);
    mark("Backend ready");
    RemoteDesktop share;
    PhoneMirror mirror;
    PhoneCamera camera;
    NetWatch netwatch(demo);
    AdbFiles adbFiles;
    FileOps fileOps;
    Transfers transfers;
    if (!shots && !demo) transfers.serve(QDBusConnection::sessionBus());
    // Hidden instances stay alive when the send dialog closes, to show transfer progress.
    if (cli.isSet(oBg) || cli.isSet(oSend)) app.setQuitOnLastWindowClosed(false);

    QQmlApplicationEngine engine;
    engine.addImportPath(QStringLiteral("qrc:/"));
    QQmlContext *ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("Backend"), &backend);
    ctx->setContextProperty(QStringLiteral("Prefs"), &prefs);
    ctx->setContextProperty(QStringLiteral("Tools"), &tools);
    ctx->setContextProperty(QStringLiteral("Share"), &share);
    ctx->setContextProperty(QStringLiteral("Mirror"), &mirror);
    ctx->setContextProperty(QStringLiteral("Camera"), &camera);
    ctx->setContextProperty(QStringLiteral("NetWatch"), &netwatch);
    ctx->setContextProperty(QStringLiteral("AdbFiles"), &adbFiles);
    ctx->setContextProperty(QStringLiteral("Fm"), &fileOps);
    ctx->setContextProperty(QStringLiteral("Service"), &service);
    ctx->setContextProperty(QStringLiteral("Transfers"), &transfers);
    ctx->setContextProperty(QStringLiteral("StartSend"), sendFiles);
    ctx->setContextProperty(QStringLiteral("StartHidden"), (cli.isSet(oBg) || cli.isSet(oSend)) && !shots);
    ctx->setContextProperty(QStringLiteral("StartPopup"), cli.isSet(oPopup));
    ctx->setContextProperty(QStringLiteral("StartPage"), cli.value(oPage));
    ctx->setContextProperty(QStringLiteral("ShotsDir"), cli.value(oShots));
    ctx->setContextProperty(QStringLiteral("SnapFile"), cli.value(oSnap));
    ctx->setContextProperty(QStringLiteral("TestFmReload"), qEnvironmentVariable("MRX_TEST_FM_RELOAD").toInt());
    ctx->setContextProperty(QStringLiteral("SnapDelay"), cli.value(oSnapDelay).toInt());

    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, []() { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.load(QUrl(QStringLiteral("qrc:/MRXConnect/Main.qml")));
    if (engine.rootObjects().isEmpty())
        return 1;
    mark("QML loaded");
    if (trace) {
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst())) {
            auto *once = new QMetaObject::Connection;
            *once = QObject::connect(window, &QQuickWindow::frameSwapped, window, [mark, once, window]() {
                QObject::disconnect(*once);
                delete once;
                mark("first frame on screen");
            });
        }
    }
    QObject::connect(&service, &AppService::webcamRequested, &camera, &PhoneCamera::command);
    // A webcam request that starts the app (nothing was running): do it once the window and daemon had a moment.
    if (cli.isSet(oWebcam)) {
        const QString action = cli.value(oWebcam) == QLatin1String("toggle") ? QStringLiteral("start") : cli.value(oWebcam);
        QTimer::singleShot(900, &camera, [&camera, action]() { camera.command(action); });
    }
    if (cli.isSet(oShare)) {
        // Headless use and tests: start the remote desktop now and print how to reach it.
        QObject::connect(&share, &RemoteDesktop::changed, &share, [&share]() {
            static bool printed = false;
            if (share.active() && !printed) {
                printed = true;
                printf("SHARE_URL=%s\nSHARE_PASSWORD=%s\nSHARE_FINGERPRINT=%s\n", qPrintable(share.url()), qPrintable(share.password()), qPrintable(share.fingerprint()));
                fflush(stdout);
            } else if (!share.error().isEmpty()) {
                fprintf(stderr, "share failed: %s\n", qPrintable(share.error()));
            }
        });
        share.start();
    }
    if (cli.isSet(oFiles)) {
        // Layout: DIR/phone/sdcard is the mounted phone, DIR/src has files to upload, DIR/pc receives downloads.
        const QString d = cli.value(oFiles);
        fileOps.setRoot(d + QStringLiteral("/phone"));
        struct Step { QString name; std::function<void()> run; };
        auto *steps = new QList<Step>{
            {"mkdir", [&fileOps, d]() { fileOps.mkdir(d + "/phone/sdcard", "Holiday"); }},
            {"upload", [&fileOps, d]() { fileOps.copy({d + "/src/a.bin", d + "/src/folder"}, d + "/phone/sdcard/Holiday"); }},
            {"upload-again-keeps-both", [&fileOps, d]() { fileOps.copy({d + "/src/a.bin"}, d + "/phone/sdcard/Holiday"); }},
            {"rename", [&fileOps, d]() { fileOps.rename(d + "/phone/sdcard/Holiday/a.bin", "renamed.bin"); }},
            {"download", [&fileOps, d]() { fileOps.copy({d + "/phone/sdcard/Holiday/renamed.bin", d + "/phone/sdcard/Holiday/folder"}, d + "/pc"); }},
            {"refuse-delete-outside", [&fileOps, d]() { fileOps.remove({d + "/pc"}); }},
            {"refuse-delete-dotdot", [&fileOps, d]() { fileOps.remove({d + "/phone/../src"}); }},
            {"refuse-delete-root", [&fileOps, d]() { fileOps.remove({d + "/phone"}); }},
            {"refuse-rename-outside", [&fileOps, d]() { fileOps.rename(d + "/pc/renamed.bin", "x"); }},
            {"delete", [&fileOps, d]() { fileOps.remove({d + "/phone/sdcard/Holiday"}); }},
        };
        auto *idx = new int(0);
        auto next = std::make_shared<std::function<void()>>();
        *next = [steps, idx, &fileOps, next]() {
            if (*idx >= steps->size()) { printf("FILEOPS_DONE\n"); fflush(stdout); QTimer::singleShot(100, &fileOps, []() { QCoreApplication::quit(); }); return; }
            const Step &s = steps->at(*idx);
            printf("FILEOPS step=%s\n", qPrintable(s.name)); fflush(stdout);
            s.run();
        };
        QObject::connect(&fileOps, &FileOps::finished, &fileOps, [steps, idx, &fileOps, next](bool ok) {
            printf("FILEOPS result=%s status=%s\n", ok ? "ok" : "refused-or-failed", qPrintable(fileOps.status())); fflush(stdout);
            if (steps->at(*idx).name == QLatin1String("upload-again-keeps-both"))
                printf("FILEOPS entries=%s\n", qPrintable(QDir(fileOps.root() + QStringLiteral("/sdcard/Holiday")).entryList(QDir::Files | QDir::NoDotAndDotDot).join('|')));
            fflush(stdout);
            ++*idx; (*next)();
        });
        QTimer::singleShot(300, &fileOps, [next]() { (*next)(); });
    }
    if (cli.isSet(oMirror)) {
        QTimer::singleShot(600, &mirror, [&mirror]() { mirror.refresh(); });
        QTimer::singleShot(1800, &mirror, [&mirror]() { mirror.autoStart(); });
    }
    if (cli.isSet(oSelf)) {
        // Phone mirror: list, start and stop through whatever adb and scrcpy are on PATH.
        QTimer::singleShot(900, &mirror, [&mirror]() { mirror.refresh(); });
        // Fast transfer: list, push, then pull, one after the other.
        QTimer::singleShot(1000, &adbFiles, [&adbFiles]() { adbFiles.list(QStringLiteral("FAKE123"), QStringLiteral("/sdcard")); });
        QTimer::singleShot(1700, &adbFiles, [&adbFiles]() { adbFiles.push(QStringLiteral("FAKE123"), {QUrl::fromLocalFile(QStringLiteral("/tmp/x.txt"))}, QStringLiteral("/sdcard/Download")); });
        QTimer::singleShot(2700, &adbFiles, [&adbFiles]() { adbFiles.pull(QStringLiteral("FAKE123"), {QStringLiteral("/sdcard/Download/x.txt")}, QStringLiteral("/tmp/pulled")); });
        QTimer::singleShot(2200, &mirror, [&mirror]() {
            const QVariantList d = mirror.devices();
            if (!d.isEmpty()) mirror.start(d.first().toMap().value(QStringLiteral("serial")).toString());
        });
        QTimer::singleShot(3600, &mirror, [&mirror]() { mirror.stop(); });
        // Phone camera: read the camera list, start the stream, change a setting while live (the stream restarts), stop.
        QTimer::singleShot(1100, &camera, [&camera]() { camera.refresh(); });   // what the Screen page does when it opens
        QTimer::singleShot(1200, &camera, [&camera]() { camera.refreshCameras(); });
        QTimer::singleShot(2300, &camera, [&camera]() { printf("CAMERAS=%d SINK=%d VERSION=%s\n", int(camera.cameras().size()), int(camera.sinkReady()), qPrintable(camera.scrcpyVersion())); fflush(stdout); });
        QTimer::singleShot(2400, &camera, [&camera]() { camera.start(QStringLiteral("FAKE123"), QStringLiteral("Moto g34 5G")); });
        QTimer::singleShot(2900, &camera, [&camera]() { camera.setSize(QStringLiteral("1920x1080")); });
        QTimer::singleShot(5000, &camera, [&camera]() { camera.stop(); });
        // Without the preview window the stream runs with --no-playback.
        QTimer::singleShot(6000, &camera, [&camera]() { camera.setPreview(false); });
        QTimer::singleShot(6100, &camera, [&camera]() { camera.start(QStringLiteral("FAKE123"), QStringLiteral("Moto g34 5G")); });
        QTimer::singleShot(7000, &camera, [&camera]() { camera.stop(); });
        QTimer::singleShot(3000, &backend, [&backend]() { printf("ART=%s\nSIMS=%d TYPES=%s\n", qPrintable(backend.media().value(QStringLiteral("art")).toString()), int(backend.selected().value(QStringLiteral("sims")).toList().size()), qPrintable(backend.selected().value(QStringLiteral("cellType")).toString())); fflush(stdout); });
        QTimer::singleShot(4500, &netwatch, [&netwatch]() { printf("NETWATCH live=%d gen=%s detail=%s\n", int(netwatch.live()), qPrintable(netwatch.generation()), qPrintable(netwatch.detail())); fflush(stdout); });
        // Exercise every write path once; tests/run_tests.sh checks what the daemon received.
        QTimer::singleShot(1800, &backend, [&backend, &mirror]() {
            backend.ping(); backend.ring(); backend.sendClipboard(); backend.shareText(QStringLiteral("hello"));
            backend.shareUrl(QStringLiteral("https://example.org")); backend.shareFiles({QUrl::fromLocalFile(QStringLiteral("/tmp/x.txt"))});
            backend.dismissNotification(QStringLiteral("n1")); backend.replyNotification(QStringLiteral("r1"), QStringLiteral("ok"));
            backend.mediaAction(QStringLiteral("PlayPause")); backend.setMediaVolume(40); backend.runCommand(QStringLiteral("c1"));
            backend.mountSftp(); backend.pointerMove(3, 4); backend.pointerClick(QStringLiteral("right")); backend.pointerScroll(2);
            backend.typeText(QStringLiteral("a")); backend.pressKey(12); mirror.adbType(QStringLiteral("hi there")); mirror.adbKey(66); mirror.openUrlOnPhone(QStringLiteral("https://example.org/a?b=1&c=2#password=x")); backend.sendSms(QStringLiteral("+911234567890"), QStringLiteral("hi"));
            backend.rename(QStringLiteral("MRX-Test"));
        });
        QTimer::singleShot(8200, &app, &QCoreApplication::quit);
    }
    return app.exec();
}
