// mrx-lock: MRX's own full-screen screen locker.
//
// One override-redirect window covers each screen. The first window takes the
// keyboard and pointer grabs, so no other application can be reached until the
// password is accepted. While the screen is locked a marker file exists; if this
// process dies before unlocking, the window manager sees the marker and starts
// the locker again.
#include "lock_main.h"
#include "pam_auth.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QGuiApplication>
#include <QLockFile>
#include <QProcessEnvironment>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickView>
#include <QScreen>
#include <QStandardPaths>
#include <QThread>
#include <QTimer>

#include <pwd.h>
#include <unistd.h>
#include <xcb/xcb.h>

#include <cstdio>
#include <memory>
#include <vector>

namespace {

QString runtimeDir() {
    QString dir = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (dir.isEmpty())
        dir = QStringLiteral("/tmp");
    dir += QStringLiteral("/mrx");
    QDir().mkpath(dir);
    return dir;
}

QString currentUser() {
    if (const passwd *entry = getpwuid(getuid()))
        return QString::fromLocal8Bit(entry->pw_name);
    return qEnvironmentVariable("USER");
}

}  // namespace

class LockController final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString user READ user CONSTANT)
public:
    explicit LockController(QString marker) : marker_(std::move(marker)), user_(currentUser()) {}
    bool busy() const { return busy_; }
    QString user() const { return user_; }

    Q_INVOKABLE void tryUnlock(const QString &password) {
        if (busy_ || password.isEmpty())
            return;
        busy_ = true;
        emit busyChanged();
        QThread *worker = QThread::create([this, password] {
            const bool ok = mrxpam::authenticate(user_, password);
            QMetaObject::invokeMethod(this, [this, ok] { finished(ok); }, Qt::QueuedConnection);
        });
        connect(worker, &QThread::finished, worker, &QObject::deleteLater);
        worker->start();
    }

signals:
    void busyChanged();
    void rejected();
    void unlocked(); // the screen fades out before the process exits

private:
    void finished(bool ok) {
        busy_ = false;
        emit busyChanged();
        if (!ok) {
            emit rejected();
            return;
        }
        // Remove the marker first: from here a clean exit must not be restarted.
        QFile::remove(marker_);
        emit unlocked();
        QTimer::singleShot(420, qApp, &QCoreApplication::quit);
    }

    QString marker_;
    QString user_;
    bool busy_ = false;
};

// Grabs the keyboard and pointer for the window, retrying while another client
// (a menu, a drag) still holds them.
class InputGrab final : public QObject {
public:
    InputGrab(xcb_window_t window, QObject *parent) : QObject(parent), window_(window) {
        // The grab must belong to the connection that owns the window, or the
        // key events would be reported to a client that never asked for them.
        if (auto *x11 = qGuiApp->nativeInterface<QNativeInterface::QX11Application>())
            connection_ = x11->connection();
        timer_.setInterval(50);
        connect(&timer_, &QTimer::timeout, this, [this] { attempt(); });
        timer_.start();
        attempt();
    }
    ~InputGrab() override {
        if (connection_ && !xcb_connection_has_error(connection_)) {
            xcb_ungrab_keyboard(connection_, XCB_CURRENT_TIME);
            xcb_ungrab_pointer(connection_, XCB_CURRENT_TIME);
            xcb_flush(connection_);
        }
    }
    bool held() const { return keyboard_ && pointer_; }

private:
    // Re-issuing a grab this client already holds succeeds, so the same call
    // both takes the grab and takes it back if something stole it.
    void attempt() {
        if (!connection_ || xcb_connection_has_error(connection_))
            return;
        auto key = xcb_grab_keyboard_reply(connection_,
            xcb_grab_keyboard(connection_, 1, window_, XCB_CURRENT_TIME,
                              XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC), nullptr);
        keyboard_ = key && key->status == XCB_GRAB_STATUS_SUCCESS;
        free(key);
        auto mouse = xcb_grab_pointer_reply(connection_,
            xcb_grab_pointer(connection_, 1, window_,
                             XCB_EVENT_MASK_BUTTON_PRESS | XCB_EVENT_MASK_POINTER_MOTION,
                             XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC, window_,
                             XCB_NONE, XCB_CURRENT_TIME), nullptr);
        pointer_ = mouse && mouse->status == XCB_GRAB_STATUS_SUCCESS;
        free(mouse);
        if (held() != reported_) {
            reported_ = held();
            std::fprintf(stderr, "mrx-lock: input grab %s\n", reported_ ? "held" : "lost");
        }
        timer_.setInterval(held() ? 1000 : 50);
    }

    xcb_connection_t *connection_ = nullptr;
    xcb_window_t window_;
    QTimer timer_;
    bool keyboard_ = false;
    bool pointer_ = false;
    bool reported_ = false;
};

int mrxLockMain(int argc, char *argv[]) {
    qputenv("QT_QPA_PLATFORM", "xcb");
    // An input method (ibus, fcitx) sits between the keyboard and the window and can
    // swallow or delay keys on a grabbed, override-redirect window. The lock reads
    // raw key events only.
    qputenv("QT_IM_MODULE", "none");
    qputenv("XMODIFIERS", "@im=none");
    qunsetenv("GTK_IM_MODULE");
    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName(QStringLiteral("mrx-lock"));

    const QString dir = runtimeDir();
    // Only one locker at a time.
    QLockFile single(dir + QStringLiteral("/lock.pid"));
    single.setStaleLockTime(0);
    if (!single.tryLock(0)) {
        std::fprintf(stderr, "mrx-lock: already running\n");
        return 0;
    }
    const QString marker = dir + QStringLiteral("/locked");
    {
        QFile file(marker);
        if (file.open(QIODevice::WriteOnly))
            file.write("1");
    }

    QQuickWindow::setDefaultAlphaBuffer(false);
    LockController controller(marker);
    QQmlEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("locker"), &controller);

    std::vector<std::unique_ptr<QQuickView>> views;
    std::unique_ptr<InputGrab> grab;
    const auto cover = [&](QScreen *screen) {
        auto view = std::make_unique<QQuickView>(&engine, nullptr);
        view->setFlags(Qt::FramelessWindowHint | Qt::X11BypassWindowManagerHint |
                       Qt::WindowStaysOnTopHint);
        view->setScreen(screen);
        view->setGeometry(screen->geometry());
        view->setResizeMode(QQuickView::SizeRootObjectToView);
        view->setColor(Qt::black);
        view->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/lock.qml")));
        if (auto *root = view->rootObject())
            root->setProperty("primary", views.empty());
        view->show();
        views.push_back(std::move(view));
    };
    for (QScreen *screen : QGuiApplication::screens())
        cover(screen);
    if (views.empty())
        return 2;

    // Qt only delivers key events to an active window, and no window manager
    // activates an override-redirect one, so take focus first and grab after.
    views.front()->requestActivate();
    for (int i = 0; i < 40 && !views.front()->isActive(); ++i) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 25);
        if (i % 10 == 9)
            views.front()->requestActivate();
    }
    std::fprintf(stderr, "mrx-lock: window active=%d\n", views.front()->isActive() ? 1 : 0);
    grab = std::make_unique<InputGrab>(static_cast<xcb_window_t>(views.front()->winId()), &app);

    // xss-lock holds a sleep inhibitor open for us; letting it go says "now locked".
    if (qEnvironmentVariableIsSet("XSS_SLEEP_LOCK_FD")) {
        bool ok = false;
        const int fd = qEnvironmentVariableIntValue("XSS_SLEEP_LOCK_FD", &ok);
        if (ok && fd > 2)
            close(fd);
    }

    // Keep the cover above anything that maps later, and re-cover new outputs.
    QTimer keepOnTop;
    keepOnTop.setInterval(1000);
    QObject::connect(&keepOnTop, &QTimer::timeout, [&] {
        for (auto &view : views)
            view->raise();
        // No window manager activates an override-redirect window, so ask for focus.
        if (!views.front()->isActive())
            views.front()->requestActivate();
    });
    keepOnTop.start();
    QTimer::singleShot(150, [&] { views.front()->requestActivate(); });
    QObject::connect(&app, &QGuiApplication::screenAdded, [&](QScreen *screen) { cover(screen); });

    const int code = app.exec();
    grab.reset();
    views.clear();
    return code;
}

#include "lock_main.moc"
