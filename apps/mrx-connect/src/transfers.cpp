#include "transfers.h"
#include <QDBusConnectionInterface>
#include <QFileInfo>
#include <QTimer>
#include <QUrl>

static const auto kServerPath = QStringLiteral("/JobViewServer");

QDBusObjectPath JobViewServerAdaptor::requestView(const QString &, int, const QVariantMap &hints, const QDBusMessage &message)
{
    return m_transfers->add(message.service(), hints);
}

JobView::JobView(int id_, const QString &owner_, Transfers *parent) : QObject(parent), id(id_), owner(owner_) {}

QString Transfers::bytesText(qulonglong bytes)
{
    static const char *units[] = {"B", "KiB", "MiB", "GiB", "TiB"};
    double value = double(bytes);
    int unit = 0;
    while (value >= 1024.0 && unit < 4) { value /= 1024.0; ++unit; }
    return QStringLiteral("%1 %2").arg(value, 0, 'f', unit == 0 ? 0 : 1).arg(QLatin1String(units[unit]));
}

QString Transfers::timeText(qulonglong seconds)
{
    if (seconds >= 3600) return QStringLiteral("%1 h %2 min").arg(seconds / 3600).arg((seconds % 3600) / 60);
    if (seconds >= 60) return QStringLiteral("%1 min %2 s").arg(seconds / 60).arg(seconds % 60);
    return QStringLiteral("%1 s").arg(seconds);
}

QVariantMap JobView::describe() const
{
    const qulonglong total = state.value(QStringLiteral("totalBytes")).toULongLong();
    const qulonglong sent = state.value(QStringLiteral("processedBytes")).toULongLong();
    const qulonglong speed = state.value(QStringLiteral("speed")).toULongLong();
    const qulonglong files = state.value(QStringLiteral("totalFiles")).toULongLong();
    int percent = state.value(QStringLiteral("percent")).toInt();
    if (total > 0) percent = int(qMin<qulonglong>(100, sent * 100 / total));
    if (done && error.isEmpty()) percent = 100;

    // The second field is where a received file lands; the first is its name when sending.
    QString name = state.value(QStringLiteral("descriptionValue2")).toString();
    if (name.isEmpty()) name = state.value(QStringLiteral("descriptionValue1")).toString();
    if (name.startsWith(QLatin1String("file:"))) name = QUrl(name).toLocalFile();
    if (name.startsWith(QLatin1Char('/'))) name = QFileInfo(name).fileName();

    QString detail;
    if (!error.isEmpty()) detail = error;
    else if (done) detail = total > 0 ? Transfers::bytesText(total) + QStringLiteral(" done") : QStringLiteral("Done");
    else {
        QStringList parts;
        if (total > 0) parts << Transfers::bytesText(sent) + QStringLiteral(" of ") + Transfers::bytesText(total);
        if (speed > 0) {
            parts << Transfers::bytesText(speed) + QStringLiteral("/s");
            if (total > sent) parts << Transfers::timeText((total - sent + speed - 1) / speed) + QStringLiteral(" left");
        }
        if (files > 1) parts << QStringLiteral("file %1 of %2").arg(qMax<qulonglong>(1, state.value(QStringLiteral("processedFiles")).toULongLong())).arg(files);
        detail = parts.join(QStringLiteral("  ·  "));
    }
    return {{QStringLiteral("id"), id},
            {QStringLiteral("title"), state.value(QStringLiteral("title"), QStringLiteral("File transfer"))},
            {QStringLiteral("name"), name},
            {QStringLiteral("percent"), percent},
            {QStringLiteral("detail"), detail},
            {QStringLiteral("done"), done},
            {QStringLiteral("failed"), !error.isEmpty()}};
}

Transfers::Transfers(QObject *parent) : QObject(parent) {}

bool Transfers::serve(QDBusConnection bus)
{
    if (!bus.isConnected()) return false;
    auto *host = new QObject(this);
    new JobViewServerAdaptor(host, this);
    new KuiServerAdaptor(host);
    if (!bus.registerObject(kServerPath, host, QDBusConnection::ExportAdaptors)) return false;
    // The view server first: a client that sees "kuiserver" must already be able to reach it.
    if (!bus.registerService(QStringLiteral("org.kde.JobViewServer"))) return false;
    if (!bus.registerService(QStringLiteral("org.kde.kuiserver"))) {
        bus.unregisterService(QStringLiteral("org.kde.JobViewServer"));
        return false;
    }
    m_bus = bus;
    // A job whose program dies never terminates its view; drop it.
    m_watcher = new QDBusServiceWatcher(this);
    m_watcher->setConnection(bus);
    m_watcher->setWatchMode(QDBusServiceWatcher::WatchForUnregistration);
    connect(m_watcher, &QDBusServiceWatcher::serviceUnregistered, this, [this](const QString &name) {
        const QList<JobView *> views = m_views;
        for (JobView *view : views)
            if (view->owner == name && !view->done) finish(view, 2, QStringLiteral("The transfer stopped"));
    });
    return true;
}

QVariantList Transfers::jobs() const
{
    QVariantList out;
    for (const JobView *view : m_views) out.append(view->describe());
    return out;
}

QDBusObjectPath Transfers::add(const QString &owner, const QVariantMap &hints)
{
    auto *view = new JobView(++m_next, owner, this);
    view->state = hints;
    new JobViewAdaptor(view, this);
    m_bus.registerObject(view->path(), view, QDBusConnection::ExportAdaptors);
    if (m_watcher && !owner.isEmpty()) m_watcher->addWatchedService(owner);
    m_views.append(view);
    emit changed();
    emit added();
    return QDBusObjectPath(view->path());
}

void Transfers::update(JobView *view, const QVariantMap &properties)
{
    if (view->done) return;
    for (auto it = properties.cbegin(); it != properties.cend(); ++it) view->state.insert(it.key(), it.value());
    emit changed();
}

void Transfers::finish(JobView *view, uint errorCode, const QString &message)
{
    if (view->done) return;
    view->done = true;
    // Code 1 is KJob::KilledJobError: the user cancelled, so there is nothing to report.
    if (errorCode == 1) { remove(view); return; }
    if (errorCode != 0) view->error = message.isEmpty() ? QStringLiteral("The transfer failed") : message;
    emit changed();
    // A finished transfer leaves by itself; a failed one stays until it is read.
    if (errorCode == 0) QTimer::singleShot(2500, view, [this, view]() { remove(view); });
}

JobView *Transfers::find(int id) const
{
    for (JobView *view : m_views)
        if (view->id == id) return view;
    return nullptr;
}

void Transfers::cancel(int id)
{
    JobView *view = find(id);
    if (!view) return;
    if (view->done) { remove(view); return; }
    if (auto *adaptor = view->findChild<JobViewAdaptor *>()) emit adaptor->cancelRequested();
}

void Transfers::dismiss(int id)
{
    if (JobView *view = find(id)) remove(view);
}

void Transfers::remove(JobView *view)
{
    if (!m_views.removeOne(view)) return;
    m_bus.unregisterObject(view->path());
    view->deleteLater();
    emit changed();
}
