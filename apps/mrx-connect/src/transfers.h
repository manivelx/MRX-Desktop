// KDE's job-progress service, so file transfers are drawn by MRX Connect instead of the plain
// KDE progress window. KIO first asks "org.kde.kuiserver" what it supports, then sends each job
// to "org.kde.JobViewServer"; this answers both.
#pragma once
#include <QDBusAbstractAdaptor>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusServiceWatcher>
#include <QList>
#include <QObject>
#include <QVariantMap>

class Transfers;

class JobView : public QObject {
    Q_OBJECT
public:
    JobView(int id, const QString &owner, Transfers *parent);
    const int id;
    const QString owner;       // D-Bus name of the program that runs the job
    QVariantMap state;         // the merged update() properties
    bool done = false;
    QString error;
    QString path() const { return QStringLiteral("/org/mrx/Connect/jobs/%1").arg(id); }
    QVariantMap describe() const;
};

class Transfers : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY changed)
public:
    explicit Transfers(QObject *parent = nullptr);
    // Takes over the progress service. False when another desktop already provides it.
    bool serve(QDBusConnection bus);
    QVariantList jobs() const;

    Q_INVOKABLE void cancel(int id);
    Q_INVOKABLE void dismiss(int id);

    QDBusObjectPath add(const QString &owner, const QVariantMap &hints);
    void update(JobView *view, const QVariantMap &properties);
    void finish(JobView *view, uint errorCode, const QString &message);

    static QString bytesText(qulonglong bytes);
    static QString timeText(qulonglong seconds);

signals:
    void changed();
    void added();

private:
    JobView *find(int id) const;
    void remove(JobView *view);
    QList<JobView *> m_views;
    QDBusConnection m_bus = QDBusConnection(QStringLiteral("mrx-none"));
    QDBusServiceWatcher *m_watcher = nullptr;
    int m_next = 0;
};

class JobViewServerAdaptor : public QDBusAbstractAdaptor {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.JobViewServerV2")
public:
    explicit JobViewServerAdaptor(QObject *host, Transfers *transfers) : QDBusAbstractAdaptor(host), m_transfers(transfers) {}
public slots:
    QDBusObjectPath requestView(const QString &desktopEntry, int capabilities, const QVariantMap &hints, const QDBusMessage &message);
private:
    Transfers *m_transfers;
};

class KuiServerAdaptor : public QDBusAbstractAdaptor {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.kuiserver")
public:
    explicit KuiServerAdaptor(QObject *host) : QDBusAbstractAdaptor(host) {}
public slots:
    bool requiresJobTracker() { return false; }
};

class JobViewAdaptor : public QDBusAbstractAdaptor {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.JobViewV3")
public:
    JobViewAdaptor(JobView *view, Transfers *transfers) : QDBusAbstractAdaptor(view), m_view(view), m_transfers(transfers) {}
public slots:
    Q_NOREPLY void update(const QVariantMap &properties) { m_transfers->update(m_view, properties); }
    Q_NOREPLY void terminate(uint errorCode, const QString &errorMessage, const QVariantMap &) { m_transfers->finish(m_view, errorCode, errorMessage); }
signals:
    void cancelRequested();
    void suspendRequested();
    void resumeRequested();
private:
    JobView *m_view;
    Transfers *m_transfers;
};
