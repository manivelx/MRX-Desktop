#include <QProcess>
#include <QCoreApplication>
#include "ipc_client.h"
#include "notification_images.h"

#include <QTimer>

#include <QDateTime>
#include <QDir>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QDebug>
#include <QVariantMap>
#include <QJsonValue>

#include <memory>

namespace {
constexpr int kProtocolVersion = 3;
constexpr qsizetype kMaximumFrameBytes = 65'536;

QByteArray encodeEnvelope(quint64 requestId, const QJsonObject &request) {
    const QJsonObject envelope{
        {QStringLiteral("protocol_version"), kProtocolVersion},
        {QStringLiteral("request_id"), static_cast<qint64>(requestId)},
        {QStringLiteral("request"), request},
    };
    QByteArray frame = QJsonDocument(envelope).toJson(QJsonDocument::Compact);
    frame.append('\n');
    return frame;
}
} // namespace

IpcClient::IpcClient(QObject *parent) : QObject(parent) {
    reconnectTimer_.setSingleShot(true);
    connect(&reconnectTimer_, &QTimer::timeout,
            this, &IpcClient::connectSubscription);
}

IpcClient::~IpcClient() {
    reconnectTimer_.stop();
    if (subscription_) {
        QLocalSocket *socket = subscription_;
        subscription_ = nullptr;
        socket->abort();
    }
}

QString IpcClient::socketPath() const {
    const QString runtimeDirectory = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (!runtimeDirectory.isEmpty())
        return QDir(runtimeDirectory).filePath(QStringLiteral("mrx.sock"));

    const QString user = qEnvironmentVariable("USER", QStringLiteral("user"));
    return QStringLiteral("/tmp/mrx-%1/mrx.sock").arg(user);
}

void IpcClient::start() {
    if (subscription_ || reconnectTimer_.isActive())
        return;
    setStatus(QStringLiteral("Connecting to MRX WM"));
    connectSubscription();
}

void IpcClient::connectSubscription() {
    if (subscription_) {
        qInfo().noquote() << "[MRX-IPC] reconnect attempt skipped; subscription socket still exists";
        return;
    }

    qInfo().noquote() << "[MRX-IPC] connecting subscription socket=" << socketPath();
    auto *socket = new QLocalSocket(this);
    subscription_ = socket;
    subscriptionBuffer_.clear();

    connect(socket, &QLocalSocket::connected, this, [this, socket] {
        if (subscription_ != socket)
            return;

        reconnectTimer_.stop();
        reconnectDelayMs_ = 500;
        qInfo().noquote() << "[MRX-IPC] subscription connected";
        setConnected(true);
        setStatus(QStringLiteral("Connected; waiting for MRX state"));

        const QJsonObject request{{QStringLiteral("command"), QStringLiteral("subscribe")}};
        if (socket->write(encodeEnvelope(subscriptionRequestId_, request)) < 0) {
            resetSubscription(socket, socket->errorString());
            return;
        }
        socket->flush();
    });

    connect(socket, &QLocalSocket::readyRead,
            this, &IpcClient::readSubscription);

    connect(socket, &QLocalSocket::disconnected, this, [this, socket] {
        resetSubscription(socket, QStringLiteral("MRX WM disconnected"));
    });

    connect(socket, &QLocalSocket::errorOccurred, this,
            [this, socket](QLocalSocket::LocalSocketError) {
        qWarning().noquote() << "[MRX-IPC] subscription socket error state="
                             << socket->state() << " error=" << socket->errorString();
        // QLocalSocket can report a failed connect while still in ConnectingState.
        // Reset every current errored socket so the reconnect timer can retry.
        if (subscription_ == socket)
            resetSubscription(socket, socket->errorString());
    });

    socket->connectToServer(socketPath(), QIODevice::ReadWrite);
}

void IpcClient::readSubscription() {
    auto *socket = qobject_cast<QLocalSocket *>(sender());
    if (!socket)
        socket = subscription_;
    if (!socket || socket != subscription_)
        return;

    subscriptionBuffer_.append(socket->readAll());
    if (subscriptionBuffer_.size() > kMaximumFrameBytes &&
        !subscriptionBuffer_.contains('\n')) {
        resetSubscription(socket, QStringLiteral("MRX IPC event exceeded 64 KiB"));
        return;
    }

    while (true) {
        const qsizetype newline = subscriptionBuffer_.indexOf('\n');
        if (newline < 0)
            break;

        if (newline > kMaximumFrameBytes) {
            resetSubscription(socket, QStringLiteral("MRX IPC event exceeded 64 KiB"));
            return;
        }
        const QByteArray frame = subscriptionBuffer_.left(newline);
        subscriptionBuffer_.remove(0, newline + 1);
        if (frame.isEmpty())
            continue;
        if (frame.size() > kMaximumFrameBytes) {
            resetSubscription(socket, QStringLiteral("MRX IPC event exceeded 64 KiB"));
            return;
        }

        QJsonParseError parseError;
        const QJsonDocument document = QJsonDocument::fromJson(frame, &parseError);
        if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
            resetSubscription(socket, QStringLiteral("Invalid MRX IPC event: %1")
                                      .arg(parseError.errorString()));
            return;
        }

        const QJsonObject response = document.object();
        if (response.value(QStringLiteral("protocol_version")).toInt(-1) != kProtocolVersion ||
            response.value(QStringLiteral("request_id")).toInteger(-1) !=
                static_cast<qint64>(subscriptionRequestId_)) {
            resetSubscription(socket, QStringLiteral("MRX IPC protocol or subscription ID mismatch"));
            return;
        }
        if (!response.value(QStringLiteral("ok")).toBool()) {
            resetSubscription(socket, response.value(QStringLiteral("message")).toString());
            return;
        }

        const QJsonObject snapshot = response.value(QStringLiteral("snapshot")).toObject();
        if (snapshot.isEmpty()) {
            // Subscribe first returns an acknowledgement; snapshot frames follow on this socket.
            if (response.value(QStringLiteral("message")).toString() ==
                QStringLiteral("subscription started")) {
                continue;
            }
            resetSubscription(socket, QStringLiteral("MRX IPC event did not contain a snapshot"));
            return;
        }
        applySnapshot(snapshot, response.value(QStringLiteral("sequence")).toInteger(0));
    }

    if (subscriptionBuffer_.size() > kMaximumFrameBytes) {
        resetSubscription(socket, QStringLiteral("MRX IPC event exceeded 64 KiB"));
    }
}

void IpcClient::applySnapshot(const QJsonObject &snapshot, qint64 sequence) {
    const QJsonArray monitorArray = snapshot.value(QStringLiteral("monitors")).toArray();
    QJsonObject focusedMonitor;
    QVariantList monitorList;
    for (const QJsonValue &value : monitorArray) {
        const QJsonObject monitor = value.toObject();
        QVariantMap item;
        item.insert(QStringLiteral("name"), monitor.value(QStringLiteral("name")).toString());
        item.insert(QStringLiteral("x"), monitor.value(QStringLiteral("x")).toInt());
        item.insert(QStringLiteral("y"), monitor.value(QStringLiteral("y")).toInt());
        item.insert(QStringLiteral("width"), monitor.value(QStringLiteral("width")).toInt());
        item.insert(QStringLiteral("height"), monitor.value(QStringLiteral("height")).toInt());
        item.insert(QStringLiteral("focused"), monitor.value(QStringLiteral("focused")).toBool());
        item.insert(QStringLiteral("active_workspace"),
                    monitor.value(QStringLiteral("active_workspace")).toInt(1));
        monitorList.append(item);
        if (monitor.value(QStringLiteral("focused")).toBool())
            focusedMonitor = monitor;
    }
    if (focusedMonitor.isEmpty() && !monitorArray.isEmpty())
        focusedMonitor = monitorArray.first().toObject();
    monitors_ = monitorList;

    activeMonitor_ = focusedMonitor.value(QStringLiteral("name")).toString();
    activeWorkspace_ = focusedMonitor.value(QStringLiteral("active_workspace"))
                           .toInt(snapshot.value(QStringLiteral("active_workspace")).toInt(1));
    compositor_ = snapshot.value(QStringLiteral("compositor")).toString();
    // Docks (this panel among them) are managed clients but not open windows.
    windowCount_ = 0;
    const QJsonArray windows = snapshot.value(QStringLiteral("windows")).toArray();
    windows_.clear();
    for (const QJsonValue &window : windows) {
        if (window.toObject().value(QStringLiteral("dock")).toBool())
            continue;
        ++windowCount_;
        windows_.append(window.toObject().toVariantMap());
    }
    notifications_ = snapshot.value(QStringLiteral("notifications")).toArray().toVariantList();
    // A picture that came with a notification is decoded now, while the window manager still
    // has its copy (it keeps it only a few seconds), and held in memory. The entry then names
    // it by "imageKey"; when it cannot be used, "image" is cleared so the card goes straight
    // on to the icon lookup.
    for (QVariant &item : notifications_) {
        QVariantMap entry = item.toMap();
        const QString path = entry.value(QStringLiteral("image")).toString();
        if (path.isEmpty())
            continue;
        const QString key = NotificationImages::instance().ensure(
            entry.value(QStringLiteral("id")).toUInt(), path);
        if (key.isEmpty())
            entry.insert(QStringLiteral("image"), QString());
        else
            entry.insert(QStringLiteral("imageKey"), key);
        item = entry;
    }
    // Keep what was shown, so the notification centre outlives the pop-ups.
    bool historyGrew = false;
    for (const QVariant &item : std::as_const(notifications_)) {
        const QVariantMap entry = item.toMap();
        const qulonglong id = entry.value(QStringLiteral("id")).toULongLong();
        bool known = false;
        for (const QVariant &old : std::as_const(history_))
            known = known || old.toMap().value(QStringLiteral("id")).toULongLong() == id;
        if (!known) {
            QVariantMap stored = entry;
            stored.insert(QStringLiteral("time"),
                          QDateTime::currentDateTime().toString(QStringLiteral("HH:mm")));
            stored.insert(QStringLiteral("stamp"), QDateTime::currentMSecsSinceEpoch());
            history_.append(stored);
            historyGrew = true;
        }
    }
    while (history_.size() > 50)
        history_.removeFirst();
    if (historyGrew)
        emit historyChanged();
    sequence_ = static_cast<qulonglong>(qMax<qint64>(0, sequence));
    settings_ = snapshot.value(QStringLiteral("settings")).toObject().toVariantMap();

    const QJsonArray allWorkspaces = snapshot.value(QStringLiteral("workspaces")).toArray();
    allWorkspaces_.clear();
    QVariantList visibleWorkspaces;
    allWorkspaces_.reserve(allWorkspaces.size());
    visibleWorkspaces.reserve(allWorkspaces.size());
    for (const QJsonValue &value : allWorkspaces) {
        const QJsonObject workspace = value.toObject();
        const QString monitor = workspace.value(QStringLiteral("monitor")).toString();
        QVariantMap item;
        item.insert(QStringLiteral("id"), workspace.value(QStringLiteral("id")).toInt());
        item.insert(QStringLiteral("name"), workspace.value(QStringLiteral("name")).toString());
        item.insert(QStringLiteral("active"), workspace.value(QStringLiteral("active")).toBool());
        item.insert(QStringLiteral("windows"), workspace.value(QStringLiteral("windows")).toInt());
        item.insert(QStringLiteral("monitor"), monitor);
        allWorkspaces_.append(item);
        if (monitor == activeMonitor_)
            visibleWorkspaces.append(item);
    }
    workspaces_ = visibleWorkspaces;

    setStatus(activeMonitor_.isEmpty()
                  ? QStringLiteral("Connected to MRX WM")
                  : QStringLiteral("Connected · %1").arg(activeMonitor_));
    qInfo().noquote() << "[MRX-IPC] snapshot sequence=" << sequence_
                      << " monitor=" << activeMonitor_
                      << " monitorCount=" << monitors_.size()
                      << " workspace=" << activeWorkspace_
                      << " windows=" << windowCount_;
    emit snapshotChanged();

    // The first snapshot after connecting only records the serial, so an old
    // key press is not replayed.
    const QJsonObject request = snapshot.value(QStringLiteral("shell_request")).toObject();
    const qint64 serial = request.value(QStringLiteral("serial")).toInteger(0);
    if (shellSerial_ >= 0 && serial != shellSerial_ && serial > 0)
        emit shellRequested(request.value(QStringLiteral("action")).toString(),
                            request.value(QStringLiteral("monitor")).toString());
    shellSerial_ = serial;
}

QVariantList IpcClient::workspacesForMonitor(const QString &monitor) const {
    QVariantList result;
    if (monitor.isEmpty())
        return result;
    for (const QVariant &value : allWorkspaces_) {
        const QVariantMap workspace = value.toMap();
        if (workspace.value(QStringLiteral("monitor")).toString() == monitor)
            result.append(workspace);
    }
    return result;
}

void IpcClient::resetSubscription(QLocalSocket *socket, const QString &reason) {
    if (!socket || subscription_ != socket)
        return;

    subscription_ = nullptr;
    shellSerial_ = -1;
    setConnected(false);
    setStatus(reason.isEmpty() ? QStringLiteral("MRX WM disconnected") : reason);
    qWarning().noquote() << "[MRX-IPC] subscription reset:" << reason;
    socket->abort();
    socket->deleteLater();
    scheduleReconnect();
}

void IpcClient::scheduleReconnect() {
    if (reconnectTimer_.isActive()) {
        qInfo() << "[MRX-IPC] reconnect already scheduled";
        return;
    }
    qInfo() << "[MRX-IPC] scheduling reconnect in" << reconnectDelayMs_ << "ms";
    reconnectTimer_.start(reconnectDelayMs_);
    reconnectDelayMs_ = qMin(reconnectDelayMs_ * 2, 10'000);
}

void IpcClient::setConnected(bool connected) {
    if (connected_ == connected)
        return;
    connected_ = connected;
    emit connectedChanged();
}

void IpcClient::setStatus(const QString &status) {
    if (status_ == status)
        return;
    status_ = status;
    emit statusChanged();
}

void IpcClient::focusWindow(uint id) {
    sendCommand(QJsonObject{{QStringLiteral("command"), QStringLiteral("focus_window")},
                            {QStringLiteral("id"), static_cast<qint64>(id)}});
}

void IpcClient::closeWindow(uint id) {
    sendCommand(QJsonObject{{QStringLiteral("command"), QStringLiteral("close_window")},
                            {QStringLiteral("id"), static_cast<qint64>(id)}});
}

void IpcClient::dismissNotification(uint id) {
    sendCommand(QJsonObject{{QStringLiteral("command"), QStringLiteral("dismiss_notification")},
                            {QStringLiteral("id"), static_cast<qint64>(id)}});
}

void IpcClient::invokeNotificationAction(uint id, const QString &key) {
    sendCommand(QJsonObject{{QStringLiteral("command"), QStringLiteral("invoke_notification_action")},
                            {QStringLiteral("id"), static_cast<qint64>(id)},
                            {QStringLiteral("key"), key}});
}

// With animations on, the goodbye screen plays (fade in, hold, fade to black: see farewell.qml) before the command goes out.
static int farewellDelayMs(const QVariantMap &settings) {
    return settings.value(QStringLiteral("animation")).toMap().value(QStringLiteral("enabled"), true).toBool() ? 2100 : 0;
}

void IpcClient::power(const QString &action) {
    const QJsonObject command{{QStringLiteral("command"), QStringLiteral("power")},
                              {QStringLiteral("action"), action}};
    const int delay = (action == QLatin1String("poweroff") || action == QLatin1String("reboot"))
                          ? farewellDelayMs(settings()) : 0;
    if (delay == 0) {
        sendCommand(command);
        return;
    }
    emit farewell(action);
    QTimer::singleShot(delay, this, [this, command] { sendCommand(command); });
}

// The WM exits cleanly and the session launcher ends the session with it.
void IpcClient::logout() {
    const QJsonObject command{{QStringLiteral("command"), QStringLiteral("shutdown")}};
    const int delay = farewellDelayMs(settings());
    if (delay == 0) {
        sendCommand(command);
        return;
    }
    emit farewell(QStringLiteral("logout"));
    QTimer::singleShot(delay, this, [this, command] { sendCommand(command); });
}

void IpcClient::refreshSystem() {
    // One reading at a time. A failed request clears the flag on the next tick.
    if (systemPending_) {
        systemPending_ = false;
        return;
    }
    systemPending_ = true;
    sendCommand(QJsonObject{{QStringLiteral("command"), QStringLiteral("system_status")}},
                [this](const QJsonObject &response) {
                    systemPending_ = false;
                    system_ = response.value(QStringLiteral("data")).toObject()
                                  .value(QStringLiteral("system")).toObject().toVariantMap();
                    // Short history for the bar's hover graphs.
                    auto remember = [](QVariantList &list, const QVariant &value) {
                        list.append(value.isValid() && !value.isNull() ? value.toDouble() : 0.0);
                        while (list.size() > 60)
                            list.removeFirst();
                    };
                    remember(cpuHistory_, system_.value(QStringLiteral("cpu_percent")));
                    remember(memoryHistory_, system_.value(QStringLiteral("memory_percent")));
                    emit systemChanged();
                });
}

void IpcClient::control(const QString &name, int value) {
    QJsonObject request{{QStringLiteral("command"), QStringLiteral("control")},
                        {QStringLiteral("control"), name}};
    if (value >= 0)
        request.insert(QStringLiteral("value"), value);
    sendCommand(request, [this](const QJsonObject &) {
        systemPending_ = false;
        refreshSystem();
    });
}

void IpcClient::switchWorkspace(int id) {
    switchWorkspaceOnMonitor(activeMonitor_, id);
}

void IpcClient::switchWorkspaceOnMonitor(const QString &monitor, int id) {
    if (id < 1) {
        emit actionFailed(QStringLiteral("Workspace IDs start at 1"));
        return;
    }
    if (monitor.trimmed().isEmpty()) {
        emit actionFailed(QStringLiteral("A monitor name is required"));
        return;
    }

    const QJsonObject request{
        {QStringLiteral("command"), QStringLiteral("switch_workspace_on_monitor")},
        {QStringLiteral("monitor"), monitor},
        {QStringLiteral("id"), id},
    };
    sendCommand(request);
}

void IpcClient::setSetting(const QString &key, const QVariant &value) {
    if (key.trimmed().isEmpty() || key.toUtf8().size() > 128) {
        emit actionFailed(QStringLiteral("Invalid setting key"));
        return;
    }
    const QJsonObject request{
        {QStringLiteral("command"), QStringLiteral("set_setting")},
        {QStringLiteral("key"), key},
        {QStringLiteral("value"), QJsonValue::fromVariant(value)},
    };
    sendCommand(request, [this](const QJsonObject &response) {
        const QJsonObject operation = response.value(QStringLiteral("operation")).toObject();
        const qint64 operationId = operation.value(QStringLiteral("id")).toInteger(0);
        if (operationId <= 0) {
            emit actionFailed(QStringLiteral("MRX did not return a settings operation ID"));
            return;
        }
        pollOperation(static_cast<qulonglong>(operationId), 0);
    });
}

void IpcClient::loadApplications() {
    const QJsonObject request{{QStringLiteral("command"), QStringLiteral("list_applications")}};
    requestApplications(request, "[MRX-IPC] applications received count=");
}

void IpcClient::searchApplications(const QString &query) {
    if (query.toUtf8().size() > 256) {
        emit actionFailed(QStringLiteral("Application search query is too long"));
        return;
    }
    const QJsonObject request{
        {QStringLiteral("command"), QStringLiteral("search_applications")},
        {QStringLiteral("query"), query},
    };
    requestApplications(request, "[MRX-IPC] application search results count=");
}

// Each command uses its own socket and the WM answers on worker threads, so
// replies can arrive out of order. Only the newest list/search may publish.
// The WM pages large catalogs; pages are collected before publishing.
void IpcClient::requestApplications(const QJsonObject &request, const char *logLabel,
                                    quint64 generation, const QVariantList &previous) {
    if (generation == 0)
        generation = ++applicationsGeneration_;
    sendCommand(request, [this, request, generation, logLabel, previous](const QJsonObject &response) {
        if (generation != applicationsGeneration_)
            return;
        QVariantList collected = previous;
        collected.append(response.value(QStringLiteral("applications")).toArray().toVariantList());
        const qint64 next = response.value(QStringLiteral("next_offset")).toInteger(0);
        if (next > request.value(QStringLiteral("offset")).toInteger(0)) {
            QJsonObject following = request;
            following.insert(QStringLiteral("offset"), next);
            requestApplications(following, logLabel, generation, collected);
            return;
        }
        applications_ = collected;
        qInfo().noquote() << logLabel << applications_.size();
        emit applicationsChanged();
    });
}

void IpcClient::loadProcesses() {
    const QJsonObject request{{QStringLiteral("command"), QStringLiteral("list_processes")}};
    sendCommand(request, [this](const QJsonObject &response) {
        processes_ = response.value(QStringLiteral("processes")).toArray().toVariantList();
        qInfo().noquote() << "[MRX-IPC] process records received count=" << processes_.size();
        emit processesChanged();
    });
}

void IpcClient::launchApplication(const QString &desktopFileId) {
    if (desktopFileId.isEmpty() || desktopFileId.toUtf8().size() > 255 ||
        desktopFileId.contains(QLatin1Char('/')) ||
        desktopFileId.contains(QLatin1Char('\\'))) {
        emit actionFailed(QStringLiteral("Invalid application ID"));
        return;
    }
    const QJsonObject request{
        {QStringLiteral("command"), QStringLiteral("launch_application")},
        {QStringLiteral("desktop_file_id"), desktopFileId},
    };
    sendCommand(request, [this](const QJsonObject &response) {
        const QJsonObject operation = response.value(QStringLiteral("operation")).toObject();
        const qint64 operationId = operation.value(QStringLiteral("id")).toInteger(0);
        if (operationId <= 0) {
            emit actionFailed(QStringLiteral("MRX did not return a launch operation ID"));
            return;
        }
        pollOperation(static_cast<qulonglong>(operationId), 0, true);
    });
}

void IpcClient::pollOperation(qulonglong operationId, int attempt, bool refreshProcesses) {
    if (attempt >= 50) {
        emit actionFailed(QStringLiteral("Timed out waiting for MRX operation"));
        return;
    }
    const QJsonObject request{
        {QStringLiteral("command"), QStringLiteral("get_operation")},
        {QStringLiteral("id"), static_cast<qint64>(operationId)},
    };
    sendCommand(request, [this, operationId, attempt, refreshProcesses](const QJsonObject &response) {
        const QJsonObject operation = response.value(QStringLiteral("operation")).toObject();
        const QString status = operation.value(QStringLiteral("status")).toString();
        const QString message = operation.value(QStringLiteral("message")).toString();
        if (status == QStringLiteral("queued") || status == QStringLiteral("running")) {
            QTimer::singleShot(100, this, [this, operationId, attempt, refreshProcesses] {
                pollOperation(operationId, attempt + 1, refreshProcesses);
            });
        } else if (status == QStringLiteral("succeeded")) {
            qInfo().noquote() << (refreshProcesses
                ? "[MRX-IPC] application launch completed:"
                : "[MRX-IPC] operation completed:") << message;
            emit actionCompleted(message);
            // refreshProcesses is only set for application launches.
            if (refreshProcesses) {
                emit applicationLaunched();
                loadProcesses();
            }
        } else {
            emit actionFailed(message.isEmpty()
                ? QStringLiteral("MRX operation failed") : message);
            if (refreshProcesses)
                loadProcesses();
        }
    });
}

void IpcClient::sendCommand(const QJsonObject &request,
                           std::function<void(const QJsonObject &)> onResponse) {
    auto *socket = new QLocalSocket(this);
    const quint64 requestId = nextRequestId_++;
    const auto buffer = std::make_shared<QByteArray>();
    const auto finished = std::make_shared<bool>(false);

    connect(socket, &QLocalSocket::connected, socket,
            [this, socket, request, requestId, finished] {
        if (socket->write(encodeEnvelope(requestId, request)) < 0) {
            *finished = true;
            emit actionFailed(socket->errorString());
            socket->abort();
            return;
        }
        socket->flush();
    });

    connect(socket, &QLocalSocket::readyRead, this,
            [this, socket, buffer, finished, requestId, onResponse] {
        buffer->append(socket->readAll());
        if (buffer->size() > kMaximumFrameBytes && !buffer->contains('\n')) {
            if (!*finished) {
                *finished = true;
                emit actionFailed(QStringLiteral("MRX IPC response exceeded 64 KiB"));
            }
            socket->abort();
            return;
        }

        const qsizetype newline = buffer->indexOf('\n');
        if (newline < 0 || *finished)
            return;
        if (newline > kMaximumFrameBytes) {
            *finished = true;
            emit actionFailed(QStringLiteral("MRX IPC response exceeded 64 KiB"));
            socket->abort();
            return;
        }

        *finished = true;
        const QByteArray frame = buffer->left(newline);
        QJsonParseError parseError;
        const QJsonDocument document = QJsonDocument::fromJson(frame, &parseError);
        if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
            emit actionFailed(QStringLiteral("Invalid MRX IPC response: %1")
                              .arg(parseError.errorString()));
        } else {
            const QJsonObject response = document.object();
            if (response.value(QStringLiteral("protocol_version")).toInt(-1) != kProtocolVersion ||
                response.value(QStringLiteral("request_id")).toInteger(-1) !=
                    static_cast<qint64>(requestId)) {
                emit actionFailed(QStringLiteral("MRX IPC response version or request ID mismatch"));
            } else if (response.value(QStringLiteral("ok")).toBool()) {
                if (onResponse)
                    onResponse(response);
                else
                    emit actionCompleted(response.value(QStringLiteral("message")).toString());
            } else {
                emit actionFailed(response.value(QStringLiteral("message")).toString());
            }
        }
        socket->disconnectFromServer();
    });

    connect(socket, &QLocalSocket::errorOccurred, socket,
            [this, socket, finished](QLocalSocket::LocalSocketError) {
        if (*finished)
            return;
        *finished = true;
        emit actionFailed(socket->errorString());
        socket->abort();
        socket->deleteLater();
    });

    connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);

    QTimer::singleShot(3'000, socket, [this, socket, finished] {
        if (*finished || socket->state() == QLocalSocket::UnconnectedState)
            return;
        *finished = true;
        emit actionFailed(QStringLiteral("MRX IPC command timed out"));
        socket->abort();
    });

    socket->connectToServer(socketPath(), QIODevice::ReadWrite);
}

void IpcClient::lockScreen() {
    // The installed link is `mrx-lock`; fall back to this binary in lock mode.
    if (!QProcess::startDetached(QStringLiteral("mrx-lock"), {}))
        QProcess::startDetached(QCoreApplication::applicationFilePath(), {QStringLiteral("--lock")});
}
