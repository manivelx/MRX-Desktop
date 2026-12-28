#pragma once

#include <QByteArray>
#include <QLocalSocket>
#include <QObject>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

class QJsonObject;

class IpcClient final : public QObject {
    Q_OBJECT

    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
    Q_PROPERTY(QString activeMonitor READ activeMonitor NOTIFY snapshotChanged)
    Q_PROPERTY(int activeWorkspace READ activeWorkspace NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList workspaces READ workspaces NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList monitors READ monitors NOTIFY snapshotChanged)
    Q_PROPERTY(int windowCount READ windowCount NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList windows READ windows NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList notifications READ notifications NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList notificationHistory READ notificationHistory NOTIFY historyChanged)
    Q_PROPERTY(bool doNotDisturb READ doNotDisturb WRITE setDoNotDisturb NOTIFY historyChanged)
    Q_PROPERTY(QString compositor READ compositor NOTIFY snapshotChanged)
    Q_PROPERTY(qulonglong sequence READ sequence NOTIFY snapshotChanged)
    Q_PROPERTY(QVariantList applications READ applications NOTIFY applicationsChanged)
    Q_PROPERTY(QVariantList processes READ processes NOTIFY processesChanged)
    Q_PROPERTY(QVariantMap system READ system NOTIFY systemChanged)
    Q_PROPERTY(QVariantList cpuHistory READ cpuHistory NOTIFY systemChanged)
    Q_PROPERTY(QVariantList memoryHistory READ memoryHistory NOTIFY systemChanged)
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY snapshotChanged)

public:
    explicit IpcClient(QObject *parent = nullptr);
    ~IpcClient() override;

    bool connected() const { return connected_; }
    QString status() const { return status_; }
    QString activeMonitor() const { return activeMonitor_; }
    int activeWorkspace() const { return activeWorkspace_; }
    QVariantList workspaces() const { return workspaces_; }
    QVariantList monitors() const { return monitors_; }
    int windowCount() const { return windowCount_; }
    QString compositor() const { return compositor_; }
    qulonglong sequence() const { return sequence_; }
    QVariantList applications() const { return applications_; }
    QVariantList processes() const { return processes_; }
    QVariantMap settings() const { return settings_; }
    QVariantList windows() const { return windows_; }
    QVariantList notifications() const {
        if (!doNotDisturb_)
            return notifications_;
        QVariantList critical;  // Do Not Disturb still lets critical ones through.
        for (const QVariant &item : notifications_)
            if (item.toMap().value(QStringLiteral("urgency")).toInt() >= 2)
                critical.append(item);
        return critical;
    }
    QVariantList notificationHistory() const { return history_; }
    bool doNotDisturb() const { return doNotDisturb_; }
    void setDoNotDisturb(bool on) {
        if (doNotDisturb_ == on)
            return;
        doNotDisturb_ = on;
        emit historyChanged();
        emit snapshotChanged();
    }
    Q_INVOKABLE void clearNotificationHistory() {
        history_.clear();
        emit historyChanged();
    }

    void start();

    Q_INVOKABLE void switchWorkspace(int id);
    Q_INVOKABLE void focusWindow(uint id);
    Q_INVOKABLE void closeWindow(uint id);
    Q_INVOKABLE void dismissNotification(uint id);
    Q_INVOKABLE void invokeNotificationAction(uint id, const QString &key);
    Q_INVOKABLE void removeFromHistory(uint id) {
        for (int i = 0; i < history_.size(); ++i) {
            if (history_.at(i).toMap().value(QStringLiteral("id")).toUInt() == id) {
                history_.removeAt(i);
                emit historyChanged();
                break;
            }
        }
    }
    Q_INVOKABLE void removeAppFromHistory(const QString &app) {
        for (int i = history_.size() - 1; i >= 0; --i)
            if (history_.at(i).toMap().value(QStringLiteral("app")).toString() == app)
                history_.removeAt(i);
        emit historyChanged();
    }
    Q_INVOKABLE void power(const QString &action);
    Q_INVOKABLE void logout();
    // Start the full-screen locker (this program under its locker name).
    Q_INVOKABLE void lockScreen();
    Q_INVOKABLE void refreshSystem();
    Q_INVOKABLE void control(const QString &name, int value = -1);
    QVariantMap system() const { return system_; }
    QVariantList cpuHistory() const { return cpuHistory_; }
    QVariantList memoryHistory() const { return memoryHistory_; }
    Q_INVOKABLE void switchWorkspaceOnMonitor(const QString &monitor, int id);
    Q_INVOKABLE QVariantList workspacesForMonitor(const QString &monitor) const;
    Q_INVOKABLE void setSetting(const QString &key, const QVariant &value);
    Q_INVOKABLE void loadApplications();
    Q_INVOKABLE void searchApplications(const QString &query);
    Q_INVOKABLE void launchApplication(const QString &desktopFileId);
    Q_INVOKABLE void loadProcesses();

signals:
    void connectedChanged();
    void statusChanged();
    void snapshotChanged();
    void applicationsChanged();
    void applicationLaunched();
    // A logout, restart or shut down is about to be sent; the shell shows its goodbye first.
    void farewell(const QString &kind);
    void processesChanged();
    void systemChanged();
    void historyChanged();
    void shellRequested(const QString &action, const QString &monitor);
    void actionCompleted(const QString &message);
    void actionFailed(const QString &message);

private:
    QString socketPath() const;
    void connectSubscription();
    void readSubscription();
    void resetSubscription(QLocalSocket *socket, const QString &reason);
    void scheduleReconnect();
    void applySnapshot(const QJsonObject &snapshot, qint64 sequence);
    void requestApplications(const QJsonObject &request, const char *logLabel,
                             quint64 generation = 0, const QVariantList &previous = {});
    void sendCommand(const QJsonObject &request,
                     std::function<void(const QJsonObject &)> onResponse = {});
    void pollOperation(qulonglong operationId, int attempt, bool refreshProcesses = false);
    void setConnected(bool connected);
    void setStatus(const QString &status);

    QLocalSocket *subscription_ = nullptr;
    QTimer reconnectTimer_;
    QByteArray subscriptionBuffer_;
    quint64 subscriptionRequestId_ = 1;
    quint64 nextRequestId_ = 2;
    int reconnectDelayMs_ = 500;

    bool connected_ = false;
    QString status_ = QStringLiteral("Waiting for MRX");
    QString activeMonitor_;
    int activeWorkspace_ = 1;
    QVariantList workspaces_;
    QVariantList allWorkspaces_;
    QVariantList monitors_;
    int windowCount_ = 0;
    QString compositor_;
    qulonglong sequence_ = 0;
    QVariantList applications_;
    quint64 applicationsGeneration_ = 0;
    QVariantList processes_;
    QVariantMap settings_;
    QVariantMap system_;
    QVariantList cpuHistory_;
    QVariantList memoryHistory_;
    bool systemPending_ = false;
    qint64 shellSerial_ = -1;
    QVariantList windows_;
    QVariantList notifications_;
    QVariantList history_;
    bool doNotDisturb_ = false;
};
