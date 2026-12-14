#pragma once
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QTimer>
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
    Q_PROPERTY(bool onTop READ onTop WRITE setOnTop NOTIFY changed)
    Q_PROPERTY(bool borderless READ borderless WRITE setBorderless NOTIFY changed)
public:
    explicit PhoneMirror(QObject *parent = nullptr);
    ~PhoneMirror() override { stop(); }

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
    void setMaxSize(int v) { if (v != m_maxSize) { m_maxSize = v; emit changed(); } }
    void setViewOnly(bool v) { if (v != m_viewOnly) { m_viewOnly = v; emit changed(); } }
    void setScreenOff(bool v) { if (v != m_screenOff) { m_screenOff = v; emit changed(); } }
    void setStayAwake(bool v) { if (v != m_stayAwake) { m_stayAwake = v; emit changed(); } }
    void setAudio(bool v) { if (v != m_audio) { m_audio = v; emit changed(); } }
    void setOnTop(bool v) { if (v != m_onTop) { m_onTop = v; emit changed(); } }
    bool borderless() const { return m_borderless; }
    void setBorderless(bool v) { if (v != m_borderless) { m_borderless = v; emit changed(); } }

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

private:
    void adb(const QStringList &args, std::function<void(int, const QString &)> done, int timeoutMs = 15000);
    void setStatus(const QString &s) { m_status = s; emit changed(); }
    void setBusy(bool b) { m_busy = b; emit changed(); }
    void probeTools();
    void launch(const QString &serial, const QString &model, int pw, int ph);
    void fitStep();

    QProcess *m_proc = nullptr;
    QTimer m_fitTimer;
    int m_fitTries = 0, m_fitX = 0, m_fitY = 0, m_fitW = 0, m_fitH = 0;
    QVariantList m_devices;
    QString m_status, m_log;
    bool m_adb = false, m_scrcpy = false, m_busy = false, m_stopping = false;
    int m_maxSize = 0;
    bool m_viewOnly = false, m_screenOff = false, m_stayAwake = true, m_audio = true, m_onTop = false, m_borderless = false;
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
    bool busy() const { return m_busy; }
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
    QString m_status, m_path = QStringLiteral("/sdcard");
    QVariantList m_entries;
    bool m_busy = false;
};
