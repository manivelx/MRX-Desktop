#pragma once
#include "models.h"
#include <QDBusMessage>
#include <QDBusServiceWatcher>
#include <QObject>
#include <QHash>
#include <QSet>
#include <QTimer>

// Everything the QML UI needs from KDE Connect. The UI never talks to D-Bus itself.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(DeviceModel *devices READ devices CONSTANT)
    Q_PROPERTY(NotificationModel *notifications READ notifications CONSTANT)
    Q_PROPERTY(CommandModel *commands READ commands CONSTANT)
    Q_PROPERTY(bool online READ online NOTIFY onlineChanged)
    Q_PROPERTY(bool demo READ demo CONSTANT)
    Q_PROPERTY(QString selectedId READ selectedId NOTIFY selectedChanged)
    Q_PROPERTY(QVariantMap selected READ selected NOTIFY selectedChanged)
    Q_PROPERTY(QVariantMap media READ media NOTIFY mediaChanged)
    Q_PROPERTY(QVariantMap sftp READ sftp NOTIFY sftpChanged)
    Q_PROPERTY(QString announcedName READ announcedName NOTIFY announcedNameChanged)
public:
    explicit Backend(bool demo, QObject *parent = nullptr);

    DeviceModel *devices() { return &m_devices; }
    NotificationModel *notifications() { return &m_notifications; }
    CommandModel *commands() { return &m_commands; }
    bool online() const { return m_online; }
    bool demo() const { return m_demo; }
    QString selectedId() const { return m_selected; }
    QVariantMap selected() const { return m_devices.toMap(m_selected); }
    QVariantMap media() const { return m_media; }
    QVariantMap sftp() const { return m_sftp; }
    QString announcedName() const { return m_announced; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void setActive(bool active);   // window visible: enables the slow safety refresh
    Q_INVOKABLE void startDaemon();
    Q_INVOKABLE void select(const QString &id);
    Q_INVOKABLE bool hasPlugin(const QString &plugin) const;
    Q_INVOKABLE void rename(const QString &name);

    // Pairing
    Q_INVOKABLE void requestPairing();
    Q_INVOKABLE void acceptPairing();
    Q_INVOKABLE void rejectPairing();
    Q_INVOKABLE void unpair();
    Q_INVOKABLE void setPluginEnabled(const QString &plugin, bool on);

    // Actions
    Q_INVOKABLE void ping(const QString &message = {});
    Q_INVOKABLE void ring();
    Q_INVOKABLE void sendClipboard();
    Q_INVOKABLE void shareFiles(const QVariantList &urls);
    Q_INVOKABLE void shareFilesTo(const QString &deviceId, const QVariantList &urls);
    Q_INVOKABLE void shareText(const QString &text);
    Q_INVOKABLE void shareUrl(const QString &url);
    Q_INVOKABLE void dismissNotification(const QString &publicId);
    Q_INVOKABLE void replyNotification(const QString &replyId, const QString &text);
    Q_INVOKABLE void mediaAction(const QString &action);
    Q_INVOKABLE void setMediaVolume(int percent);
    Q_INVOKABLE void setMediaPlayer(const QString &player);
    Q_INVOKABLE void runCommand(const QString &key);
    Q_INVOKABLE void mountSftp();
    Q_INVOKABLE void unmountSftp();
    Q_INVOKABLE void openSftp();
    Q_INVOKABLE void openPath(const QString &path);
    Q_INVOKABLE void pointerMove(double dx, double dy);
    Q_INVOKABLE void pointerClick(const QString &kind);   // single, double, middle, right
    Q_INVOKABLE void pointerScroll(double dy);
    Q_INVOKABLE void pointerScrollStep(int direction);   // one notch up (-1) or down (+1)
    Q_INVOKABLE void typeText(const QString &text);
    Q_INVOKABLE void pressKey(int specialKey);
    Q_INVOKABLE void sendSms(const QString &number, const QString &text);

signals:
    void onlineChanged();
    void selectedChanged();
    void mediaChanged();
    void sftpChanged();
    void announcedNameChanged();
    void toast(const QString &message, bool error);
    void smsSent();         // the message field may be cleared now

private slots:
    void onSignal(const QDBusMessage &msg);

private:
    void setOnline(bool on);
    void subscribe();
    void loadAnnounced();
    void loadDevice(const QString &id);
    void loadConnectivity(const QString &id);
    void scheduleDevice(const QString &id);
    void scheduleRefresh();
    void commit(const DeviceInfo &d);          // store a device; notify the UI only if it changed
    void emitSelectedIfChanged();
    void loadNotifications(int retries = 3);
    void sendVolume();
    void loadOneNotification(const QString &publicId);
    void loadCommands();
    void loadMedia();
    void loadArt();
    void setArt(const QString &url);
    void loadSftp();
    void loadSelectedExtras();
    void loadDemo();
    void plugin(const QString &name, const QString &method, const QVariantList &args = {},
                const QString &okText = {}, int timeoutMs = 5000);
    void fail(const QString &what, const QString &error);
    bool ready() const;

    DeviceModel m_devices;
    NotificationModel m_notifications;
    // A slider drag asks far more often than the phone can follow: at most ten writes a second.
    QTimer m_volumeTimer;
    QString m_volumeDevice;
    int m_volume = -1;           // asked for and not yet sent
    int m_notificationChanges = 0;   // signals seen, to tell whether a full load went stale
    CommandModel m_commands;
    QDBusServiceWatcher *m_watcher = nullptr;
    QTimer m_refreshTimer, m_mediaTimer, m_watchdog;
    QSet<QString> m_dirty;
    QTimer m_deviceTimer;
    QString m_selected, m_announced;
    QVariantMap m_media, m_sftp, m_lastSelected;
    bool m_active = false;
    // Who sent a media-player change on the bus: true when the sender is a KDE Connect phone player. Bus names
    // like ":1.42" are never reused, so an answer stays valid. Desktop players (Spotify, Firefox) are ignored.
    QHash<QString, bool> m_mprisSender;
    void onMprisChanged(const QString &sender);
    static QVariantMap emptyMedia();
    QHash<QString, int> m_pluginRetries;
    bool m_online = false, m_demo = false;
};
