#pragma once
#include <QObject>
#include <QProcess>
#include <QSettings>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <functional>

// The phone's camera as a webcam on this PC, for video meetings.
//
// scrcpy reads the phone's camera over adb and writes the frames into a v4l2loopback device, which meeting
// apps (Meet, Zoom, Teams, Discord, OBS, browsers) list as an ordinary camera called "MRX Phone Camera".
// Everything is chosen from this PC: which camera (front, back, ultra-wide), size, frame rate, quality,
// rotation, flip. A change while the camera is live restarts the stream by itself after a short pause.
//
// Needs: scrcpy 2.2+ and Android 12+ on the phone, the v4l2loopback kernel module on this PC.
class PhoneCamera : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool scrcpyFound READ scrcpyFound NOTIFY changed)
    Q_PROPERTY(QString scrcpyVersion READ scrcpyVersion NOTIFY changed)
    Q_PROPERTY(bool scrcpyCameraOk READ scrcpyCameraOk NOTIFY changed)   // scrcpy new enough to read cameras
    Q_PROPERTY(bool sinkReady READ sinkReady NOTIFY changed)             // a writable virtual webcam device exists
    Q_PROPERTY(QString sinkDevice READ sinkDevice NOTIFY changed)
    Q_PROPERTY(QString sinkNote READ sinkNote NOTIFY changed)
    Q_PROPERTY(bool running READ running NOTIFY changed)                 // scrcpy is up (starting or live)
    Q_PROPERTY(bool live READ live NOTIFY changed)                       // frames are flowing
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(QString serial READ serial NOTIFY changed)
    Q_PROPERTY(bool camBusy READ camBusy NOTIFY changed)
    Q_PROPERTY(QString camNote READ camNote NOTIFY changed)
    Q_PROPERTY(QVariantList cameras READ cameras NOTIFY changed)         // [{id, facing, label, maxSize, fps[], sizes[]}]
    Q_PROPERTY(QVariantList sizeChoices READ sizeChoices NOTIFY changed)
    Q_PROPERTY(QVariantList fpsChoices READ fpsChoices NOTIFY changed)
    Q_PROPERTY(QString cameraId READ cameraId NOTIFY changed)            // empty: chosen by facing
    Q_PROPERTY(QString facing READ facing NOTIFY changed)                // front | back | external
    Q_PROPERTY(QString size READ size WRITE setSize NOTIFY changed)      // "1280x720", empty = let scrcpy decide
    Q_PROPERTY(int fps READ fps WRITE setFps NOTIFY changed)             // 0 = let scrcpy decide
    Q_PROPERTY(int quality READ quality WRITE setQuality NOTIFY changed) // video bit rate in Mbit/s
    Q_PROPERTY(int rotation READ rotation WRITE setRotation NOTIFY changed)   // 0, 90, 180, 270
    Q_PROPERTY(bool flip READ flip WRITE setFlip NOTIFY changed)         // mirror the picture left to right
    Q_PROPERTY(bool preview READ preview WRITE setPreview NOTIFY changed)     // small self-view window
    Q_PROPERTY(bool virtualCam READ virtualCam WRITE setVirtualCam NOTIFY changed)   // send into the virtual webcam
public:
    explicit PhoneCamera(QObject *parent = nullptr);
    ~PhoneCamera() override;

    bool scrcpyFound() const { return m_scrcpy; }
    QString scrcpyVersion() const { return m_version; }
    bool scrcpyCameraOk() const { return m_cameraOk; }
    bool sinkReady() const { return m_sinkReady; }
    QString sinkDevice() const { return m_sinkDevice; }
    QString sinkNote() const { return m_sinkNote; }
    bool running() const { return m_starting || (m_proc && m_proc->state() != QProcess::NotRunning); }
    bool live() const { return m_live; }
    QString status() const { return m_status; }
    QString serial() const { return m_serial; }
    bool camBusy() const { return m_camBusy; }
    QString camNote() const { return m_camNote; }
    QVariantList cameras() const { return m_cameras; }
    QVariantList sizeChoices() const;
    QVariantList fpsChoices() const;
    QString cameraId() const { return m_cameraId; }
    QString facing() const { return m_facing; }
    QString size() const { return m_size; }
    int fps() const { return m_fps; }
    int quality() const { return m_quality; }
    int rotation() const { return m_rotation; }
    bool flip() const { return m_flip; }
    bool preview() const { return m_preview; }
    bool virtualCam() const { return m_virtual; }

    void setSize(const QString &v);
    void setFps(int v);
    void setQuality(int v);
    void setRotation(int v);
    void setFlip(bool v);
    void setPreview(bool v);
    void setVirtualCam(bool v);

    // Picks a camera: `id` may be empty, then `facing` decides.
    Q_INVOKABLE void selectCamera(const QString &id, const QString &facing);
    Q_INVOKABLE void refresh();                          // tools, version and virtual-webcam device again
    Q_INVOKABLE void refreshCameras();                   // ask the phone which cameras, sizes and frame rates it has
    Q_INVOKABLE void start(const QString &serial, const QString &model = QString());
    Q_INVOKABLE void startAuto();                        // the first phone adb sees (or the last one used)
    Q_INVOKABLE void stop();
    Q_INVOKABLE void toggle();
    Q_INVOKABLE void command(const QString &action);     // "start", "stop" or "toggle" (command line and D-Bus)

    // Pure helpers, public so --camparse / --camexplain can reach them.
    // What "Auto" means: the largest 16:9 size up to 1920x1080 that the chosen camera offers (else the
    // largest size up to 1920x1080, else 1280x720). scrcpy is always given an explicit size.
    static QString pickAutoSize(const QVariantList &cameras, const QString &cameraId, const QString &facing);
    static QVariantList parseCameras(const QString &listOutput, const QString &sizesOutput);
    static QString explain(const QString &log);          // plain-language reason for a scrcpy failure, or empty
    static bool versionOk(const QString &scrcpyVersionOutput, QString *shortVersion = nullptr);

signals:
    void changed();

private:
    void setStatus(const QString &s) { if (s != m_status) { m_status = s; emit changed(); } }
    void probeTools();
    void checkSink();
    void launch(const QString &serial, const QString &model);
    void fitStep();
    void scheduleRestart();
    void withPhone(std::function<void(const QString &)> fn);
    const QVariantMap selectedCamera() const;
    void save(const char *key, const QVariant &v);

    QSettings m_set{QStringLiteral("mrx"), QStringLiteral("mrx-connect")};
    QProcess *m_proc = nullptr;
    QTimer m_fitTimer, m_liveTimer, m_restartTimer;
    bool m_scrcpy = false, m_cameraOk = true, m_sinkReady = false, m_starting = false, m_live = false;
    bool m_stopping = false, m_quiet = false, m_restartPending = false, m_camBusy = false, m_wasLive = false;
    // Counts Stop requests, so a start that was still on its way can tell it was cancelled.
    int m_epoch = 0;
    QString m_version, m_sinkDevice, m_sinkNote, m_status, m_serial, m_model, m_log, m_camNote;
    QVariantList m_cameras;
    QString m_cameraId, m_facing = QStringLiteral("front"), m_size = QStringLiteral("1280x720");
    int m_fps = 30, m_quality = 8, m_rotation = 0;
    bool m_flip = false, m_preview = true, m_virtual = true;
    int m_fitOk = 0, m_fitTries = 0, m_fitX = 0, m_fitY = 0, m_fitW = 0, m_fitH = 0;
};
