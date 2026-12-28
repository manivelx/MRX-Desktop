#include "dbus.h"

namespace Dbus {

QDBusConnection bus() { return QDBusConnection::sessionBus(); }

void call(QObject *ctx, const QString &path, const QString &iface, const QString &method,
          const QVariantList &args, Callback cb, int timeoutMs)
{
    callOn(ctx, Service, path, iface, method, args, cb, timeoutMs);
}

void callOn(QObject *ctx, const QString &service, const QString &path, const QString &iface, const QString &method,
            const QVariantList &args, Callback cb, int timeoutMs)
{
    QDBusMessage m = QDBusMessage::createMethodCall(service, path, iface, method);
    if (!args.isEmpty())
        m.setArguments(args);
    auto *w = new QDBusPendingCallWatcher(bus().asyncCall(m, timeoutMs), ctx);
    QObject::connect(w, &QDBusPendingCallWatcher::finished, ctx, [w, cb]() {
        const QDBusMessage r = w->reply();
        const bool ok = r.type() == QDBusMessage::ReplyMessage;
        if (cb)
            cb(ok, r.arguments(), ok ? QString() : r.errorMessage());
        w->deleteLater();
    });
}

void getAll(QObject *ctx, const QString &path, const QString &iface, MapCallback cb)
{
    getAllOn(ctx, Service, path, iface, cb);
}

void getAllOn(QObject *ctx, const QString &service, const QString &path, const QString &iface, MapCallback cb)
{
    callOn(ctx, service, path, QStringLiteral("org.freedesktop.DBus.Properties"), QStringLiteral("GetAll"),
         {iface}, [cb](bool ok, const QVariantList &args, const QString &) {
             QVariantMap out;
             if (ok && !args.isEmpty())
                 out = qdbus_cast<QVariantMap>(args.first().value<QDBusArgument>());
             cb(ok, out);
         });
}

void setProp(QObject *ctx, const QString &path, const QString &iface, const QString &name,
             const QVariant &value, Callback cb)
{
    call(ctx, path, QStringLiteral("org.freedesktop.DBus.Properties"), QStringLiteral("Set"),
         {iface, name, QVariant::fromValue(QDBusVariant(value))}, cb);
}

QStringList toStringList(const QVariant &v)
{
    if (v.typeId() == QMetaType::QStringList)
        return v.toStringList();
    if (v.canConvert<QDBusArgument>())
        return qdbus_cast<QStringList>(v);
    return v.toStringList();
}

QVariantMap toStringMap(const QVariant &v)
{
    if (v.typeId() == QMetaType::QVariantMap)
        return v.toMap();
    QVariantMap out;
    if (!v.canConvert<QDBusArgument>())
        return out;
    const QDBusArgument arg = v.value<QDBusArgument>();
    if (arg.currentSignature() == QLatin1String("a{ss}")) {
        const QMap<QString, QString> ss = qdbus_cast<QMap<QString, QString>>(arg);
        for (auto it = ss.cbegin(); it != ss.cend(); ++it)
            out.insert(it.key(), it.value());
        return out;
    }
    return qdbus_cast<QVariantMap>(arg);
}

QString devicePath(const QString &id) { return Root + QStringLiteral("/devices/") + id; }
QString pluginPath(const QString &id, const QString &plugin) { return devicePath(id) + QLatin1Char('/') + plugin; }
QString pluginIface(const QString &plugin) { return DeviceIface + QLatin1Char('.') + plugin; }

} // namespace Dbus
