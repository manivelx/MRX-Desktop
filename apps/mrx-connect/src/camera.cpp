#include "camera.h"
#include "proc.h"
#include "screen.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QScreen>
#include <QStandardPaths>
#include <csignal>
#include <sys/prctl.h>

namespace {
const char *kCardLabel = "MRX Phone Camera";
const char *kWinClass = "mrx-camera";
const char *kWinTitle = "MRX Camera - ";

QString readLine(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return {};
    return QString::fromUtf8(f.readLine()).trimmed();
}
}

PhoneCamera::PhoneCamera(QObject *parent) : QObject(parent)
{
    // Every value is saved only when the user changes it, never on a timer.
    m_cameraId = m_set.value(QStringLiteral("camera/id")).toString();
    m_facing = m_set.value(QStringLiteral("camera/facing"), m_facing).toString();
    m_size = m_set.value(QStringLiteral("camera/size"), m_size).toString();
    m_fps = m_set.value(QStringLiteral("camera/fps"), m_fps).toInt();
    m_quality = qBound(1, m_set.value(QStringLiteral("camera/quality"), m_quality).toInt(), 40);
    m_rotation = m_set.value(QStringLiteral("camera/rotation"), 0).toInt();
    if (m_rotation != 0 && m_rotation != 90 && m_rotation != 180 && m_rotation != 270) m_rotation = 0;
    m_flip = m_set.value(QStringLiteral("camera/flip"), false).toBool();
    m_preview = m_set.value(QStringLiteral("camera/preview"), true).toBool();   // a floating self-view, unless switched off
    m_virtual = m_set.value(QStringLiteral("camera/virtual"), true).toBool();

    m_fitTimer.setInterval(120);
    connect(&m_fitTimer, &QTimer::timeout, this, &PhoneCamera::fitStep);
    m_liveTimer.setSingleShot(true);
    m_liveTimer.setInterval(2200);
    connect(&m_liveTimer, &QTimer::timeout, this, [this]() {
        if (!m_proc || m_proc->state() == QProcess::NotRunning) return;
        m_starting = false;
        m_live = true;
        m_wasLive = true;
        setStatus(m_virtual ? QStringLiteral("Live. Pick \"%1\" as the camera in your meeting app.").arg(QLatin1String(kCardLabel))
                            : QStringLiteral("Live in the preview window."));
        if (!m_quiet)   // a restart after a setting change is not news
            Proc::notify(QStringLiteral("Phone camera is live"),
                         m_virtual ? QStringLiteral("Meeting apps can use \"%1\" now.").arg(QLatin1String(kCardLabel)) : QStringLiteral("Preview window only."), 4000);
        m_quiet = false;
        emit changed();
    });
    m_restartTimer.setSingleShot(true);
    m_restartTimer.setInterval(700);
    connect(&m_restartTimer, &QTimer::timeout, this, [this]() {
        // With no process there is nothing to restart: a start still on its way reads the new settings.
        if (!m_proc || m_proc->state() == QProcess::NotRunning) return;
        stop();
        m_restartPending = true;   // after stop(), which clears it for the user's own Stop
    });
    // No tool probing here: the Screen page and start() do it when the camera is actually wanted, so the
    // app's own start-up does not spawn scrcpy.
}

PhoneCamera::~PhoneCamera()
{
    // The phone camera must never stay on after the app is gone.
    if (m_proc && m_proc->state() != QProcess::NotRunning) {
        m_stopping = true;
        m_proc->terminate();
        if (!m_proc->waitForFinished(1500)) { m_proc->kill(); m_proc->waitForFinished(500); }
    }
}

void PhoneCamera::save(const char *key, const QVariant &v) { m_set.setValue(QString::fromLatin1(key), v); }

void PhoneCamera::setSize(const QString &v) { if (v != m_size) { m_size = v; save("camera/size", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setFps(int v) { if (v != m_fps) { m_fps = v; save("camera/fps", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setQuality(int v) { v = qBound(1, v, 40); if (v != m_quality) { m_quality = v; save("camera/quality", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setRotation(int v) { v = ((v % 360) + 360) % 360; if (v != m_rotation) { m_rotation = v; save("camera/rotation", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setFlip(bool v) { if (v != m_flip) { m_flip = v; save("camera/flip", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setPreview(bool v) { if (v != m_preview) { m_preview = v; save("camera/preview", v); emit changed(); scheduleRestart(); } }
void PhoneCamera::setVirtualCam(bool v) { if (v != m_virtual) { m_virtual = v; save("camera/virtual", v); emit changed(); scheduleRestart(); } }

void PhoneCamera::selectCamera(const QString &id, const QString &facing)
{
    if (id == m_cameraId && facing == m_facing) return;
    m_cameraId = id;
    m_facing = facing.isEmpty() ? QStringLiteral("front") : facing;
    save("camera/id", m_cameraId);
    save("camera/facing", m_facing);
    emit changed();
    scheduleRestart();
}

// A change while the camera is live applies after a short pause, so several clicks in a row restart it once.
void PhoneCamera::scheduleRestart()
{
    if (running() && !m_stopping) m_restartTimer.start();
}

// ---- tools, version and the virtual webcam device -------------------------------------------------------
void PhoneCamera::refresh()
{
    probeTools();
    checkSink();
}

bool PhoneCamera::versionOk(const QString &out, QString *shortVersion)
{
    const QRegularExpressionMatch m = QRegularExpression(QStringLiteral("scrcpy\\s+v?(\\d+)\\.(\\d+)(?:\\.(\\d+))?")).match(out);
    if (!m.hasMatch()) { if (shortVersion) shortVersion->clear(); return true; }   // unreadable: do not block, scrcpy itself will say
    if (shortVersion) *shortVersion = m.captured(1) + QLatin1Char('.') + m.captured(2) + (m.captured(3).isEmpty() ? QString() : QLatin1Char('.') + m.captured(3));
    const int major = m.captured(1).toInt(), minor = m.captured(2).toInt();
    return major > 2 || (major == 2 && minor >= 2);
}

void PhoneCamera::probeTools()
{
    m_scrcpy = !QStandardPaths::findExecutable(QStringLiteral("scrcpy")).isEmpty();
    if (!m_scrcpy) { m_version.clear(); m_cameraOk = true; emit changed(); return; }
    Proc::run(this, QStringLiteral("scrcpy"), {QStringLiteral("--version")}, [this](int code, const QString &out) {
        if (code == 0) { m_cameraOk = versionOk(out, &m_version); emit changed(); }
    }, 5000);
}

// v4l2loopback devices show up under /sys/class/video4linux with the label given at modprobe time. The device
// named "MRX Phone Camera" wins; any other loopback device is used when that one does not exist.
void PhoneCamera::checkSink()
{
    const QString sys = qEnvironmentVariable("MRX_V4L2_SYSFS", QStringLiteral("/sys/class/video4linux"));
    const QString dev = qEnvironmentVariable("MRX_V4L2_DEVDIR", QStringLiteral("/dev"));
    QString best, other, blocked;
    const QStringList entries = QDir(sys).entryList({QStringLiteral("video*")}, QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &e : entries) {
        const QString name = readLine(sys + QLatin1Char('/') + e + QStringLiteral("/name"));
        const QString node = dev + QLatin1Char('/') + e;
        const bool mine = name == QLatin1String(kCardLabel);
        const bool loop = mine || name.contains(QLatin1String("loopback"), Qt::CaseInsensitive) || name.startsWith(QLatin1String("Dummy video device"));
        if (!loop) continue;
        if (!QFileInfo::exists(node) || !QFileInfo(node).isWritable()) { blocked = node; continue; }
        if (mine && best.isEmpty()) best = node;
        else if (other.isEmpty()) other = node;
    }
    const QString pick = best.isEmpty() ? other : best;
    m_sinkReady = !pick.isEmpty();
    m_sinkDevice = pick;
    if (m_sinkReady) m_sinkNote = best.isEmpty() ? QStringLiteral("Using %1 (a virtual webcam without the MRX label).").arg(pick) : QStringLiteral("Virtual webcam ready: %1").arg(pick);
    else if (!blocked.isEmpty()) m_sinkNote = QStringLiteral("%1 exists, but this user cannot write to it. Add your user to the video group, then log in again.").arg(blocked);
    else m_sinkNote = QStringLiteral("No virtual webcam yet. It needs the v4l2loopback kernel module (setup commands below).");
    emit changed();
}

// ---- camera list ------------------------------------------------------------------------------------
// scrcpy --list-cameras prints lines like
//     --camera-id=1    (front, 3264x2448, fps=[15, 24, 30])
// and --list-camera-sizes repeats each camera line followed by "- 1920x1080" lines (high-speed modes are
// listed with their own frame rates and are skipped here). The parser takes what it recognises and ignores the rest.
QVariantList PhoneCamera::parseCameras(const QString &listOutput, const QString &sizesOutput)
{
    static const QRegularExpression head(QStringLiteral("--camera-id=(\\S+)\\s*\\(\\s*(\\w+)\\s*,\\s*(\\d+x\\d+)\\s*,\\s*fps=\\[([^\\]]*)\\]"));
    static const QRegularExpression sizeLine(QStringLiteral("^\\s*-\\s*(\\d+x\\d+)\\s*$"));
    struct Cam { QString id, facing, maxSize; QList<int> fps; QStringList sizes; };
    QList<Cam> cams;
    for (const QString &line : listOutput.split(QLatin1Char('\n'))) {
        const QRegularExpressionMatch m = head.match(line);
        if (!m.hasMatch()) continue;
        Cam c;
        c.id = m.captured(1); c.facing = m.captured(2).toLower(); c.maxSize = m.captured(3);
        for (const QString &f : m.captured(4).split(QLatin1Char(','), Qt::SkipEmptyParts)) { const int n = f.trimmed().toInt(); if (n > 0) c.fps << n; }
        cams << c;
    }
    int cur = -1;
    bool skipping = false;
    for (const QString &line : sizesOutput.split(QLatin1Char('\n'))) {
        const QRegularExpressionMatch m = head.match(line);
        if (m.hasMatch()) {
            cur = -1; skipping = false;
            for (int i = 0; i < cams.size(); ++i) if (cams[i].id == m.captured(1)) cur = i;
            continue;
        }
        if (line.contains(QLatin1String("high speed"), Qt::CaseInsensitive)) { skipping = true; continue; }
        const QRegularExpressionMatch s = sizeLine.match(line);
        if (cur >= 0 && !skipping && s.hasMatch()) cams[cur].sizes << s.captured(1);
    }
    QHash<QString, int> perFacing;
    for (const Cam &c : std::as_const(cams)) ++perFacing[c.facing];
    QVariantList out;
    for (const Cam &c : std::as_const(cams)) {
        QVariantList fps, sizes;
        for (int f : c.fps) fps << f;
        for (const QString &s : c.sizes) sizes << s;
        QString label = c.facing.isEmpty() ? QStringLiteral("Camera") : c.facing.left(1).toUpper() + c.facing.mid(1);
        if (perFacing.value(c.facing) > 1) label += QStringLiteral(" ") + c.id;
        out.append(QVariantMap{{"id", c.id}, {"facing", c.facing}, {"label", label}, {"maxSize", c.maxSize}, {"fps", fps}, {"sizes", sizes}});
    }
    return out;
}

const QVariantMap PhoneCamera::selectedCamera() const
{
    for (const QVariant &v : m_cameras) {
        const QVariantMap c = v.toMap();
        if (!m_cameraId.isEmpty() ? c.value("id").toString() == m_cameraId : c.value("facing").toString() == m_facing) return c;
    }
    return {};
}

QVariantList PhoneCamera::sizeChoices() const
{
    const QStringList presets{QStringLiteral("640x480"), QStringLiteral("1280x720"), QStringLiteral("1920x1080"), QStringLiteral("2560x1440"), QStringLiteral("3840x2160")};
    const QVariantList known = selectedCamera().value("sizes").toList();
    QVariantList out;
    for (const QString &p : presets) {
        if (known.isEmpty() ? out.size() < 3 : known.contains(p)) out << p;
    }
    return out;
}

QVariantList PhoneCamera::fpsChoices() const
{
    const QVariantList known = selectedCamera().value("fps").toList();
    QVariantList out;
    for (int f : {15, 24, 30, 60}) {
        if (known.isEmpty() ? f != 24 : known.contains(f)) out << f;
    }
    return out;
}

void PhoneCamera::withPhone(std::function<void(const QString &)> fn)
{
    const QString last = m_serial;
    Proc::run(this, QStringLiteral("adb"), {QStringLiteral("devices")}, [fn, last](int code, const QString &out) {
        QString serial;
        if (code == 0) {
            for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const QStringList tok = line.trimmed().split(QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
                if (tok.size() < 2 || tok[1] != QLatin1String("device")) continue;
                if (serial.isEmpty()) serial = tok[0];
                if (tok[0] == last) { serial = tok[0]; break; }
            }
        }
        fn(serial);
    }, 5000);
}

void PhoneCamera::refreshCameras()
{
    if (m_camBusy) return;
    probeTools();
    if (!m_scrcpy) { m_camNote = QStringLiteral("scrcpy is not installed."); emit changed(); return; }
    m_camBusy = true; m_camNote.clear(); emit changed();
    withPhone([this](const QString &serial) {
        if (serial.isEmpty()) { m_camBusy = false; m_camNote = QStringLiteral("No phone on adb. Connect it with USB debugging on."); emit changed(); return; }
        Proc::run(this, QStringLiteral("scrcpy"), {QStringLiteral("-s"), serial, QStringLiteral("--list-cameras")}, [this, serial](int code, const QString &list) {
            const QVariantList base = parseCameras(list, QString());
            if (code != 0 && base.isEmpty()) {
                m_camBusy = false;
                const QString why = explain(list);
                m_camNote = why.isEmpty() ? QStringLiteral("Could not read the phone's cameras: ") + list.trimmed().right(140) : why;
                emit changed();
                return;
            }
            Proc::run(this, QStringLiteral("scrcpy"), {QStringLiteral("-s"), serial, QStringLiteral("--list-camera-sizes")}, [this, list](int, const QString &sizes) {
                m_cameras = parseCameras(list, sizes);
                m_camBusy = false;
                m_camNote = m_cameras.isEmpty() ? QStringLiteral("The phone reported no cameras (or an output this app does not recognise). Front and Back still work.") : QString();
                emit changed();
            }, 25000);
        }, 25000);
    });
}

// ---- plain-language reasons ---------------------------------------------------------------------------
QString PhoneCamera::explain(const QString &log)
{
    const QString l = log.toLower();
    auto has = [&l](const char *s) { return l.contains(QLatin1String(s)); };
    if (has("unrecognized option") || has("unknown option") || has("unknown long option") || has("invalid option"))
        return QStringLiteral("This scrcpy does not know the camera options. Update scrcpy to 2.2 or newer.");
    if (has("unauthorized")) return QStringLiteral("The phone has not approved this PC yet. Accept the USB debugging prompt on the phone.");
    if (has("no devices/emulators found") || has("device not found") || has("device disconnected") || has("device offline") || has("closed by remote"))
        return QStringLiteral("The phone disconnected. Plug it in again (USB is steadier than wireless for meetings).");
    if (has("android 12") || has("requires android") || has("camera mirroring is not supported") || has("camera is not supported"))
        return QStringLiteral("Camera streaming needs Android 12 or newer on the phone.");
    if (has("could not find any camera") || has("no camera") || has("camera not found") || has("could not find camera"))
        return QStringLiteral("The phone has no camera matching that choice. Pick another camera.");
    if (has("camera") && (has("in use") || has("camera_in_use") || has("max_cameras_in_use") || has("disabled by policy")))
        return QStringLiteral("The camera is busy or blocked. Close other apps that use it and try again.");
    if ((has("camera") || has("size")) && (has("not supported") || has("invalid size") || has("could not find") || has("no matching") || has("illegalargument")))
        return QStringLiteral("The phone does not offer that size or frame rate. Pick a smaller size or a lower frame rate.");
    if (has("permission denied") && (has("video") || has("v4l2")))
        return QStringLiteral("This user cannot write to the virtual webcam. Add your user to the video group, then log in again.");
    if (has("v4l2") && (has("could not open") || has("failed") || has("no such file") || has("cannot open")))
        return QStringLiteral("Could not open the virtual webcam device. Is the v4l2loopback module loaded?");
    return {};
}

// ---- start and stop ---------------------------------------------------------------------------------
void PhoneCamera::startAuto()
{
    if (running()) return;
    withPhone([this, epoch = m_epoch](const QString &serial) {
        if (epoch != m_epoch) return;
        if (serial.isEmpty()) { setStatus(QStringLiteral("No phone on adb. Connect it with USB debugging on.")); return; }
        start(serial);
    });
}

void PhoneCamera::toggle() { if (running()) stop(); else startAuto(); }

void PhoneCamera::command(const QString &action)
{
    if (action == QLatin1String("start")) startAuto();
    else if (action == QLatin1String("stop")) stop();
    else if (action == QLatin1String("toggle")) toggle();
}

void PhoneCamera::start(const QString &serial, const QString &model)
{
    if (running() || serial.isEmpty()) return;
    probeTools();
    if (!m_scrcpy) { setStatus(QStringLiteral("scrcpy is not installed.")); return; }
    checkSink();
    if (!m_cameraOk) { setStatus(QStringLiteral("scrcpy %1 is too old for camera streaming. Update to 2.2 or newer.").arg(m_version)); return; }
    if (!m_virtual && !m_preview) { setStatus(QStringLiteral("Turn on the virtual webcam or the preview window first.")); return; }
    if (m_virtual && !m_sinkReady) { setStatus(m_sinkNote); return; }
    m_starting = true;
    m_live = false;
    m_serial = serial;
    m_model = model.isEmpty() ? serial : model;
    emit changed();
    launch(serial, m_model);
}

QString PhoneCamera::pickAutoSize(const QVariantList &cameras, const QString &cameraId, const QString &facing)
{
    QStringList sizes;
    for (const QVariant &v : cameras) {
        const QVariantMap c = v.toMap();
        if (!cameraId.isEmpty() ? c.value("id").toString() == cameraId : c.value("facing").toString() == facing) {
            for (const QVariant &s : c.value("sizes").toList()) sizes << s.toString();
            break;
        }
    }
    static const QRegularExpression re(QStringLiteral("^(\\d+)x(\\d+)$"));
    long best169 = 0, bestAny = 0;
    QString s169, sAny;
    for (const QString &s : std::as_const(sizes)) {
        const QRegularExpressionMatch m = re.match(s);
        if (!m.hasMatch()) continue;
        const int w = m.captured(1).toInt(), h = m.captured(2).toInt();
        if (w > 1920 || h > 1080 || w <= 0 || h <= 0) continue;
        const long area = long(w) * h;
        if (w * 9 == h * 16 && area > best169) { best169 = area; s169 = s; }
        if (area > bestAny) { bestAny = area; sAny = s; }
    }
    return !s169.isEmpty() ? s169 : !sAny.isEmpty() ? sAny : QStringLiteral("1280x720");
}

void PhoneCamera::launch(const QString &serial, const QString &model)
{
    const QString size = m_size.isEmpty() ? pickAutoSize(m_cameras, m_cameraId, m_facing) : m_size;
    QStringList args{QStringLiteral("-s"), serial, QStringLiteral("--video-source=camera")};
    if (!m_cameraId.isEmpty()) args << QStringLiteral("--camera-id=") + m_cameraId;
    else args << QStringLiteral("--camera-facing=") + m_facing;
    args << QStringLiteral("--camera-size=") + size;
    if (m_fps > 0) args << QStringLiteral("--camera-fps=") + QString::number(m_fps);
    args << QStringLiteral("--video-bit-rate=") + QString::number(m_quality) + QLatin1Char('M');
    args << QStringLiteral("--no-audio");
    if (m_rotation != 0 || m_flip)
        args << QStringLiteral("--capture-orientation=") + (m_flip ? QStringLiteral("flip") : QString()) + QString::number(m_rotation);
    if (m_virtual) args << QStringLiteral("--v4l2-sink=") + m_sinkDevice;

    m_fitW = m_fitH = 0;
    if (m_preview) {
        // A small self-view in the bottom-right corner, in the camera's own shape.
        QScreen *scr = QGuiApplication::primaryScreen();
        const QRect area = scr ? scr->availableGeometry() : QRect(0, 0, 1920, 1080);
        const QRegularExpressionMatch sz = QRegularExpression(QStringLiteral("^(\\d+)x(\\d+)$")).match(size);
        double aspect = 16.0 / 9.0;
        if (sz.hasMatch() && sz.captured(2).toInt() > 0) aspect = sz.captured(1).toDouble() / sz.captured(2).toDouble();
        if (m_rotation == 90 || m_rotation == 270) aspect = 1.0 / aspect;
        int w = 320, h = int(w / aspect);
        if (h > area.height() / 2) { h = area.height() / 2; w = int(h * aspect); }
        m_fitW = w; m_fitH = h;
        m_fitX = area.right() - w - 24; m_fitY = area.bottom() - h - 24;
        args << QStringLiteral("--window-title") << QLatin1String(kWinTitle) + model
             << QStringLiteral("--window-width") << QString::number(w) << QStringLiteral("--window-height") << QString::number(h)
             << QStringLiteral("--window-x") << QString::number(m_fitX) << QStringLiteral("--window-y") << QString::number(m_fitY);
    } else {
        args << QStringLiteral("--no-playback");
    }

    m_log.clear();
    if (m_proc) { m_proc->disconnect(this); m_proc->deleteLater(); }
    m_proc = new QProcess(this);
    m_proc->setProcessChannelMode(QProcess::MergedChannels);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("SDL_VIDEO_X11_WMCLASS"), QLatin1String(kWinClass));
    m_proc->setProcessEnvironment(env);
    // If this app dies for any reason, scrcpy (and with it the phone camera) must stop too.
    m_proc->setChildProcessModifier([]() { prctl(PR_SET_PDEATHSIG, SIGKILL); });
    connect(m_proc, &QProcess::readyRead, this, [this]() {
        m_log += QString::fromLocal8Bit(m_proc->readAll());
        if (m_log.size() > 4000) m_log = m_log.right(4000);
    });
    connect(m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { m_starting = false; setStatus(QStringLiteral("scrcpy could not be started.")); emit changed(); }
    });
    connect(m_proc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus st) {
        m_liveTimer.stop();
        m_fitTimer.stop();
        const bool wasLive = m_wasLive;
        m_wasLive = false;
        m_starting = false;
        m_live = false;
        const bool user = m_stopping;
        m_stopping = false;
        if (m_restartPending) {
            m_restartPending = false;
            m_quiet = true;
            setStatus(QStringLiteral("Applying your change..."));
            m_starting = true;   // still on as far as the user is concerned, so Stop is offered
            QTimer::singleShot(400, this, [this, epoch = m_epoch]() {
                if (epoch != m_epoch) return;
                m_starting = false;
                start(m_serial, m_model);
            });
            emit changed();
            return;
        }
        QString tail;
        const QStringList lines = m_log.split(QLatin1Char('\n'), Qt::SkipEmptyParts);
        for (int i = qMax(0, int(lines.size()) - 3); i < lines.size(); ++i) tail += lines[i].trimmed() + QLatin1Char(' ');
        if (user) setStatus(QStringLiteral("Camera off."));
        else if (st == QProcess::CrashExit || code != 0) {
            const QString why = explain(m_log);
            setStatus(why.isEmpty() ? QStringLiteral("The camera stream stopped (code %1). %2").arg(code).arg(tail.trimmed()) : why);
            if (wasLive) Proc::notify(QStringLiteral("Phone camera stopped"), why.isEmpty() ? QStringLiteral("The stream ended unexpectedly.") : why);
        } else setStatus(QStringLiteral("Camera off."));
        emit changed();
    });
    m_proc->start(QStringLiteral("scrcpy"), args);
    setStatus(m_size.isEmpty() ? QStringLiteral("Starting the camera (%1)...").arg(size) : QStringLiteral("Starting the camera..."));
    m_fitTries = 0; m_fitOk = 0;
    if (m_fitW > 0) m_fitTimer.start();
    m_liveTimer.start();
    emit changed();
}

void PhoneCamera::stop()
{
    ++m_epoch;
    m_restartPending = false;
    m_restartTimer.stop();
    if (!m_proc || m_proc->state() == QProcess::NotRunning) {
        if (m_starting) { m_starting = false; setStatus(QStringLiteral("Camera off.")); emit changed(); }
        return;
    }
    m_stopping = true;
    m_liveTimer.stop();
    m_proc->terminate();
    QTimer::singleShot(2000, m_proc, [p = m_proc]() { if (p->state() != QProcess::NotRunning) p->kill(); });
}

void PhoneCamera::fitStep()
{
#ifdef MRX_HAVE_XCB
    if (!running() || m_fitW <= 0) { m_fitTimer.stop(); return; }
    if (++m_fitTries > 70) { m_fitTimer.stop(); return; }   // about 8 s; without a fit the window manager decides
    const int r = mrxFitWindow(QByteArray(kWinClass), QByteArray(kWinTitle), m_proc ? quint32(m_proc->processId()) : 0, m_fitX, m_fitY, m_fitW, m_fitH, true);
    if (r < 0 || (r == 1 && ++m_fitOk >= 9)) m_fitTimer.stop();   // repeated for ~1 s: apps set their own hints right after mapping
#else
    m_fitTimer.stop();
#endif
}
