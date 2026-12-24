#pragma once
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QObject>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>
#include <functional>

// One place for "run a short tool and hand back its output". adb, scrcpy and friends all go through this,
// so the timeout and the failed-to-start handling behave the same everywhere.
namespace Proc {

// `input`, when given, is written to the program's stdin: the place for anything that must not show
// up in the process list. Runs `program args` without blocking. `done(exitCode, mergedOutput)` is called once on the owner's thread:
// exit code -1 and a short message when the program cannot be started, whatever it printed after a timeout kill.
inline void run(QObject *owner, const QString &program, const QStringList &args,
                std::function<void(int, const QString &)> done, int timeoutMs, const QByteArray &input = {})
{
    auto *p = new QProcess(owner);
    p->setProcessChannelMode(QProcess::MergedChannels);
    auto *t = new QTimer(p);
    t->setSingleShot(true);
    QObject::connect(t, &QTimer::timeout, p, [p]() { p->kill(); });
    QObject::connect(p, &QProcess::errorOccurred, owner, [p, done, program](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { done(-1, program + QStringLiteral(" could not be started")); p->deleteLater(); }
    });
    QObject::connect(p, &QProcess::finished, owner, [p, done](int code, QProcess::ExitStatus) {
        done(code, QString::fromLocal8Bit(p->readAll()));
        p->deleteLater();
    });
    p->start(program, args);
    if (!input.isEmpty()) { p->write(input); p->closeWriteChannel(); }
    t->start(timeoutMs);
}

// A desktop notification (org.freedesktop.Notifications), fire and forget.
inline void notify(const QString &summary, const QString &body, int timeoutMs = 5000)
{
    QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.Notifications"), QStringLiteral("/org/freedesktop/Notifications"),
                                                    QStringLiteral("org.freedesktop.Notifications"), QStringLiteral("Notify"));
    m << QStringLiteral("MRX Connect") << uint(0) << QStringLiteral("mrx-connect") << summary << body << QStringList() << QVariantMap() << timeoutMs;
    QDBusConnection::sessionBus().asyncCall(m);
}

}  // namespace Proc
