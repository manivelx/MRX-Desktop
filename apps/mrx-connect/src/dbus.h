// Thin asynchronous helpers over QtDBus. Nothing here blocks the GUI thread and
// nothing relies on introspection data, because some kdeconnectd builds ship
// introspection XML that fails to parse.
#pragma once
#include <QtDBus>
#include <functional>

namespace Dbus {

inline const QString Service = QStringLiteral("org.kde.kdeconnect");
inline const QString Root = QStringLiteral("/modules/kdeconnect");
inline const QString DaemonIface = QStringLiteral("org.kde.kdeconnect.daemon");
inline const QString DeviceIface = QStringLiteral("org.kde.kdeconnect.device");

using Callback = std::function<void(bool ok, const QVariantList &args, const QString &error)>;
using MapCallback = std::function<void(bool ok, const QVariantMap &props)>;

QDBusConnection bus();

void call(QObject *ctx, const QString &path, const QString &iface, const QString &method,
          const QVariantList &args = {}, Callback cb = {}, int timeoutMs = 5000);
void getAll(QObject *ctx, const QString &path, const QString &iface, MapCallback cb);
// The same two calls against another service (used for the MPRIS player that kdeconnectd publishes).
void callOn(QObject *ctx, const QString &service, const QString &path, const QString &iface, const QString &method,
            const QVariantList &args = {}, Callback cb = {}, int timeoutMs = 5000);
void getAllOn(QObject *ctx, const QString &service, const QString &path, const QString &iface, MapCallback cb);
void setProp(QObject *ctx, const QString &path, const QString &iface, const QString &name,
             const QVariant &value, Callback cb = {});

QStringList toStringList(const QVariant &v);
QVariantMap toStringMap(const QVariant &v);   // a{ss} or a{sv}

QString devicePath(const QString &id);
QString pluginPath(const QString &id, const QString &plugin);
QString pluginIface(const QString &plugin);

} // namespace Dbus
