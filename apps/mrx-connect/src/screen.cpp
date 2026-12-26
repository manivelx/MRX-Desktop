#include "screen.h"
#include "fileops.h"
#include "proc.h"

static QString shq(const QString &s) { QString q = s; q.replace(QLatin1Char('\''), QLatin1String("'\\''")); return QLatin1Char('\'') + q + QLatin1Char('\''); }
#ifdef MRX_HAVE_XCB
#include <xcb/xcb.h>
#endif
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QScreen>
#include <QUrl>
#include <QStandardPaths>

// ===================================================================================
// PhoneMirror
// ===================================================================================
#ifdef MRX_HAVE_XCB
// ---- window fitting (X11) --------------------------------------------------------------------------------
// The mirror window is found by the scrcpy process id (_NET_WM_PID), by its window class, or by its title, so a
// scrcpy/SDL build that ignores the requested class still gets fitted. It is then placed and, when "lock shape"
// is on, given a fixed phone-shaped size (ICCCM min = max), which makes a tiling window manager float it.
namespace {
struct FitTarget { QByteArray cls, titlePrefix; quint32 pid = 0; };
struct Atoms { xcb_atom_t pid = 0, name = 0, utf8 = 0; };

xcb_atom_t internAtom(xcb_connection_t *c, const char *n)
{
    xcb_intern_atom_reply_t *r = xcb_intern_atom_reply(c, xcb_intern_atom(c, 0, uint16_t(strlen(n)), n), nullptr);
    const xcb_atom_t a = r ? r->atom : 0;
    free(r);
    return a;
}

QByteArray readProp(xcb_connection_t *c, xcb_window_t w, xcb_atom_t prop, xcb_atom_t type, uint32_t len)
{
    xcb_get_property_reply_t *r = xcb_get_property_reply(c, xcb_get_property(c, 0, w, prop, type, 0, len), nullptr);
    if (!r) return {};
    const QByteArray v(static_cast<const char *>(xcb_get_property_value(r)), xcb_get_property_value_length(r));
    free(r);
    return v;
}

bool matches(xcb_connection_t *c, xcb_window_t w, const FitTarget &t, const Atoms &at)
{
    if (t.pid && at.pid) {
        const QByteArray v = readProp(c, w, at.pid, XCB_ATOM_CARDINAL, 1);
        if (v.size() >= 4 && quint32(*reinterpret_cast<const uint32_t *>(v.constData())) == t.pid) return true;
    }
    if (!t.cls.isEmpty() && readProp(c, w, XCB_ATOM_WM_CLASS, XCB_ATOM_STRING, 64).split('\0').contains(t.cls)) return true;
    if (!t.titlePrefix.isEmpty()) {
        QByteArray title = at.name ? readProp(c, w, at.name, at.utf8, 64) : QByteArray();
        if (title.isEmpty()) title = readProp(c, w, XCB_ATOM_WM_NAME, XCB_ATOM_STRING, 64);
        if (title.startsWith(t.titlePrefix)) return true;
    }
    return false;
}

xcb_window_t findWindow(xcb_connection_t *c, xcb_window_t parent, const FitTarget &t, const Atoms &at, int depth)
{
    xcb_query_tree_reply_t *tree = xcb_query_tree_reply(c, xcb_query_tree(c, parent), nullptr);
    if (!tree) return 0;
    xcb_window_t *kids = xcb_query_tree_children(tree);
    const int n = xcb_query_tree_children_length(tree);
    xcb_window_t found = 0;
    for (int i = n - 1; i >= 0 && !found; --i) {
        if (matches(c, kids[i], t, at)) found = kids[i];
        else if (depth < 2) found = findWindow(c, kids[i], t, at, depth + 1);   // clients may sit inside a window-manager frame
    }
    free(tree);
    return found;
}

// 1 = fitted, 0 = window not there (yet), -1 = no X11 connection
int applyFit(const FitTarget &t, int x, int y, int w, int h, bool lock)
{
    int screenNum = 0;
    xcb_connection_t *c = xcb_connect(nullptr, &screenNum);
    if (!c || xcb_connection_has_error(c)) { if (c) xcb_disconnect(c); return -1; }
    xcb_screen_iterator_t it = xcb_setup_roots_iterator(xcb_get_setup(c));
    for (int i = 0; i < screenNum; ++i) xcb_screen_next(&it);
    Atoms at;
    at.pid = internAtom(c, "_NET_WM_PID"); at.name = internAtom(c, "_NET_WM_NAME"); at.utf8 = internAtom(c, "UTF8_STRING");
    const xcb_window_t win = findWindow(c, it.data->root, t, at, 0);
    if (!win) { xcb_disconnect(c); return 0; }
    if (qEnvironmentVariableIsSet("MRX_CONNECT_DEBUG")) qInfo("mirror fit: window 0x%x", win);

    // WM_NORMAL_HINTS: flags, 4 legacy ints, min w/h, max w/h, increments, aspects, base, gravity (18 words).
    // minimum == maximum is the ICCCM way to say "fixed size". Without the lock only the wanted size and position
    // are announced, so the window can still be resized (and scrcpy can resize it when the phone rotates).
    uint32_t hints[18] = {};
    hints[0] = 1 /*USPosition*/ | 2 /*USSize*/ | 8 /*PSize*/;
    hints[1] = uint32_t(x); hints[2] = uint32_t(y); hints[3] = uint32_t(w); hints[4] = uint32_t(h);
    if (lock) {
        hints[0] |= 16 /*PMinSize*/ | 32 /*PMaxSize*/;
        hints[5] = uint32_t(w); hints[6] = uint32_t(h);
        hints[7] = uint32_t(w); hints[8] = uint32_t(h);
    }
    xcb_generic_error_t *err = xcb_request_check(c, xcb_change_property_checked(c, XCB_PROP_MODE_REPLACE, win, XCB_ATOM_WM_NORMAL_HINTS, XCB_ATOM_WM_SIZE_HINTS, 32, 18, hints));
    if (err) { if (qEnvironmentVariableIsSet("MRX_CONNECT_DEBUG")) qInfo("mirror fit: X error %d", err->error_code); free(err); }
    const uint32_t geom[4] = {uint32_t(x), uint32_t(y), uint32_t(w), uint32_t(h)};
    // Checked requests make the client wait for the server, so nothing is still unsent when the connection closes.
    if (xcb_generic_error_t *e2 = xcb_request_check(c, xcb_configure_window_checked(c, win, XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y | XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, geom))) free(e2);
    xcb_disconnect(c);
    return 1;
}
}

int mrxFitWindow(const QByteArray &cls, const QByteArray &titlePrefix, quint32 pid, int x, int y, int w, int h, bool lock)
{
    FitTarget t;
    t.cls = cls; t.titlePrefix = titlePrefix; t.pid = pid;
    return applyFit(t, x, y, w, h, lock);
}
#endif

PhoneMirror::PhoneMirror(QObject *parent) : QObject(parent)
{
    probeTools();
    m_lockShape = m_set.value(QStringLiteral("mirror/lockShape"), true).toBool();
    m_trustedSsid = m_set.value(QStringLiteral("hotspot/ssid")).toString();
    m_autoHotspot = m_set.value(QStringLiteral("hotspot/auto"), false).toBool();
    m_keyMethod = m_set.value(QStringLiteral("remote/keyMethod"), QStringLiteral("auto")).toString();
    m_clipSync = m_set.value(QStringLiteral("mirror/clipSync"), false).toBool();
    m_fitTimer.setInterval(120);
    connect(&m_fitTimer, &QTimer::timeout, this, &PhoneMirror::fitStep);
    m_hotspotTimer.setInterval(7000);
    connect(&m_hotspotTimer, &QTimer::timeout, this, &PhoneMirror::hotspotStep);
    updateHotspotTimer();
}

PhoneMirror::~PhoneMirror()
{
    stopClipSync();
    if (m_proc && m_proc->state() != QProcess::NotRunning) {
        m_stopping = true;
        m_proc->terminate();
        if (!m_proc->waitForFinished(1500)) { m_proc->kill(); m_proc->waitForFinished(500); }
    }
}

void PhoneMirror::setClipSync(bool v)
{
    if (v == m_clipSync) return;
    m_clipSync = v;
    m_set.setValue(QStringLiteral("mirror/clipSync"), v);   // written once per change, never on a timer
    if (v) ensureClipSync(); else stopClipSync();
    emit changed();
}

// Starts one control-only scrcpy session for the best phone (USB preferred) when sync is on. It is called
// whenever the phone list is refreshed, so it also comes back after the phone is re-plugged. No timer.
void PhoneMirror::ensureClipSync()
{
    if (!m_clipSync || !m_scrcpy || clipRunning()) return;
    QString serial;
    for (const QVariant &d : std::as_const(m_devices)) {
        const QVariantMap m = d.toMap();
        if (m.value("state").toString() != QLatin1String("device")) continue;
        if (serial.isEmpty() || !m.value("wireless").toBool()) serial = m.value("serial").toString();
        if (!m.value("wireless").toBool()) break;
    }
    if (serial.isEmpty()) return;
    m_clipSerial = serial;
    delete m_clipProc;
    m_clipProc = new QProcess(this);
    m_clipProc->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_clipProc, &QProcess::finished, this, [this]() { emit changed(); });
    connect(m_clipProc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { m_status = QStringLiteral("Clipboard sync: scrcpy could not be started."); emit changed(); }
    });
    // --no-window (scrcpy 3.x) keeps the session out of sight; an older scrcpy gets a window it cannot hide.
    QStringList args{QStringLiteral("-s"), serial, QStringLiteral("--no-video"), QStringLiteral("--no-audio")};
    if (scrcpyHasNoWindow()) args << QStringLiteral("--no-window");
    else args << QStringLiteral("--window-title") << QStringLiteral("MRX Clipboard Sync");
    m_clipProc->start(QStringLiteral("scrcpy"), args);
    emit changed();
}

// Asks scrcpy once whether it knows --no-window; the answer is remembered for the run of the app.
bool PhoneMirror::scrcpyHasNoWindow()
{
    if (m_noWindow >= 0) return m_noWindow == 1;
    QProcess p;
    p.setProcessChannelMode(QProcess::MergedChannels);
    p.start(QStringLiteral("scrcpy"), {QStringLiteral("--help")});
    if (!p.waitForFinished(4000)) { p.kill(); p.waitForFinished(500); return false; }
    m_noWindow = QString::fromLocal8Bit(p.readAll()).contains(QLatin1String("--no-window")) ? 1 : 0;
    return m_noWindow == 1;
}

void PhoneMirror::stopClipSync()
{
    if (!m_clipProc || m_clipProc->state() == QProcess::NotRunning) return;
    m_clipProc->terminate();
    if (!m_clipProc->waitForFinished(1500)) { m_clipProc->kill(); m_clipProc->waitForFinished(500); }
}

void PhoneMirror::setLockShape(bool v)
{
    if (v == m_lockShape) return;
    m_lockShape = v;
    m_set.setValue(QStringLiteral("mirror/lockShape"), v);
    emit changed();
}

void PhoneMirror::fitStep()
{
#ifdef MRX_HAVE_XCB
    if (!running() || m_fitW <= 0) { m_fitTimer.stop(); return; }
    if (++m_fitTries > 70) {   // gives up after about 8 s
        m_fitTimer.stop();
        m_fitState = QStringLiteral("Could not find the mirror window to fit it. If your window manager tiles it, add a float rule for class mrx-mirror.");
        emit changed();
        return;
    }
    FitTarget t;
    t.cls = "mrx-mirror"; t.titlePrefix = "MRX Mirror - "; t.pid = m_proc ? quint32(m_proc->processId()) : 0;
    const int r = applyFit(t, m_fitX, m_fitY, m_fitW, m_fitH, m_lockShape);
    if (qEnvironmentVariableIsSet("MRX_CONNECT_DEBUG") && (r != 0 || m_fitTries % 10 == 0)) qInfo("mirror fit: try %d result %d pid %u", m_fitTries, r, t.pid);
    if (r == 1) {
        // Apps often set their own size hints just after the window appears, so the fit is repeated for about a second.
        if (++m_fitOk < 9) return;
        m_fitTimer.stop();
        m_fitState = m_lockShape ? QStringLiteral("Window fitted: %1 x %2, fixed phone shape.").arg(m_fitW).arg(m_fitH)
                                 : QStringLiteral("Window placed: %1 x %2 (shape not locked).").arg(m_fitW).arg(m_fitH);
        emit changed();
    } else if (r < 0) {
        m_fitTimer.stop();
        m_fitState = QStringLiteral("No X11 connection, so the window cannot be fitted from here.");
        emit changed();
    }
#else
    m_fitTimer.stop();
#endif
}

void PhoneMirror::autoStart()
{
    for (const QVariant &d : std::as_const(m_devices)) {
        if (d.toMap().value("state") == QLatin1String("device")) { start(d.toMap().value("serial").toString()); return; }
    }
}

void PhoneMirror::probeTools()
{
    m_adb = !QStandardPaths::findExecutable(QStringLiteral("adb")).isEmpty();
    m_scrcpy = !QStandardPaths::findExecutable(QStringLiteral("scrcpy")).isEmpty();
}

void PhoneMirror::runTool(QObject *owner, const QString &program, const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs, const QByteArray &input)
{
    Proc::run(owner, program, args, std::move(done), timeoutMs, input);
}

void PhoneMirror::adb(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs, const QByteArray &input)
{
    runTool(this, QStringLiteral("adb"), args, std::move(done), timeoutMs, input);
}

void PhoneMirror::adbScript(const QString &serial, const QString &script, std::function<void(int, const QString &)> done, int timeoutMs)
{
    adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("-T")}, std::move(done), timeoutMs, script.toUtf8() + "\nexit\n");
}

void PhoneMirror::refresh()
{
    probeTools();
    if (!m_adb) { m_devices.clear(); emit changed(); return; }
    adb({QStringLiteral("devices"), QStringLiteral("-l")}, [this](int code, const QString &out) {
        QVariantList list;
        if (code == 0) {
            for (const QString &line : out.split('\n', Qt::SkipEmptyParts)) {
                const QString l = line.trimmed();
                if (l.startsWith('*') || l.startsWith(QLatin1String("List of"))) continue;
                const QStringList tok = l.split(QRegularExpression("\\s+"), Qt::SkipEmptyParts);
                if (tok.size() < 2) continue;
                QString model = tok[0];
                for (const QString &t : tok) if (t.startsWith(QLatin1String("model:"))) model = t.mid(6).replace('_', ' ');
                list.append(QVariantMap{{"serial", tok[0]}, {"state", tok[1]}, {"model", model}, {"wireless", tok[0].contains(':')}});
            }
        } else {
            m_status = QStringLiteral("adb failed: ") + out.trimmed().left(160);
        }
        m_devices = list;
        ensureClipSync();
        emit changed();
    });
}

void PhoneMirror::start(const QString &serial)
{
    if (running() || m_startPending) return;   // a second click while the phone size is still being read must not start another mirror
    probeTools();
    if (!m_scrcpy) { setStatus(QStringLiteral("scrcpy is not installed.")); return; }
    m_startPending = true;
    QString model = serial;
    for (const QVariant &d : std::as_const(m_devices)) if (d.toMap().value("serial") == serial) model = d.toMap().value("model").toString();
    setStatus(QStringLiteral("Starting the mirror..."));
    // The window is sized to the phone's own shape, so a tiling window manager has nothing to letterbox.
    adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("wm"), QStringLiteral("size")},
        [this, serial, model, epoch = m_epoch](int code, const QString &out) {
            if (epoch != m_epoch) return;
            int pw = 0, ph = 0;
            if (code == 0) {
                // "Physical size: 1080x2400" and optionally "Override size: ..."; the override is what is shown.
                const QRegularExpression re("(Override|Physical) size: (\\d+)x(\\d+)");
                auto it = re.globalMatch(out);
                while (it.hasNext()) { const auto m = it.next(); pw = m.captured(2).toInt(); ph = m.captured(3).toInt(); if (m.captured(1) == "Override") break; }
            }
            launch(serial, model, pw, ph);
        }, 6000);
}

void PhoneMirror::launch(const QString &serial, const QString &model, int pw, int ph)
{
    m_startPending = false;
    m_activeSerial = serial;
    QStringList args{QStringLiteral("-s"), serial, QStringLiteral("--window-title"), QStringLiteral("MRX Mirror - ") + model};
    if (pw > 0 && ph > 0) {
        QScreen *scr = QGuiApplication::primaryScreen();
        const int sh = scr ? scr->availableGeometry().height() : 1080, sw = scr ? scr->availableGeometry().width() : 1920;
        const double aspect = double(pw) / double(ph);
        int h = qMin(int(sh * 0.82), 980);
        int w = int(h * aspect);
        if (w > sw * 0.9) { w = int(sw * 0.9); h = int(w / aspect); }
        args << QStringLiteral("--window-width") << QString::number(w) << QStringLiteral("--window-height") << QString::number(h);
        const QRect area = scr ? scr->availableGeometry() : QRect(0, 0, sw, sh);
        m_fitW = w; m_fitH = h;
        m_fitX = area.x() + (area.width() - w) / 2;
        m_fitY = area.y() + qMax(0, (area.height() - h) / 2);
        args << QStringLiteral("--window-x") << QString::number(m_fitX) << QStringLiteral("--window-y") << QString::number(m_fitY);
    } else {
        m_fitW = m_fitH = 0;
    }
    if (m_maxSize > 0) args << QStringLiteral("--max-size") << QString::number(m_maxSize);
    if (m_viewOnly) args << QStringLiteral("--no-control");
    if (m_screenOff) args << QStringLiteral("--turn-screen-off");
    if (m_stayAwake) args << QStringLiteral("--stay-awake");
    if (!m_audio) args << QStringLiteral("--no-audio");
    if (m_onTop) args << QStringLiteral("--always-on-top");
    if (m_borderless) args << QStringLiteral("--window-borderless");

    m_log.clear();
    delete m_proc;
    m_proc = new QProcess(this);
    m_proc->setProcessChannelMode(QProcess::MergedChannels);
    // A stable window class lets the window manager float the mirror with a rule for "mrx-mirror".
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("SDL_VIDEO_X11_WMCLASS"), QStringLiteral("mrx-mirror"));
    m_proc->setProcessEnvironment(env);
    connect(m_proc, &QProcess::readyRead, this, [this]() {
        m_log += QString::fromLocal8Bit(m_proc->readAll());
        if (m_log.size() > 4000) m_log = m_log.right(4000);
    });
    connect(m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { m_status = QStringLiteral("scrcpy could not be started."); emit changed(); }
    });
    connect(m_proc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus st) {
        QString tail;
        const QStringList lines = m_log.split('\n', Qt::SkipEmptyParts);
        for (int i = qMax(0, int(lines.size()) - 3); i < lines.size(); ++i) tail += lines[i].trimmed() + QLatin1Char(' ');
        m_status = (st == QProcess::CrashExit || code != 0) && !m_stopping
                       ? QStringLiteral("Mirror stopped (code %1). %2").arg(code).arg(tail.trimmed())
                       : QStringLiteral("Mirror closed.");
        m_stopping = false;
        emit changed();
    });
    m_proc->start(QStringLiteral("scrcpy"), args);
    m_status = QStringLiteral("Mirror starting. A scrcpy window will open.");
    m_fitTries = 0; m_fitOk = 0;
    m_fitState = m_fitW > 0 ? QStringLiteral("Waiting for the mirror window...") : QStringLiteral("Phone size unknown, window left to scrcpy.");
    if (m_fitW > 0) m_fitTimer.start();
    emit changed();
}

void PhoneMirror::stop()
{
    ++m_epoch;
    if (m_startPending) { m_startPending = false; setStatus(QStringLiteral("Mirror off.")); }
    if (!m_proc || m_proc->state() == QProcess::NotRunning) return;
    m_stopping = true;
    m_proc->terminate();
    QTimer::singleShot(2000, m_proc, [p = m_proc]() { if (p->state() != QProcess::NotRunning) p->kill(); });
}

void PhoneMirror::connectWireless(const QString &hostPort)
{
    const QString hp = hostPort.trimmed();
    if (hp.isEmpty() || !m_adb) return;
    setBusy(true);
    adb({QStringLiteral("connect"), hp}, [this](int, const QString &out) {
        m_busy = false;
        m_status = out.trimmed().left(200);
        emit changed();
        refresh();
    }, 12000);
}

void PhoneMirror::pairWireless(const QString &hostPort, const QString &code)
{
    const QString hp = hostPort.trimmed(), c = code.trimmed();
    if (hp.isEmpty() || c.isEmpty() || !m_adb) return;
    setBusy(true);
    // adb asks for the code when it is not given as an argument.
    adb({QStringLiteral("pair"), hp}, [this](int, const QString &out) {
        m_busy = false;
        m_status = QString(out).remove(QStringLiteral("Enter pairing code: ")).trimmed().left(200);
        emit changed();
    }, 20000, c.toUtf8() + '\n');
}

// Picks the phone's own address for adb: the Wi-Fi client address, or the hotspot address when the phone shares
// its connection. Mobile-data, tunnel and loopback interfaces are skipped.
QString PhoneMirror::pickPhoneAddress(const QString &out)
{
    const QRegularExpression re(QStringLiteral("^\\d+:\\s+(\\S+)\\s+inet (\\d+\\.\\d+\\.\\d+\\.\\d+)/"), QRegularExpression::MultilineOption);
    int bestScore = -1;
    QString best;
    auto it = re.globalMatch(out);
    while (it.hasNext()) {
        const auto m = it.next();
        const QString ifc = m.captured(1), ip = m.captured(2);
        int score = -1;
        if (ifc == QLatin1String("lo") || ifc.startsWith(QLatin1String("rmnet")) || ifc.startsWith(QLatin1String("ccmni")) || ifc.startsWith(QLatin1String("v4-"))
            || ifc.startsWith(QLatin1String("dummy")) || ifc.startsWith(QLatin1String("tun")) || ifc.startsWith(QLatin1String("clat")) || ip.startsWith(QLatin1String("127.")))
            continue;
        if (ifc == QLatin1String("wlan0")) score = 100;
        else if (ifc.startsWith(QLatin1String("swlan")) || ifc.startsWith(QLatin1String("softap")) || ifc.startsWith(QLatin1String("ap"))) score = 90;
        else if (ifc.startsWith(QLatin1String("wlan"))) score = 80;
        else if (ifc.startsWith(QLatin1String("eth"))) score = 60;
        else score = 20;   // rndis / usb tethering and anything unknown
        if (score > bestScore) { bestScore = score; best = ip; }
    }
    return best;
}

// USB phone to wireless in one go: tcpip 5555, read the phone's address (Wi-Fi or hotspot), adb connect.
void PhoneMirror::goWireless(const QString &serial)
{
    if (!m_adb) return;
    setBusy(true);
    setStatus(QStringLiteral("Switching to wireless..."));
    adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("ip"), QStringLiteral("-4"), QStringLiteral("-o"), QStringLiteral("addr"), QStringLiteral("show")},
        [this, serial](int, const QString &out) {
            const QString ip = pickPhoneAddress(out);
            if (ip.isEmpty()) { m_busy = false; m_status = QStringLiteral("Could not read the phone's network address. Turn on Wi-Fi, or its hotspot, and try again."); emit changed(); return; }
            adb({QStringLiteral("-s"), serial, QStringLiteral("tcpip"), QStringLiteral("5555")}, [this, ip](int, const QString &) {
                QTimer::singleShot(1200, this, [this, ip]() {
                    adb({QStringLiteral("connect"), ip + QStringLiteral(":5555")}, [this](int, const QString &out2) {
                        m_busy = false;
                        m_status = out2.trimmed().left(200) + QStringLiteral(" You can unplug the cable now.");
                        emit changed();
                        refresh();
                    }, 12000);
                });
            });
        });
}

void PhoneMirror::goUsb(const QString &serial)
{
    if (!m_adb) return;
    setBusy(true);
    adb({QStringLiteral("-s"), serial, QStringLiteral("usb")}, [this, serial](int, const QString &out) {
        // The phone restarts adbd in USB mode; the network link drops by itself, so just refresh.
        m_busy = false;
        m_status = out.trimmed().isEmpty() ? QStringLiteral("Wireless mode switched off. The phone now accepts USB only.") : out.trimmed().left(200);
        emit changed();
        QTimer::singleShot(1200, this, &PhoneMirror::refresh);
    }, 10000);
}

// ===================================================================================
// Typing, keys and links over adb
// ===================================================================================
void PhoneMirror::setKeyMethod(const QString &v)
{
    const QString m = (v == QLatin1String("kde") || v == QLatin1String("adb")) ? v : QStringLiteral("auto");
    if (m == m_keyMethod) return;
    m_keyMethod = m;
    m_set.setValue(QStringLiteral("remote/keyMethod"), m);
    emit changed();
}

void PhoneMirror::withDevice(std::function<void(const QString &)> fn)
{
    if (!m_adb) { fn(QString()); return; }
    const QString preferred = m_activeSerial;
    adb({QStringLiteral("devices")}, [fn, preferred](int code, const QString &out) {
        QString serial;
        if (code == 0) {
            for (const QString &line : out.split('\n', Qt::SkipEmptyParts)) {
                const QStringList tok = line.trimmed().split(QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
                if (tok.size() < 2 || tok[1] != QLatin1String("device")) continue;
                if (serial.isEmpty()) serial = tok[0];                  // the first usable phone ...
                if (tok[0] == preferred) { serial = tok[0]; break; }   // ... unless the one being mirrored is attached
            }
        }
        fn(serial);
    }, 5000);
}

void PhoneMirror::queueInput(std::function<void(std::function<void()>)> job)
{
    if (m_input.size() >= 64) return;   // a held key on a stalled link must not pile up
    m_input.append(std::move(job));
    runInput();
}

void PhoneMirror::runInput()
{
    if (m_inputBusy || m_input.isEmpty()) return;
    m_inputBusy = true;
    const auto job = m_input.takeFirst();
    job([this]() {
        m_inputBusy = false;
        runInput();
    });
}

// "input text" types into whatever field has focus, with any keyboard. A space must be written %s, and the whole
// text is single-quoted so the phone's shell leaves every other character alone. Lines become Enter, tabs become Tab.
void PhoneMirror::adbType(const QString &text)
{
    if (text.isEmpty()) return;
    for (const QChar c : text) {
        if (c.unicode() > 126 || (c.unicode() < 32 && c != QLatin1Char('\n') && c != QLatin1Char('\t') && c != QLatin1Char('\r'))) {
            emit inputError(QStringLiteral("adb can only type plain English letters, digits and symbols. Use the KDE Connect keyboard for other scripts."));
            return;
        }
    }
    queueInput([this, text](std::function<void()> done) {
    withDevice([this, text, done](const QString &serial) {
        if (serial.isEmpty()) { emit inputError(QStringLiteral("The phone is not on adb. Connect it with USB, or press Go wireless on the Screen page.")); done(); return; }
        QStringList parts;
        const QStringList lines = QString(text).remove('\r').split('\n');
        for (int i = 0; i < lines.size(); ++i) {
            const QStringList segs = lines[i].split('\t');
            for (int j = 0; j < segs.size(); ++j) {
                if (!segs[j].isEmpty()) { QString t = segs[j]; t.replace(' ', QLatin1String("%s")); parts << QStringLiteral("input text ") + shq(t); }
                if (j + 1 < segs.size()) parts << QStringLiteral("input keyevent 61");
            }
            if (i + 1 < lines.size()) parts << QStringLiteral("input keyevent 66");
        }
        if (parts.isEmpty()) { done(); return; }
        adbScript(serial, parts.join(QStringLiteral(" && ")), [this, done](int code, const QString &out) {
            if (code != 0 || out.contains(QLatin1String("Exception")) || out.contains(QLatin1String("error:")))
                emit inputError(QStringLiteral("Typing over adb failed: ") + out.trimmed().left(140));
            done();
        }, 20000);
    });
    });
}

void PhoneMirror::adbKey(int code)
{
    queueInput([this, code](std::function<void()> done) {
        withDevice([this, code, done](const QString &serial) {
            if (serial.isEmpty()) { emit inputError(QStringLiteral("The phone is not on adb. Connect it with USB, or press Go wireless on the Screen page.")); done(); return; }
            adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("input"), QStringLiteral("keyevent"), QString::number(code)}, [this, done](int c, const QString &out) {
                if (c != 0) emit inputError(QStringLiteral("Key over adb failed: ") + out.trimmed().left(140));
                done();
            }, 8000);
        });
    });
}

// Android 10+ stops apps from opening a page while they run in the background, so a link sent through KDE Connect
// often arrives only as a notification. Starting the browser through adb has no such limit.
void PhoneMirror::openUrlOnPhone(const QString &url)
{
    const QString u = url.trimmed();
    if (u.isEmpty()) return;
    withDevice([this, u](const QString &serial) {
        if (serial.isEmpty()) { emit urlOpened(false, u, QStringLiteral("no phone on adb")); return; }
        const QString cmd = QStringLiteral("input keyevent 224; am start -a android.intent.action.VIEW -d ") + shq(u);
        adbScript(serial, cmd, [this, u](int code, const QString &out) {
            const bool ok = code == 0 && out.contains(QLatin1String("Starting:")) && !out.contains(QLatin1String("Error"));
            emit urlOpened(ok, u, ok ? QString() : out.trimmed().left(140));
        }, 10000);
    });
}

// ===================================================================================
// Trusted hotspot: connect adb over Wi-Fi by itself, but only on the one network the user trusts
// ===================================================================================
QString PhoneMirror::parseSsid(const QString &out)
{
    // nmcli -t -f ACTIVE,SSID dev wifi  ->  "yes:My Phone"   (a colon inside the name arrives as "\:")
    for (const QString &line : out.split('\n', Qt::SkipEmptyParts)) {
        if (!line.startsWith(QLatin1String("yes:"))) continue;
        QString n = line.mid(4).trimmed();
        n.replace(QLatin1String("\\:"), QLatin1String(":"));
        return n;
    }
    return {};
}

void PhoneMirror::readSsid(std::function<void(const QString &)> done)
{
    if (!QStandardPaths::findExecutable(QStringLiteral("nmcli")).isEmpty()) {
        runTool(this, QStringLiteral("nmcli"), {QStringLiteral("-t"), QStringLiteral("-f"), QStringLiteral("ACTIVE,SSID"), QStringLiteral("dev"), QStringLiteral("wifi")},
                [done](int code, const QString &out) { done(code == 0 ? parseSsid(out) : QString()); }, 5000);
    } else if (!QStandardPaths::findExecutable(QStringLiteral("iwgetid")).isEmpty()) {
        runTool(this, QStringLiteral("iwgetid"), {QStringLiteral("-r")}, [done](int code, const QString &out) { done(code == 0 ? out.trimmed() : QString()); }, 5000);
    } else {
        done(QString());
    }
}

void PhoneMirror::updateHotspotTimer()
{
    if (m_autoHotspot && !m_trustedSsid.isEmpty()) {
        if (!m_hotspotTimer.isActive()) { m_hotspotTimer.start(); QTimer::singleShot(800, this, &PhoneMirror::hotspotStep); }
    } else {
        m_hotspotTimer.stop();
        setHotspotStatus(QString());
    }
}

void PhoneMirror::setTrustedSsid(const QString &v)
{
    const QString t = v.trimmed();
    if (t == m_trustedSsid) return;
    m_trustedSsid = t;
    m_set.setValue(QStringLiteral("hotspot/ssid"), t);
    updateHotspotTimer();
    emit changed();
}

void PhoneMirror::setAutoHotspot(bool v)
{
    if (v == m_autoHotspot) return;
    m_autoHotspot = v;
    m_set.setValue(QStringLiteral("hotspot/auto"), v);
    updateHotspotTimer();
    emit changed();
}

void PhoneMirror::trustCurrentNetwork()
{
    readSsid([this](const QString &ssid) {
        m_currentSsid = ssid;
        if (ssid.isEmpty()) { setHotspotStatus(QStringLiteral("Could not read the Wi-Fi name. Connect the PC to your phone's hotspot first (needs nmcli or iwgetid).")); emit changed(); return; }
        setTrustedSsid(ssid);
        setHotspotStatus(QStringLiteral("Trusted network set to \"%1\".").arg(ssid));
        emit changed();
    });
}

void PhoneMirror::checkHotspotNow() { hotspotPace(false); hotspotStep(); }

// While the phone is already connected over the trusted hotspot there is little to watch, so look less often.
void PhoneMirror::hotspotPace(bool connected)
{
    const int want = connected ? 30000 : 7000;
    if (m_hotspotTimer.interval() != want) m_hotspotTimer.setInterval(want);
}

void PhoneMirror::hotspotStep()
{
    if (!m_adb || m_trustedSsid.isEmpty() || m_hotspotBusy) return;
    m_hotspotBusy = true;
    readSsid([this](const QString &ssid) {
        m_currentSsid = ssid;
        if (ssid != m_trustedSsid) {
            m_hotspotBusy = false;
            hotspotPace(false);
            setHotspotStatus(ssid.isEmpty() ? QStringLiteral("Waiting for Wi-Fi...") : QStringLiteral("On \"%1\", not the trusted network. adb is left alone.").arg(ssid));
            emit changed();
            return;
        }
        // On the phone's own hotspot the phone is the PC's default gateway.
        runTool(this, QStringLiteral("ip"), {QStringLiteral("-4"), QStringLiteral("route"), QStringLiteral("show"), QStringLiteral("default")}, [this](int, const QString &out) {
            const QRegularExpressionMatch m = QRegularExpression(QStringLiteral("default via (\\d+\\.\\d+\\.\\d+\\.\\d+)")).match(out);
            if (!m.hasMatch()) { m_hotspotBusy = false; setHotspotStatus(QStringLiteral("On the trusted network, but no gateway address found.")); return; }
            const QString target = m.captured(1) + QStringLiteral(":5555");
            adb({QStringLiteral("devices")}, [this, target](int, const QString &list) {
                const QRegularExpression has(QRegularExpression::escape(target) + QStringLiteral("\\s+device\\b"));
                if (has.match(list).hasMatch()) { m_hotspotBusy = false; hotspotPace(true); setHotspotStatus(QStringLiteral("Phone connected over the hotspot (%1).").arg(target)); return; }
                setHotspotStatus(QStringLiteral("Connecting to %1...").arg(target));
                adb({QStringLiteral("connect"), target}, [this, target](int, const QString &res) {
                    m_hotspotBusy = false;
                    const bool ok = res.contains(QLatin1String("connected to"));
                    if (ok) {
                        hotspotPace(true);
                        setHotspotStatus(QStringLiteral("Phone connected over the hotspot (%1).").arg(target));
                        emit hotspotConnected(target);
                        refresh();
                    } else if (res.contains(QLatin1String("refused")) || res.contains(QLatin1String("10061"))) {
                        setHotspotStatus(QStringLiteral("The phone is not listening for adb over Wi-Fi. Plug in USB once and press Go wireless (it resets when the phone restarts)."));
                    } else {
                        setHotspotStatus(res.trimmed().left(160));
                    }
                }, 8000);
            }, 6000);
        }, 3000);
    });
}

// ===================================================================================
// NetWatch
// ===================================================================================
namespace {
QString genOfTech(const QString &t)
{
    if (t == QLatin1String("NR")) return QStringLiteral("5G");
    if (t == QLatin1String("LTE") || t == QLatin1String("LTE_CA")) return QStringLiteral("4G");
    if (t == QLatin1String("UMTS") || t == QLatin1String("HSDPA") || t == QLatin1String("HSUPA") || t == QLatin1String("HSPA") || t == QLatin1String("HSPAP")
        || t == QLatin1String("TD_SCDMA") || t.startsWith(QLatin1String("EVDO")) || t == QLatin1String("EHRPD") || t == QLatin1String("CDMA2000"))
        return QStringLiteral("3G");
    if (t == QLatin1String("GSM") || t == QLatin1String("GPRS") || t == QLatin1String("EDGE") || t == QLatin1String("CDMA") || t == QLatin1String("1XRTT"))
        return QStringLiteral("2G");
    return {};
}
QString firstCap(const QString &text, const QString &pattern)
{
    const QRegularExpressionMatch m = QRegularExpression(pattern).match(text);
    return m.hasMatch() ? m.captured(1) : QString();
}
}

NetWatch::NetWatch(bool demo, QObject *parent) : QObject(parent), m_demo(demo)
{
    m_enabled = m_set.value(QStringLiteral("netwatch/enabled"), true).toBool();
    m_notify = m_set.value(QStringLiteral("netwatch/notify"), true).toBool();
    m_timer.setInterval(5000);
    connect(&m_timer, &QTimer::timeout, this, &NetWatch::poll);
    if (m_demo) {
        m_live = true; m_gen = QStringLiteral("5G"); m_detail = QStringLiteral("5G non-standalone (LTE + NR)"); m_op = QStringLiteral("Jio True5G");
        m_via = QStringLiteral("display info"); m_note = QStringLiteral("Demo reading.");
        return;
    }
    if (m_enabled) { m_timer.start(); QTimer::singleShot(1500, this, &NetWatch::poll); }
}

void NetWatch::setEnabled(bool v)
{
    if (v == m_enabled) return;
    m_enabled = v;
    m_set.setValue(QStringLiteral("netwatch/enabled"), v);
    if (m_demo) { emit changed(); return; }
    if (v) { m_timer.start(); poll(); }
    else { m_timer.stop(); m_live = false; m_gen.clear(); m_detail.clear(); m_slots.clear(); m_note.clear(); m_misses = 0; m_stableGen.clear(); m_pendingGen.clear(); m_agree = 0; m_adbReady = false; }
    emit changed();
}

void NetWatch::setNotify(bool v)
{
    if (v == m_notify) return;
    m_notify = v;
    m_set.setValue(QStringLiteral("netwatch/notify"), v);
    emit changed();
}

void NetWatch::pollNow() { if (m_enabled && !m_demo) poll(); }

// How often to look: quickly while the window is open and a phone is on adb, slowly when nobody is looking
// or there is no phone to read. A reading is still taken, so the value is fresh the moment the window opens.
void NetWatch::pace()
{
    const int want = m_adbReady ? (m_active ? 5000 : 20000) : (m_active ? 10000 : 60000);
    if (m_timer.interval() != want) m_timer.setInterval(want);
}

void NetWatch::setActive(bool active)
{
    if (m_active == active) return;
    m_active = active;
    pace();
    if (active) pollNow();   // opening the window: refresh now rather than wait for the slow tick
}

void NetWatch::run(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs)
{
    Proc::run(this, QStringLiteral("adb"), args, std::move(done), timeoutMs);
}

void NetWatch::fail(const QString &why)
{
    m_busy = false;
    if (!m_enabled) return;   // a reply that arrived after the watch was switched off
    if (++m_misses >= 3 && (m_live || m_note != why)) {   // three misses in a row: stop claiming a live value
        m_live = false; m_gen.clear(); m_detail.clear(); m_slots.clear(); m_pendingGen.clear(); m_agree = 0;
        m_note = why;
        emit changed();
    }
}

void NetWatch::poll()
{
    if (m_busy || !m_enabled) return;
    if (QStandardPaths::findExecutable(QStringLiteral("adb")).isEmpty()) { fail(QStringLiteral("adb is not installed.")); return; }
    m_busy = true;
    run({QStringLiteral("devices")}, [this](int code, const QString &out) {
        QString serial;
        if (code == 0) {
            QStringList ok;
            for (const QString &line : out.split('\n', Qt::SkipEmptyParts)) {
                const QStringList tok = line.trimmed().split(QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
                if (tok.size() >= 2 && tok[1] == QLatin1String("device")) ok << tok[0];
            }
            serial = ok.contains(m_serial) ? m_serial : (ok.isEmpty() ? QString() : ok.first());
        }
        if (!m_enabled) { m_busy = false; return; }
        setAdbReady(!serial.isEmpty());
        pace();
        if (serial.isEmpty()) {
            // Wireless adb drops when the phone sleeps or changes network. Ask for the same address
            // again (at most every 20 s) instead of waiting for someone to press Go wireless.
            const QString last = m_set.value(QStringLiteral("netwatch/lastWireless")).toString();
            if (!last.isEmpty() && (!m_retry.isValid() || m_retry.elapsed() > 20000)) {
                m_retry.restart();
                run({QStringLiteral("connect"), last}, [this](int, const QString &) { m_busy = false; QTimer::singleShot(500, this, &NetWatch::poll); }, 4000);
                return;
            }
            fail(QStringLiteral("No phone on adb. Connect with USB, or press Go wireless, to see the real 5G/4G state."));
            return;
        }
        m_serial = serial;
        // Written only when it changes: setValue on every poll would rewrite the config file every few seconds.
        if (serial.contains(QLatin1Char(':')) && m_set.value(QStringLiteral("netwatch/lastWireless")).toString() != serial)
            m_set.setValue(QStringLiteral("netwatch/lastWireless"), serial);
        run({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("dumpsys"), QStringLiteral("telephony.registry")}, [this](int c2, const QString &dump) {
            const QList<Info> all = parse(dump);
            if (c2 != 0 || all.isEmpty()) { fail(QStringLiteral("The phone did not report its mobile network over adb.")); return; }
            commit(all);
        }, 8000);
    }, 5000);
}

// The phone's telephony registry has one block per SIM slot. Fields used, in order of trust:
//  1. the network registration of the packet-data domain: access technology NR = standalone 5G;
//  2. TelephonyDisplayInfo.overrideNetwork (NR_NSA, NR_ADVANCED, ...) and nrState=CONNECTED = non-standalone 5G,
//     which is what the status bar's "5G" icon follows;
//  3. an operator name carrying "5G" (e.g. "Jio True5G"), used only when the fields above do not say.
QList<NetWatch::Info> NetWatch::parse(const QString &dump)
{
    QStringList chunks = dump.split(QRegularExpression(QStringLiteral("(?=Phone Id=\\d)")), Qt::SkipEmptyParts);
    chunks.erase(std::remove_if(chunks.begin(), chunks.end(), [](const QString &c) { return !c.contains(QLatin1String("mServiceState")); }), chunks.end());
    if (chunks.isEmpty() && dump.contains(QLatin1String("mServiceState"))) chunks << dump;

    QList<Info> out;
    int idx = 0;
    for (const QString &c : std::as_const(chunks)) {
        Info i;
        i.slot = firstCap(c, QStringLiteral("^Phone Id=(\\d+)")).isEmpty() ? idx : firstCap(c, QStringLiteral("^Phone Id=(\\d+)")).toInt();
        ++idx;
        QString op = firstCap(c, QStringLiteral("mOperatorAlphaLong=([^,}]*)"));
        if (op.isEmpty()) op = firstCap(c, QStringLiteral("mOperatorAlphaLongRaw=([^,}]*)"));
        i.op = op.trimmed();
        i.dataSim = firstCap(c, QStringLiteral("mDataConnectionState=(\\d+)")) == QLatin1String("2");

        // The packet-data registration over the mobile network.
        QString tech, nr;
        const int at = c.indexOf(QLatin1String("domain=PS transportType=WWAN"));
        if (at >= 0) {
            int end = c.indexOf(QLatin1String("NetworkRegistrationInfo"), at + 10);
            const QString seg = c.mid(at, (end < 0 ? 1800 : qMin(end - at, 1800)));
            tech = firstCap(seg, QStringLiteral("accessNetworkTechnology=([A-Z_0-9]+)"));
            nr = firstCap(seg, QStringLiteral("nrState=([A-Z_]+)"));
        }
        const QString override_ = firstCap(c, QStringLiteral("overrideNetwork=([A-Z_]+)"));
        const QString shown = firstCap(c, QStringLiteral("\\bnetwork=([A-Z_]+)"));
        if (tech.isEmpty() || tech == QLatin1String("UNKNOWN")) tech = shown;

        const bool opSays5g = i.op.contains(QLatin1String("5G"), Qt::CaseInsensitive);
        if (tech == QLatin1String("NR")) { i.gen = QStringLiteral("5G"); i.detail = QStringLiteral("5G standalone (NR)"); i.via = QStringLiteral("network registration"); }
        else if (override_.startsWith(QLatin1String("NR"))) {
            i.gen = QStringLiteral("5G"); i.detail = override_ == QLatin1String("NR_ADVANCED") ? QStringLiteral("5G+ (advanced)") : QStringLiteral("5G non-standalone (LTE + NR)");
            i.via = QStringLiteral("display info (overrideNetwork=%1)").arg(override_);
        }
        else if (nr == QLatin1String("CONNECTED")) { i.gen = QStringLiteral("5G"); i.detail = QStringLiteral("5G non-standalone (LTE + NR)"); i.via = QStringLiteral("nrState=CONNECTED"); }
        else if (!genOfTech(tech).isEmpty()) {
            i.gen = genOfTech(tech);
            i.detail = tech == QLatin1String("LTE_CA") ? QStringLiteral("4G+ (LTE carrier aggregation)") : tech == QLatin1String("LTE") ? QStringLiteral("4G (LTE)") : tech;
            i.via = QStringLiteral("access technology (%1)").arg(tech);
            if (i.gen == QLatin1String("4G") && opSays5g) { i.gen = QStringLiteral("5G"); i.detail = QStringLiteral("5G (carrier name says so)"); i.via = QStringLiteral("operator name"); }
        }
        else if (opSays5g) { i.gen = QStringLiteral("5G"); i.detail = QStringLiteral("5G (carrier name says so)"); i.via = QStringLiteral("operator name"); }
        else if (i.op.contains(QLatin1String("4G"), Qt::CaseInsensitive)) { i.gen = QStringLiteral("4G"); i.detail = QStringLiteral("4G (carrier name says so)"); i.via = QStringLiteral("operator name"); }
        i.valid = !i.gen.isEmpty();
        out << i;
    }
    return out;
}

NetWatch::Info NetWatch::chooseData(const QList<Info> &all)
{
    for (const Info &i : all) if (i.valid && i.dataSim) return i;
    for (const Info &i : all) if (i.valid) return i;
    return {};
}

void NetWatch::commit(const QList<Info> &all)
{
    m_busy = false;
    if (!m_enabled) return;
    const Info d = chooseData(all);
    if (!d.valid) { fail(QStringLiteral("The phone is not registered on a mobile network (no signal, flight mode, or Wi-Fi only).")); return; }
    m_misses = 0;
    QVariantList simSlots;
    for (const Info &i : all)
        simSlots.append(QVariantMap{{"slot", i.slot + 1}, {"op", i.op}, {"gen", i.gen}, {"detail", i.detail}, {"data", i.dataSim}});
    m_slots = simSlots;
    // Everything on screen comes from the same, latest reading, so the big label, the detail line and the SIM
    // rows never disagree with each other.
    m_gen = d.gen; m_op = d.op; m_detail = d.detail; m_via = d.via;
    m_note = all.size() > 1 ? (d.dataSim ? QStringLiteral("Showing the SIM that carries mobile data.") : QStringLiteral("Could not tell which SIM carries data; showing the first registered one."))
                            : QString();
    m_live = true;

    // Only the announcement is held back: a change must be seen twice in a row (about 10 s), so a one-off glitch stays quiet.
    if (m_stableGen.isEmpty()) m_stableGen = d.gen;
    else if (d.gen == m_stableGen) { m_pendingGen.clear(); m_agree = 0; }
    else {
        if (m_pendingGen == d.gen) ++m_agree; else { m_pendingGen = d.gen; m_agree = 1; }
        if (m_agree >= 2) {
            const QString from = m_stableGen;
            m_stableGen = d.gen; m_pendingGen.clear(); m_agree = 0;
            const QString text = QStringLiteral("Phone network changed: %1 to %2 (%3)").arg(from, d.gen, d.op.isEmpty() ? d.detail : d.op);
            emit generationChanged(from, d.gen, text);
            if (m_notify) sendDesktopNotification(QStringLiteral("Phone network: ") + d.gen, text);
        }
    }
    emit changed();
}

void NetWatch::sendDesktopNotification(const QString &summary, const QString &body)
{
    QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.Notifications"), QStringLiteral("/org/freedesktop/Notifications"),
                                                    QStringLiteral("org.freedesktop.Notifications"), QStringLiteral("Notify"));
    m << QStringLiteral("MRX Connect") << uint(0) << QStringLiteral("mrx-connect") << summary << body << QStringList() << QVariantMap() << int(5000);
    QDBusConnection::sessionBus().asyncCall(m);
}

// ===================================================================================
// AdbFiles
// ===================================================================================
void AdbFiles::run(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs)
{
    Proc::run(this, QStringLiteral("adb"), args, std::move(done), timeoutMs);
}

void AdbFiles::list(const QString &serial, const QString &path)
{
    if (serial.isEmpty()) return;
    QString p = path.isEmpty() ? QStringLiteral("/sdcard") : path;
    while (p.size() > 1 && p.endsWith('/')) p.chop(1);
    m_listing = true; emit changed();
    // -L follows symlinks, so a linked folder (common on Android) is listed as a folder and can be opened. A broken
    // link prints an "ls:" error line; those lines are skipped instead of failing the whole listing.
    const int request = ++m_listRequest;
    auto parse = [this, p, request](int code, const QString &out, bool lastTry, const std::function<void()> &retry) {
        if (request != m_listRequest) return;
        // adb's own messages (the phone went away, not authorised) are not file names.
        if (code != 0 && (out.startsWith(QLatin1String("adb: ")) || out.startsWith(QLatin1String("error: ")))) {
            m_listing = false;
            m_status = QStringLiteral("Cannot open %1: %2").arg(p, out.trimmed().left(120));
            emit changed();
            return;
        }
        QVariantList dirs, files;
        for (const QString &l : out.split('\n', Qt::SkipEmptyParts)) {
            const QString name = l.trimmed();
            if (name.isEmpty() || name.startsWith(QLatin1String("ls:"))) continue;
            if (name.endsWith('/')) dirs.append(QVariantMap{{"name", name.chopped(1)}, {"dir", true}});
            else files.append(QVariantMap{{"name", name}, {"dir", false}});
        }
        const bool unknownOpt = out.contains(QLatin1String("Unknown option")) || out.contains(QLatin1String("Usage:"));
        if (unknownOpt && !lastTry) { retry(); return; }
        m_listing = false;
        if (dirs.isEmpty() && files.isEmpty() && (out.contains(QLatin1String("No such file")) || out.contains(QLatin1String("Permission denied")) || out.contains(QLatin1String("Not a directory")))) {
            m_status = QStringLiteral("Cannot open %1: %2").arg(p, out.trimmed().left(120));
            emit changed();
            return;
        }
        m_entries = dirs + files;
        m_path = p;
        if (!m_transfer) m_status.clear();
        emit changed();
    };
    run({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("ls -1ApL ") + shq(p + QLatin1Char('/'))},
        [this, serial, p, parse](int code, const QString &out) {
            parse(code, out, false, [this, serial, p, parse]() {
                run({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("ls -1Ap ") + shq(p + QLatin1Char('/'))},
                    [parse](int code2, const QString &out2) { parse(code2, out2, true, []() {}); }, 15000);
            });
        }, 15000);
}

QString AdbFiles::speedOf(const QString &out)
{
    // "1 file pushed, 0 skipped. 23.4 MB/s (123456 bytes in 0.005s)"
    const QRegularExpressionMatch m = QRegularExpression("(\\d+(?:\\.\\d+)? [KMG]?B/s)").match(out);
    return m.hasMatch() ? m.captured(1) : QString();
}

void AdbFiles::push(const QString &serial, const QVariantList &localFiles, const QString &remoteDir)
{
    if (m_transfer || serial.isEmpty()) return;
    m_queue.clear(); m_speeds.clear(); m_failure.clear(); m_okCount = 0;
    for (const QVariant &v : localFiles) {
        const QString local = v.typeId() == QMetaType::QUrl ? v.toUrl().toLocalFile() : (v.toString().startsWith("file:") ? QUrl(v.toString()).toLocalFile() : v.toString());
        if (local.isEmpty()) continue;
        m_queue.append({{QStringLiteral("-s"), serial, QStringLiteral("push"), local, remoteDir + QLatin1Char('/')}, QFileInfo(local).fileName()});
    }
    m_total = m_queue.size();
    if (m_total == 0) return;
    m_transfer = true;
    next();
}

void AdbFiles::pull(const QString &serial, const QStringList &remotePaths, const QString &localDir)
{
    if (m_transfer || serial.isEmpty()) return;
    QDir().mkpath(localDir);
    m_queue.clear(); m_speeds.clear(); m_failure.clear(); m_okCount = 0;
    // adb overwrites without asking, so every file gets a name that is still free.
    QStringList taken;
    for (const QString &r : remotePaths) {
        const QString target = FileOps::uniqueName(localDir, r.section('/', -1), taken);
        taken << target;
        m_queue.append({{QStringLiteral("-s"), serial, QStringLiteral("pull"), r, target}, r.section('/', -1)});
    }
    m_total = m_queue.size();
    if (m_total == 0) return;
    m_transfer = true;
    next();
}

void AdbFiles::next()
{
    if (m_queue.isEmpty()) {
        m_transfer = false;
        m_status = QStringLiteral("%1 of %2 done").arg(m_okCount).arg(m_total) + (m_speeds.isEmpty() ? QString() : QStringLiteral("  ·  ") + m_speeds.last());
        if (!m_failure.isEmpty()) m_status += QStringLiteral("  ·  ") + m_failure;
        emit changed();
        return;
    }
    const Job job = m_queue.takeFirst();
    m_status = QStringLiteral("(%1/%2) %3").arg(m_total - m_queue.size()).arg(m_total).arg(job.label);
    emit changed();
    run(job.args, [this, job](int code, const QString &out) {
        if (code == 0) { ++m_okCount; const QString s = speedOf(out); if (!s.isEmpty()) m_speeds << s; }
        else m_failure = QStringLiteral("Failed: ") + job.label + QStringLiteral(" - ") + out.trimmed().left(120);
        next();
    }, 3600 * 1000);
}
