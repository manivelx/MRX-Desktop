#pragma once
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QSettings>
#include <QTimer>
#include <QElapsedTimer>
#include <QVariantList>
#include <functional>

// Mirrors and controls the phone's screen on this PC by driving adb and scrcpy.
class PhoneMirror : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool adbFound READ adbFound NOTIFY changed)
    Q_PROPERTY(bool scrcpyFound READ scrcpyFound NOTIFY changed)
    Q_PROPERTY(QVariantList devices READ devices NOTIFY changed)
    Q_PROPERTY(bool running READ running NOTIFY changed)
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(int maxSize READ maxSize WRITE setMaxSize NOTIFY changed)
    Q_PROPERTY(bool viewOnly READ viewOnly WRITE setViewOnly NOTIFY changed)
    Q_PROPERTY(bool screenOff READ screenOff WRITE setScreenOff NOTIFY changed)
    Q_PROPERTY(bool stayAwake READ stayAwake WRITE setStayAwake NOTIFY changed)
    Q_PROPERTY(bool audio READ audio WRITE setAudio NOTIFY changed)
    Q_PROPERTY(bool clipSync READ clipSync WRITE setClipSync NOTIFY changed)         // keep the phone's clipboard synced over adb
    Q_PROPERTY(bool clipRunning READ clipRunning NOTIFY changed)
    Q_PROPERTY(bool onTop READ onTop WRITE setOnTop NOTIFY changed)
    Q_PROPERTY(bool borderless READ borderless WRITE setBorderless NOTIFY changed)
    Q_PROPERTY(bool lockShape READ lockShape WRITE setLockShape NOTIFY changed)         // fixed phone-shaped size hints
    Q_PROPERTY(QString fitState READ fitState NOTIFY changed)                          // what the window fitting did
    Q_PROPERTY(QString trustedSsid READ trustedSsid WRITE setTrustedSsid NOTIFY changed)
    Q_PROPERTY(bool autoHotspot READ autoHotspot WRITE setAutoHotspot NOTIFY changed)
    Q_PROPERTY(QString currentSsid READ currentSsid NOTIFY changed)
    Q_PROPERTY(QString hotspotStatus READ hotspotStatus NOTIFY changed)
    Q_PROPERTY(QString keyMethod READ keyMethod WRITE setKeyMethod NOTIFY changed)      // how the Remote page types: auto | kde | adb
public:
    explicit PhoneMirror(QObject *parent = nullptr);
    ~PhoneMirror() override;

    bool adbFound() const { return m_adb; }
    bool scrcpyFound() const { return m_scrcpy; }
    QVariantList devices() const { return m_devices; }
    bool running() const { return m_proc && m_proc->state() != QProcess::NotRunning; }
    bool busy() const { return m_busy; }
    QString status() const { return m_status; }
    int maxSize() const { return m_maxSize; }
    bool viewOnly() const { return m_viewOnly; }
    bool screenOff() const { return m_screenOff; }
    bool stayAwake() const { return m_stayAwake; }
    bool audio() const { return m_audio; }
    bool onTop() const { return m_onTop; }
    bool clipSync() const { return m_clipSync; }
    bool clipRunning() const { return m_clipProc && m_clipProc->state() != QProcess::NotRunning; }
    void setClipSync(bool v);
    void setMaxSize(int v) { if (v != m_maxSize) { m_maxSize = v; emit changed(); } }
    void setViewOnly(bool v) { if (v != m_viewOnly) { m_viewOnly = v; emit changed(); } }
    void setScreenOff(bool v) { if (v != m_screenOff) { m_screenOff = v; emit changed(); } }
    void setStayAwake(bool v) { if (v != m_stayAwake) { m_stayAwake = v; emit changed(); } }
    void setAudio(bool v) { if (v != m_audio) { m_audio = v; emit changed(); } }
    void setOnTop(bool v) { if (v != m_onTop) { m_onTop = v; emit changed(); } }
    bool borderless() const { return m_borderless; }
    void setBorderless(bool v) { if (v != m_borderless) { m_borderless = v; emit changed(); } }

    bool lockShape() const { return m_lockShape; }
    void setLockShape(bool v);
    QString fitState() const { return m_fitState; }
    QString trustedSsid() const { return m_trustedSsid; }
    void setTrustedSsid(const QString &v);
    bool autoHotspot() const { return m_autoHotspot; }
    void setAutoHotspot(bool v);
    QString currentSsid() const { return m_currentSsid; }
    QString hotspotStatus() const { return m_hotspotStatus; }

    QString keyMethod() const { return m_keyMethod; }
    void setKeyMethod(const QString &v);

    // Typing and keys over adb: works with any phone keyboard, plain ASCII only.
    Q_INVOKABLE void adbType(const QString &text);
    Q_INVOKABLE void adbKey(int androidKeyCode);
    // Opens a link in the phone's browser over adb; reports through urlOpened (the caller falls back to KDE Connect).
    Q_INVOKABLE void openUrlOnPhone(const QString &url);

    Q_INVOKABLE void trustCurrentNetwork();                  // remember the Wi-Fi the PC is on as the trusted hotspot
    Q_INVOKABLE void checkHotspotNow();                      // look now instead of waiting for the next check
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void start(const QString &serial);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void connectWireless(const QString &hostPort);
    Q_INVOKABLE void pairWireless(const QString &hostPort, const QString &code);
    Q_INVOKABLE void goWireless(const QString &serial);
    Q_INVOKABLE void goUsb(const QString &serial);
    Q_INVOKABLE void autoStart();                            // start the first usable phone (used by --mirror)          // leave wireless mode: adb usb, then drop the network link

signals:
    void changed();
    void hotspotConnected(const QString &address);
    void inputError(const QString &message);
    void urlOpened(bool ok, const QString &url, const QString &message);

public:
    // Pure helpers, public so --selftest style checks can reach them.
    static QString pickPhoneAddress(const QString &ipAddrOutput);   // from "ip -4 -o addr show" on the phone
    static QString parseSsid(const QString &nmcliOutput);

private:
    static void runTool(QObject *owner, const QString &program, const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs, const QByteArray &input = {});
    void adb(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs = 15000, const QByteArray &input = {});
    // Runs a command in the phone's shell, sent on stdin.
    void adbScript(const QString &serial, const QString &script, std::function<void(int, const QString &)> done, int timeoutMs);
    void readSsid(std::function<void(const QString &)> done);
    // Typing and keys run one at a time, so a later key cannot overtake text still being typed.
    void queueInput(std::function<void(std::function<void()>)> job);
    void runInput();
    QList<std::function<void(std::function<void()>)>> m_input;
    bool m_inputBusy = false;
    void withDevice(std::function<void(const QString &)> fn);   // serial of the first adb device in state "device", or empty
    void hotspotStep();
    void setHotspotStatus(const QString &s) { if (s != m_hotspotStatus) { m_hotspotStatus = s; emit changed(); } }
    void updateHotspotTimer();
    void setStatus(const QString &s) { m_status = s; emit changed(); }
    void setBusy(bool b) { m_busy = b; emit changed(); }
    void probeTools();
    void ensureClipSync();
    bool scrcpyHasNoWindow();
    void stopClipSync();
    void launch(const QString &serial, const QString &model, int pw, int ph);
    void fitStep();

    QProcess *m_proc = nullptr;
    QProcess *m_clipProc = nullptr;   // control-only scrcpy (no video, no audio): scrcpy copies the phone's clipboard to this PC
    bool m_clipSync = false;
    int m_noWindow = -1;   // scrcpy knows --no-window: -1 unknown, 0 no, 1 yes
    QString m_clipSerial;
    QTimer m_fitTimer, m_hotspotTimer;
    QSettings m_set{QStringLiteral("mrx"), QStringLiteral("mrx-connect")};
    int m_fitOk = 0, m_fitTries = 0, m_fitX = 0, m_fitY = 0, m_fitW = 0, m_fitH = 0;
    bool m_lockShape = true, m_autoHotspot = false, m_hotspotBusy = false;
    QString m_fitState, m_trustedSsid, m_currentSsid, m_hotspotStatus, m_keyMethod = QStringLiteral("auto");
    QVariantList m_devices;
    QString m_status, m_log;
    bool m_adb = false, m_scrcpy = false, m_busy = false, m_stopping = false, m_startPending = false;
    int m_epoch = 0;   // counts Stop requests, see start()
    QString m_activeSerial;     // the phone being mirrored: typing, keys and links go to it first
    void hotspotPace(bool connected);
    int m_maxSize = 0;
    bool m_viewOnly = false, m_screenOff = false, m_stayAwake = true, m_audio = true, m_onTop = false, m_borderless = false;
};

// Watches the phone's real mobile-network generation over adb. KDE Connect reports 5G in non-standalone mode
// as LTE; the phone's telephony registry knows better (display info, NR state, access technology).
class NetWatch : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY changed)
    Q_PROPERTY(bool notify READ notify WRITE setNotify NOTIFY changed)       // desktop notification on a change
    Q_PROPERTY(bool live READ live NOTIFY changed)                           // a recent reading exists
    Q_PROPERTY(bool adbReady READ adbReady NOTIFY changed)                   // a phone is on adb right now
    Q_PROPERTY(QString generation READ generation NOTIFY changed)            // "5G", "4G", "3G", "2G" or ""
    Q_PROPERTY(QString detail READ detail NOTIFY changed)                    // e.g. "5G non-standalone"
    Q_PROPERTY(QString operatorName READ operatorName NOTIFY changed)
    Q_PROPERTY(QString via READ via NOTIFY changed)                          // which field decided it
    Q_PROPERTY(QString note READ note NOTIFY changed)
    Q_PROPERTY(QVariantList simSlots READ simSlots NOTIFY changed)                 // every SIM slot that was read
public:
    explicit NetWatch(bool demo = false, QObject *parent = nullptr);

    struct Info { QString gen, detail, op, via; bool dataSim = false; int slot = -1; bool valid = false; };
    // Reads the text of "dumpsys telephony.registry". Returns one Info per SIM slot found.
    static QList<Info> parse(const QString &dump);
    static Info chooseData(const QList<Info> &all);

    bool enabled() const { return m_enabled; }
    void setEnabled(bool v);
    bool notify() const { return m_notify; }
    void setNotify(bool v);
    bool live() const { return m_live; }
    bool adbReady() const { return m_adbReady; }
    QString generation() const { return m_gen; }
    QString detail() const { return m_detail; }
    QString operatorName() const { return m_op; }
    QString via() const { return m_via; }
    QString note() const { return m_note; }
    QVariantList simSlots() const { return m_slots; }

    Q_INVOKABLE void pollNow();
    Q_INVOKABLE void setActive(bool active);                 // window shown or hidden: sets how often the phone is read

signals:
    void changed();
    void generationChanged(const QString &from, const QString &to, const QString &text);

private:
    void poll();
    void pace();
    bool m_active = true;
    void commit(const QList<Info> &all);
    void fail(const QString &why);
    void sendDesktopNotification(const QString &summary, const QString &body);
    void run(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs);

    QSettings m_set{QStringLiteral("mrx"), QStringLiteral("mrx-connect")};
    QTimer m_timer;
    bool m_enabled = true, m_notify = true, m_live = false, m_busy = false, m_demo = false, m_adbReady = false;
    int m_misses = 0, m_agree = 0;
    QElapsedTimer m_retry;
    QString m_gen, m_detail, m_op, m_via, m_note, m_pendingGen, m_stableGen, m_serial;
    void setAdbReady(bool v) { if (v != m_adbReady) { m_adbReady = v; emit changed(); } }
    QVariantList m_slots;
};


// Fast file transfer over adb (USB or wireless): list phone folders, push files up, pull files down.
// Typically several times faster than the SFTP mount because it skips the phone's SSH server.
class AdbFiles : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(QString path READ path NOTIFY changed)
    Q_PROPERTY(QVariantList entries READ entries NOTIFY changed)
public:
    explicit AdbFiles(QObject *parent = nullptr) : QObject(parent) {}
    bool busy() const { return m_listing || m_transfer; }
    QString status() const { return m_status; }
    QString path() const { return m_path; }
    QVariantList entries() const { return m_entries; }

    Q_INVOKABLE void list(const QString &serial, const QString &path);
    Q_INVOKABLE void push(const QString &serial, const QVariantList &localFiles, const QString &remoteDir);
    Q_INVOKABLE void pull(const QString &serial, const QStringList &remotePaths, const QString &localDir);

signals:
    void changed();

private:
    void run(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs);
    void next();
    static QString speedOf(const QString &out);

    struct Job { QStringList args; QString label; };
    QList<Job> m_queue;
    int m_total = 0, m_okCount = 0;
    QStringList m_speeds;
    QString m_status, m_path = QStringLiteral("/sdcard"), m_failure;
    QVariantList m_entries;
    // Browsing while a transfer runs must not mark the transfer finished.
    bool m_listing = false, m_transfer = false;
    int m_listRequest = 0;   // only the newest listing may change what is shown
};

#ifdef MRX_HAVE_XCB
// Finds a window of a process we started (by pid, class or title prefix) and gives it a position and a fixed
// size so a tiling window manager floats it. 1 = fitted, 0 = not there yet, -1 = no X11 connection.
int mrxFitWindow(const QByteArray &cls, const QByteArray &titlePrefix, quint32 pid, int x, int y, int w, int h, bool lock);
#endif
