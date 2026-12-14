#include "screen.h"
#ifdef MRX_HAVE_XCB
#include <xcb/xcb.h>
#endif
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
// The mirror window is made exactly phone-shaped and given a fixed size. A tiling window manager then floats it
// at that size instead of stretching or letterboxing it into a tile, so there are no empty bands around the phone.
namespace {
bool classMatches(xcb_connection_t *c, xcb_window_t w, const QByteArray &want)
{
    xcb_get_property_cookie_t ck = xcb_get_property(c, 0, w, XCB_ATOM_WM_CLASS, XCB_ATOM_STRING, 0, 64);
    xcb_get_property_reply_t *r = xcb_get_property_reply(c, ck, nullptr);
    if (!r) return false;
    const QByteArray v(static_cast<const char *>(xcb_get_property_value(r)), xcb_get_property_value_length(r));
    free(r);
    return v.split('\0').contains(want);
}

xcb_window_t findByClass(xcb_connection_t *c, xcb_window_t parent, const QByteArray &cls, int depth)
{
    xcb_query_tree_reply_t *tree = xcb_query_tree_reply(c, xcb_query_tree(c, parent), nullptr);
    if (!tree) return 0;
    xcb_window_t *kids = xcb_query_tree_children(tree);
    const int n = xcb_query_tree_children_length(tree);
    xcb_window_t found = 0;
    for (int i = n - 1; i >= 0 && !found; --i) {
        if (classMatches(c, kids[i], cls)) found = kids[i];
        else if (depth < 2) found = findByClass(c, kids[i], cls, depth + 1);   // clients may sit inside a window-manager frame
    }
    free(tree);
    return found;
}

bool applyFit(const QByteArray &cls, int x, int y, int w, int h)
{
    int screenNum = 0;
    xcb_connection_t *c = xcb_connect(nullptr, &screenNum);
    if (!c || xcb_connection_has_error(c)) { if (c) xcb_disconnect(c); return false; }
    xcb_screen_iterator_t it = xcb_setup_roots_iterator(xcb_get_setup(c));
    for (int i = 0; i < screenNum; ++i) xcb_screen_next(&it);
    const xcb_window_t win = findByClass(c, it.data->root, cls, 0);
    if (!win) { xcb_disconnect(c); return false; }

    // WM_NORMAL_HINTS: flags, 4 legacy ints, min w/h, max w/h, increments, aspects, base, gravity (18 words).
    // minimum == maximum is the ICCCM way to say "fixed size".
    uint32_t hints[18] = {};
    hints[0] = 8 /*PSize*/ | 16 /*PMinSize*/ | 32 /*PMaxSize*/;
    hints[3] = uint32_t(w); hints[4] = uint32_t(h);
    hints[5] = uint32_t(w); hints[6] = uint32_t(h);
    hints[7] = uint32_t(w); hints[8] = uint32_t(h);
    xcb_change_property(c, XCB_PROP_MODE_REPLACE, win, XCB_ATOM_WM_NORMAL_HINTS, XCB_ATOM_WM_SIZE_HINTS, 32, 18, hints);
    const uint32_t geom[4] = {uint32_t(x), uint32_t(y), uint32_t(w), uint32_t(h)};
    xcb_configure_window(c, win, XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y | XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, geom);
    xcb_flush(c);
    xcb_disconnect(c);
    return true;
}
}
#endif

PhoneMirror::PhoneMirror(QObject *parent) : QObject(parent)
{
    probeTools();
    m_fitTimer.setInterval(120);
    connect(&m_fitTimer, &QTimer::timeout, this, &PhoneMirror::fitStep);
}

void PhoneMirror::fitStep()
{
#ifdef MRX_HAVE_XCB
    if (!running() || m_fitW <= 0 || ++m_fitTries > 70) { m_fitTimer.stop(); return; }   // gives up after about 8 s
    if (applyFit("mrx-mirror", m_fitX, m_fitY, m_fitW, m_fitH)) m_fitTimer.stop();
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

void PhoneMirror::adb(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs)
{
    auto *p = new QProcess(this);
    p->setProcessChannelMode(QProcess::MergedChannels);
    auto *t = new QTimer(p);
    t->setSingleShot(true);
    connect(t, &QTimer::timeout, p, [p]() { p->kill(); });
    connect(p, &QProcess::errorOccurred, this, [p, done](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { done(-1, QStringLiteral("adb could not be started")); p->deleteLater(); }
    });
    connect(p, &QProcess::finished, this, [p, done](int code, QProcess::ExitStatus) {
        done(code, QString::fromLocal8Bit(p->readAll()));
        p->deleteLater();
    });
    p->start(QStringLiteral("adb"), args);
    t->start(timeoutMs);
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
        emit changed();
    });
}

void PhoneMirror::start(const QString &serial)
{
    if (running()) return;
    probeTools();
    if (!m_scrcpy) { setStatus(QStringLiteral("scrcpy is not installed.")); return; }
    QString model = serial;
    for (const QVariant &d : std::as_const(m_devices)) if (d.toMap().value("serial") == serial) model = d.toMap().value("model").toString();
    setStatus(QStringLiteral("Starting the mirror..."));
    // The window is sized to the phone's own shape, so a tiling window manager has nothing to letterbox.
    adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("wm"), QStringLiteral("size")},
        [this, serial, model](int code, const QString &out) {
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
    m_fitTries = 0;
    if (m_fitW > 0) m_fitTimer.start();
    emit changed();
}

void PhoneMirror::stop()
{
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
    adb({QStringLiteral("pair"), hp, c}, [this](int, const QString &out) {
        m_busy = false;
        m_status = out.trimmed().left(200);
        emit changed();
    }, 20000);
}

// USB phone to wireless in one go: tcpip 5555, read the Wi-Fi address, adb connect.
void PhoneMirror::goWireless(const QString &serial)
{
    if (!m_adb) return;
    setBusy(true);
    setStatus(QStringLiteral("Switching to wireless..."));
    adb({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("ip"), QStringLiteral("-f"), QStringLiteral("inet"), QStringLiteral("addr"), QStringLiteral("show"), QStringLiteral("wlan0")},
        [this, serial](int, const QString &out) {
            const QRegularExpressionMatch m = QRegularExpression("inet (\\d+\\.\\d+\\.\\d+\\.\\d+)/").match(out);
            if (!m.hasMatch()) { m_busy = false; m_status = QStringLiteral("Could not read the phone's Wi-Fi address. Is Wi-Fi on?"); emit changed(); return; }
            const QString ip = m.captured(1);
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
// AdbFiles
// ===================================================================================
void AdbFiles::run(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs)
{
    auto *p = new QProcess(this);
    p->setProcessChannelMode(QProcess::MergedChannels);
    auto *t = new QTimer(p);
    t->setSingleShot(true);
    connect(t, &QTimer::timeout, p, [p]() { p->kill(); });
    connect(p, &QProcess::errorOccurred, this, [p, done](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { done(-1, QStringLiteral("adb could not be started")); p->deleteLater(); }
    });
    connect(p, &QProcess::finished, this, [p, done](int code, QProcess::ExitStatus) { done(code, QString::fromLocal8Bit(p->readAll())); p->deleteLater(); });
    p->start(QStringLiteral("adb"), args);
    t->start(timeoutMs);
}

static QString shq(const QString &s) { QString q = s; q.replace('\'', "'\\''"); return QLatin1Char('\'') + q + QLatin1Char('\''); }

void AdbFiles::list(const QString &serial, const QString &path)
{
    if (serial.isEmpty()) return;
    QString p = path.isEmpty() ? QStringLiteral("/sdcard") : path;
    while (p.size() > 1 && p.endsWith('/')) p.chop(1);
    m_busy = true; emit changed();
    run({QStringLiteral("-s"), serial, QStringLiteral("shell"), QStringLiteral("ls -1Ap ") + shq(p + QLatin1Char('/'))},
        [this, p](int code, const QString &out) {
            m_busy = false;
            if (code != 0 || out.contains(QLatin1String("No such file")) || out.contains(QLatin1String("Permission denied"))) {
                m_status = QStringLiteral("Cannot open %1: %2").arg(p, out.trimmed().left(120));
                emit changed();
                return;
            }
            QVariantList dirs, files;
            for (const QString &l : out.split('\n', Qt::SkipEmptyParts)) {
                const QString name = l.trimmed();
                if (name.isEmpty()) continue;
                if (name.endsWith('/')) dirs.append(QVariantMap{{"name", name.chopped(1)}, {"dir", true}});
                else files.append(QVariantMap{{"name", name}, {"dir", false}});
            }
            m_entries = dirs + files;
            m_path = p;
            m_status.clear();
            emit changed();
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
    if (m_busy || serial.isEmpty()) return;
    m_queue.clear(); m_speeds.clear(); m_okCount = 0;
    for (const QVariant &v : localFiles) {
        const QString local = v.typeId() == QMetaType::QUrl ? v.toUrl().toLocalFile() : (v.toString().startsWith("file:") ? QUrl(v.toString()).toLocalFile() : v.toString());
        if (local.isEmpty()) continue;
        m_queue.append({{QStringLiteral("-s"), serial, QStringLiteral("push"), local, remoteDir + QLatin1Char('/')}, QFileInfo(local).fileName()});
    }
    m_total = m_queue.size();
    if (m_total == 0) return;
    m_busy = true;
    next();
}

void AdbFiles::pull(const QString &serial, const QStringList &remotePaths, const QString &localDir)
{
    if (m_busy || serial.isEmpty()) return;
    QDir().mkpath(localDir);
    m_queue.clear(); m_speeds.clear(); m_okCount = 0;
    for (const QString &r : remotePaths)
        m_queue.append({{QStringLiteral("-s"), serial, QStringLiteral("pull"), r, localDir}, r.section('/', -1)});
    m_total = m_queue.size();
    if (m_total == 0) return;
    m_busy = true;
    next();
}

void AdbFiles::next()
{
    if (m_queue.isEmpty()) {
        m_busy = false;
        m_status = QStringLiteral("%1 of %2 done").arg(m_okCount).arg(m_total) + (m_speeds.isEmpty() ? QString() : QStringLiteral("  ·  ") + m_speeds.last());
        emit changed();
        return;
    }
    const Job job = m_queue.takeFirst();
    m_status = QStringLiteral("(%1/%2) %3").arg(m_total - m_queue.size()).arg(m_total).arg(job.label);
    emit changed();
    run(job.args, [this, job](int code, const QString &out) {
        if (code == 0) { ++m_okCount; const QString s = speedOf(out); if (!s.isEmpty()) m_speeds << s; }
        else m_status = QStringLiteral("Failed: ") + job.label + QStringLiteral(" - ") + out.trimmed().left(120);
        next();
    }, 3600 * 1000);
}
