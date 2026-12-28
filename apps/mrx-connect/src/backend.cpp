#include "backend.h"
#include "dbus.h"
#include <QDesktopServices>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSharedPointer>
#include <QStandardPaths>
#include <QFileInfo>
#include <QUrl>

using namespace Dbus;

// kdeconnectd names plugins "kdeconnect_battery"; the UI and the D-Bus object paths use "battery".
static QStringList normalizePlugins(const QStringList &in)
{
    QStringList out;
    for (const QString &p : in) out << (p.startsWith(QLatin1String("kdeconnect_")) ? p.mid(11) : p);
    return out;
}

static QVariantMap emptySftp()
{
    return {{"mounted", false}, {"mountPoint", QString()}, {"busy", false}, {"error", QString()},
            {"dirs", QVariantList()}, {"sshfs", !QStandardPaths::findExecutable("sshfs").isEmpty()},
            {"fusermount", !QStandardPaths::findExecutable("fusermount3").isEmpty() || !QStandardPaths::findExecutable("fusermount").isEmpty()},
            {"checked", false}};
}

QVariantMap Backend::emptyMedia()
{
    return {{"player", QString()}, {"playerList", QStringList()}, {"isPlaying", false},
            {"title", QString()}, {"artist", QString()}, {"album", QString()},
            {"volume", 0}, {"length", 0}, {"position", 0}, {"canSeek", false}, {"art", QString()}};
}

// 5G > LTE > 3G > 2G; used to put the fastest network first.
static int generation(const QString &t)
{
    if (t == QLatin1String("5G")) return 5;
    if (t == QLatin1String("LTE")) return 4;
    if (t == QLatin1String("HSPA") || t == QLatin1String("UMTS") || t == QLatin1String("CDMA2000")) return 3;
    if (t == QLatin1String("EDGE") || t == QLatin1String("GPRS") || t == QLatin1String("GSM") || t == QLatin1String("CDMA")) return 2;
    return 0;
}

// Current KDE Connect reports every SIM in "subscriptionsJson", but its single-value property is only the SIM with
// the best signal, which on a dual-SIM phone is not necessarily the one carrying mobile data.
static void applyConnectivity(DeviceInfo &d, const QVariantMap &p)
{
    QVariantList sims;
    const QJsonArray arr = QJsonDocument::fromJson(p.value("subscriptionsJson").toString().toUtf8()).array();
    for (const QJsonValue &v : arr) {
        const QJsonObject o = v.toObject();
        sims.append(QVariantMap{{"name", o.value("name").toString()}, {"type", o.value("networkType").toString()},
                                {"strength", o.value("signalStrength").toInt()}});
    }
    if (sims.isEmpty() && !p.value("cellularNetworkType").toString().isEmpty())
        sims.append(QVariantMap{{"name", QString()}, {"type", p.value("cellularNetworkType").toString()},
                                {"strength", p.value("cellularNetworkStrength", -1).toInt()}});
    std::stable_sort(sims.begin(), sims.end(), [](const QVariant &a, const QVariant &b) {
        return generation(a.toMap().value("type").toString()) > generation(b.toMap().value("type").toString());
    });
    QStringList types;
    int best = -1;
    for (const QVariant &v : std::as_const(sims)) {
        const QString t = v.toMap().value("type").toString();
        if (!t.isEmpty() && !types.contains(t)) types << t;
        best = qMax(best, v.toMap().value("strength").toInt());
    }
    d.sims = sims;
    d.cellType = types.join(QStringLiteral(" · "));
    d.cellStrength = best;
}

static const QString kNotifIface = QStringLiteral("org.kde.kdeconnect.device.notifications.notification");

Backend::Backend(bool demo, QObject *parent) : QObject(parent), m_demo(demo)
{
    m_refreshTimer.setSingleShot(true);
    m_refreshTimer.setInterval(200);
    connect(&m_refreshTimer, &QTimer::timeout, this, &Backend::refresh);
    m_deviceTimer.setSingleShot(true);
    m_deviceTimer.setInterval(150);
    connect(&m_deviceTimer, &QTimer::timeout, this, [this]() {
        const QSet<QString> ids = m_dirty;
        m_dirty.clear();
        for (const QString &id : ids) loadDevice(id);
    });
    // Safety net only while the window is visible: signals are the normal path, this catches any that were missed.
    m_watchdog.setInterval(20000);
    connect(&m_watchdog, &QTimer::timeout, this, [this]() { if (m_active && !m_demo) refresh(); });
    m_mediaTimer.setSingleShot(true);
    m_mediaTimer.setInterval(250);
    connect(&m_mediaTimer, &QTimer::timeout, this, &Backend::loadMedia);

    m_sftp = emptySftp();
    m_media = emptyMedia();
    m_volumeTimer.setSingleShot(true);
    m_volumeTimer.setInterval(100);
    connect(&m_volumeTimer, &QTimer::timeout, this, &Backend::sendVolume);

    if (m_demo) {
        setOnline(true);
        loadDemo();
        return;
    }

    m_watcher = new QDBusServiceWatcher(Service, bus(),
                                        QDBusServiceWatcher::WatchForRegistration | QDBusServiceWatcher::WatchForUnregistration, this);
    connect(m_watcher, &QDBusServiceWatcher::serviceRegistered, this, [this]() { scheduleRefresh(); });
    connect(m_watcher, &QDBusServiceWatcher::serviceUnregistered, this, [this]() {
        setOnline(false);
        m_devices.clear();
        m_notifications.clear();
        m_sftp = emptySftp();
        m_media = emptyMedia();
        emit sftpChanged();
        emit mediaChanged();
        emitSelectedIfChanged();
    });
    subscribe();
    refresh();
}

// One explicit match rule per signal. A single catch-all rule for the whole service did not deliver on a real
// bus (devices only appeared after a manual rescan), so each signal we care about is subscribed by name.
// An empty path matches every device object.
void Backend::subscribe()
{
    auto sub = [this](const QString &path, const QString &iface, const char *name) {
        bus().connect(Service, path, iface, QString::fromLatin1(name), this, SLOT(onSignal(QDBusMessage)));
    };
    for (const char *n : {"deviceAdded", "deviceRemoved", "deviceVisibilityChanged", "deviceListChanged", "announcedNameChanged"})
        sub(Root, DaemonIface, n);
    for (const char *n : {"reachableChanged", "pairStateChanged", "pairingRequestsChanged", "nameChanged", "typeChanged",
                          "statusIconNameChanged", "pluginsChanged", "trustedChanged", "hasPairingRequestsChanged"})
        sub(QString(), DeviceIface, n);
    const QString p = QStringLiteral("org.kde.kdeconnect.device.");
    sub(QString(), p + "battery", "refreshed");
    sub(QString(), p + "connectivity_report", "refreshed");
    for (const char *n : {"notificationPosted", "notificationUpdated", "notificationRemoved", "allNotificationsRemoved"})
        sub(QString(), p + "notifications", n);
    for (const char *n : {"propertiesChanged", "playerListChanged"})
        sub(QString(), p + "mprisremote", n);
    sub(QString(), p + "remotecommands", "commandsChanged");
    bus().connect(QString(), QStringLiteral("/org/mpris/MediaPlayer2"), QStringLiteral("org.freedesktop.DBus.Properties"),
                  QStringLiteral("PropertiesChanged"), this, SLOT(onSignal(QDBusMessage)));
    for (const char *n : {"mounted", "unmounted"})
        sub(QString(), p + "sftp", n);
}

void Backend::setOnline(bool on)
{
    if (m_online == on) return;
    m_online = on;
    emit onlineChanged();
}

bool Backend::ready() const { return !m_selected.isEmpty(); }

void Backend::fail(const QString &what, const QString &error)
{
    emit toast(error.isEmpty() ? what + QStringLiteral(" failed") : what + QStringLiteral(": ") + error, true);
}

void Backend::startDaemon()
{
    if (m_demo) return;
    // Activation by D-Bus is tried first (refresh); a plain launch is the fallback.
    QProcess::startDetached(QStringLiteral("kdeconnectd"), {});
    QTimer::singleShot(1500, this, &Backend::refresh);
}

void Backend::setActive(bool active)
{
    if (m_active == active) return;
    m_active = active;
    if (m_demo) return;
    if (active) { refresh(); m_watchdog.start(); }
    else m_watchdog.stop();
}

void Backend::emitSelectedIfChanged()
{
    const QVariantMap now = selected();
    if (now == m_lastSelected) return;
    m_lastSelected = now;
    emit selectedChanged();
}

void Backend::commit(const DeviceInfo &d)
{
    if (m_devices.upsert(d) && d.id == m_selected) emitSelectedIfChanged();
}

void Backend::scheduleRefresh() { m_refreshTimer.start(); }
void Backend::scheduleDevice(const QString &id) { m_dirty.insert(id); m_deviceTimer.start(); }

// ---- daemon -----------------------------------------------------------------
void Backend::refresh()
{
    if (m_demo) return;
    call(this, Root, DaemonIface, QStringLiteral("devices"), {false, false},
         [this](bool ok, const QVariantList &args, const QString &) {
             setOnline(ok);
             if (!ok) return;
             const QStringList ids = toStringList(args.value(0));
             m_devices.retain(ids);
             for (const QString &id : ids) loadDevice(id);
             loadAnnounced();
             if (m_selected.isEmpty() || !ids.contains(m_selected)) {
                 // Pick once the first load has had time to land.
                 QTimer::singleShot(400, this, [this]() {
                     if (!m_selected.isEmpty() && m_devices.find(m_selected)) return;
                     QString pick;
                     for (const QString &id : m_devices.ids()) {
                         const DeviceInfo *d = m_devices.find(id);
                         if (d && d->paired && d->reachable) { pick = id; break; }
                     }
                     if (pick.isEmpty() && !m_devices.ids().isEmpty()) pick = m_devices.ids().first();
                     if (!pick.isEmpty()) select(pick);
                 });
             }
         }, 8000);
}

void Backend::loadAnnounced()
{
    call(this, Root, DaemonIface, QStringLiteral("announcedName"), {},
         [this](bool ok, const QVariantList &args, const QString &) {
             if (!ok) return;
             const QString n = args.value(0).toString();
             if (n != m_announced) { m_announced = n; emit announcedNameChanged(); }
         });
}

void Backend::rename(const QString &name)
{
    const QString n = name.trimmed();
    if (n.isEmpty()) return;
    if (m_demo) { m_announced = n; emit announcedNameChanged(); emit toast(QStringLiteral("Demo: name set"), false); return; }
    call(this, Root, DaemonIface, QStringLiteral("setAnnouncedName"), {n},
         [this](bool ok, const QVariantList &, const QString &e) {
             if (ok) { loadAnnounced(); emit toast(QStringLiteral("Device name updated"), false); }
             else fail(QStringLiteral("Rename"), e);
         });
}

// ---- devices ----------------------------------------------------------------
void Backend::loadDevice(const QString &id)
{
    getAll(this, devicePath(id), DeviceIface, [this, id](bool ok, const QVariantMap &p) {
        if (!ok) return;
        const DeviceInfo *prev = m_devices.find(id);
        DeviceInfo d = prev ? *prev : DeviceInfo();
        d.id = id;
        d.name = p.value("name").toString();
        d.type = p.value("type").toString();
        d.iconName = p.value("iconName").toString();
        d.reachable = p.value("isReachable").toBool();
        d.paired = p.value("isPaired").toBool();
        d.pairRequested = p.value("isPairRequested").toBool();
        d.pairRequestedByPeer = p.value("isPairRequestedByPeer").toBool();
        d.supported = normalizePlugins(toStringList(p.value("supportedPlugins")));
        if (!d.reachable) { d.battery = -1; d.cellStrength = -1; d.cellType.clear(); }
        commit(d);

        // Plugins are loaded a moment after a device connects, so ask again shortly if the list is empty.
        call(this, devicePath(id), DeviceIface, QStringLiteral("loadedPlugins"), {},
             [this, id](bool ok2, const QVariantList &args, const QString &) {
                 const DeviceInfo *cur = m_devices.find(id);
                 if (!cur) return;
                 DeviceInfo d2 = *cur;
                 const QStringList before = d2.plugins;
                 if (ok2) d2.plugins = normalizePlugins(toStringList(args.value(0)));   // keep the old list if the call failed
                 commit(d2);
                 if (id == m_selected && d2.plugins != before) loadSelectedExtras();
                 if (d2.reachable && d2.paired && d2.plugins.isEmpty() && m_pluginRetries[id] < 5) {
                     ++m_pluginRetries[id];
                     QTimer::singleShot(900, this, [this, id]() { loadDevice(id); });
                 } else if (!d2.plugins.isEmpty()) {
                     m_pluginRetries.remove(id);
                 }
                 if (!d2.reachable || !d2.paired) return;
                 if (d2.plugins.contains(QStringLiteral("battery")))
                     getAll(this, pluginPath(id, "battery"), pluginIface("battery"), [this, id](bool k, const QVariantMap &b) {
                         const DeviceInfo *c = m_devices.find(id);
                         if (!k || !c) return;
                         DeviceInfo d3 = *c;
                         d3.battery = b.value("charge").toInt();
                         d3.charging = b.value("isCharging").toBool();
                         commit(d3);
                     });
                 if (d2.plugins.contains(QStringLiteral("connectivity_report"))) loadConnectivity(id);
             });
    });
}

void Backend::loadConnectivity(const QString &id)
{
    getAll(this, pluginPath(id, "connectivity_report"), pluginIface("connectivity_report"), [this, id](bool k, const QVariantMap &b) {
        const DeviceInfo *c = m_devices.find(id);
        if (!k || !c) return;
        DeviceInfo d = *c;
        applyConnectivity(d, b);
        commit(d);
    });
}

void Backend::select(const QString &id)
{
    if (id == m_selected && !id.isEmpty()) return;
    m_selected = id;
    m_notifications.clear();
    m_commands.setAll({});
    m_sftp = emptySftp();
    m_media = emptyMedia();   // the whole card, so the previous phone's cover and album do not linger
    emit sftpChanged();
    emit mediaChanged();
    m_lastSelected = selected();
    emit selectedChanged();
    loadSelectedExtras();
}

bool Backend::hasPlugin(const QString &plugin) const
{
    const DeviceInfo *d = m_devices.find(m_selected);
    return d && d->plugins.contains(plugin);
}

void Backend::loadSelectedExtras()
{
    if (m_demo) return;
    const DeviceInfo *d = m_devices.find(m_selected);
    if (!d || !d->paired || !d->reachable) return;
    if (d->plugins.contains(QStringLiteral("notifications"))) loadNotifications();
    if (d->plugins.contains(QStringLiteral("remotecommands"))) loadCommands();
    if (d->plugins.contains(QStringLiteral("mprisremote"))) {
        call(this, pluginPath(m_selected, "mprisremote"), pluginIface("mprisremote"), QStringLiteral("requestPlayerList"));
        loadMedia();
    }
    if (d->plugins.contains(QStringLiteral("sftp"))) loadSftp();
}

void Backend::requestPairing()
{
    if (m_demo) { DeviceInfo d = *m_devices.find(m_selected); d.pairRequested = true; commit(d); emit toast("Demo: pairing requested", false); return; }
    const QString id = m_selected;
    call(this, devicePath(id), DeviceIface, QStringLiteral("requestPairing"), {},
         [this, id](bool ok, const QVariantList &, const QString &e) {
             if (ok) { emit toast(QStringLiteral("Pairing request sent. Accept it on the phone."), false); scheduleDevice(id); return; }
             call(this, devicePath(id), DeviceIface, QStringLiteral("requestPair"), {},
                  [this, id, e](bool ok2, const QVariantList &, const QString &) {
                      if (ok2) scheduleDevice(id); else fail(QStringLiteral("Pairing"), e);
                  });
         });
}

void Backend::acceptPairing()
{
    if (m_demo) { DeviceInfo d = *m_devices.find(m_selected); d.pairRequestedByPeer = false; d.paired = true; d.reachable = true; d.battery = 64; d.plugins = d.supported; commit(d); emit toast("Demo: paired", false); return; }
    const QString id = m_selected;
    call(this, devicePath(id), DeviceIface, QStringLiteral("acceptPairing"), {},
         [this, id](bool ok, const QVariantList &, const QString &e) { if (ok) scheduleDevice(id); else fail(QStringLiteral("Accept"), e); });
}

void Backend::rejectPairing()
{
    if (m_demo) { DeviceInfo d = *m_devices.find(m_selected); d.pairRequestedByPeer = false; d.pairRequested = false; commit(d); return; }
    const QString id = m_selected;
    const bool outgoing = m_devices.find(id) && m_devices.find(id)->pairRequested;
    call(this, devicePath(id), DeviceIface, outgoing ? QStringLiteral("cancelPairing") : QStringLiteral("rejectPairing"), {},
         [this, id](bool ok, const QVariantList &, const QString &e) { if (ok) scheduleDevice(id); else fail(QStringLiteral("Reject"), e); });
}

void Backend::unpair()
{
    if (m_demo) { DeviceInfo d = *m_devices.find(m_selected); d.paired = false; d.reachable = true; d.plugins.clear(); d.battery = -1; commit(d); emit toast("Demo: unpaired", false); return; }
    const QString id = m_selected;
    call(this, devicePath(id), DeviceIface, QStringLiteral("unpair"), {},
         [this, id](bool ok, const QVariantList &, const QString &e) {
             if (ok) { emit toast(QStringLiteral("Device unpaired"), false); scheduleDevice(id); } else fail(QStringLiteral("Unpair"), e);
         });
}

void Backend::setPluginEnabled(const QString &plugin, bool on)
{
    if (m_demo) {
        DeviceInfo d = *m_devices.find(m_selected);
        if (on && !d.plugins.contains(plugin)) d.plugins << plugin;
        if (!on) d.plugins.removeAll(plugin);
        commit(d); return;
    }
    const QString id = m_selected;
    call(this, devicePath(id), DeviceIface, QStringLiteral("setPluginEnabled"), {QStringLiteral("kdeconnect_") + plugin, on},
         [this, id](bool ok, const QVariantList &, const QString &e) { if (ok) scheduleDevice(id); else fail(QStringLiteral("Plugin"), e); });
}

// ---- generic plugin call ------------------------------------------------------
void Backend::plugin(const QString &name, const QString &method, const QVariantList &args, const QString &okText, int timeoutMs)
{
    if (!ready()) return;
    if (m_demo) { if (!okText.isEmpty()) emit toast(QStringLiteral("Demo: ") + okText, false); return; }
    call(this, pluginPath(m_selected, name), pluginIface(name), method, args,
         [this, okText, method](bool ok, const QVariantList &, const QString &e) {
             if (ok) { if (!okText.isEmpty()) emit toast(okText, false); }
             else fail(method, e);
         }, timeoutMs);
}

void Backend::ping(const QString &message)
{
    if (message.isEmpty()) plugin("ping", "sendPing", {}, QStringLiteral("Ping sent"));
    else plugin("ping", "sendPing", {message}, QStringLiteral("Ping sent"));
}
void Backend::ring() { plugin("findmyphone", "ring", {}, QStringLiteral("Phone is ringing")); }
void Backend::sendClipboard() { plugin("clipboard", "sendClipboard", {}, QStringLiteral("Clipboard sent")); }
void Backend::shareText(const QString &text) { if (!text.trimmed().isEmpty()) plugin("share", "shareText", {text}, QStringLiteral("Text sent")); }
void Backend::shareUrl(const QString &url) { if (!url.trimmed().isEmpty()) plugin("share", "shareUrl", {url.trimmed()}, QStringLiteral("Link sent")); }

void Backend::shareFiles(const QVariantList &urls)
{
    if (ready()) shareFilesTo(m_selected, urls);
}

void Backend::shareFilesTo(const QString &deviceId, const QVariantList &urls)
{
    if (deviceId.isEmpty() || urls.isEmpty()) return;
    const QString noun = urls.size() == 1 ? QStringLiteral("file") : QStringLiteral("files");
    if (m_demo) { emit toast(QStringLiteral("Demo: %1 %2 queued").arg(urls.size()).arg(noun), false); return; }
    for (const QVariant &v : urls) {
        const QString u = v.typeId() == QMetaType::QUrl ? v.toUrl().toString() : v.toString();
        call(this, pluginPath(deviceId, "share"), pluginIface("share"), QStringLiteral("shareUrl"), {u},
             [this](bool ok, const QVariantList &, const QString &e) { if (!ok) fail(QStringLiteral("Send"), e); });
    }
    emit toast(QStringLiteral("Sending %1 %2").arg(urls.size()).arg(noun), false);
}

// ---- notifications -------------------------------------------------------------
void Backend::loadNotifications(int retries)
{
    const QString id = m_selected;
    const int changes = m_notificationChanges;
    call(this, pluginPath(id, "notifications"), pluginIface("notifications"), QStringLiteral("activeNotifications"), {},
         [this, id, changes, retries](bool ok, const QVariantList &args, const QString &) {
             if (!ok || id != m_selected) return;
             const QStringList ids = toStringList(args.value(0));
             if (ids.isEmpty()) { m_notifications.clear(); return; }
             auto acc = QSharedPointer<QList<NotificationInfo>>::create();
             auto left = QSharedPointer<int>::create(ids.size());
             for (const QString &pid : ids) {
                 getAll(this, pluginPath(id, "notifications") + QLatin1Char('/') + pid, kNotifIface,
                        [this, id, acc, left, pid, changes, retries](bool k, const QVariantMap &p) {
                            if (k) {
                                NotificationInfo n;
                                n.publicId = pid;
                                n.appName = p.value("appName").toString();
                                n.title = p.value("title").toString();
                                n.text = p.value("text").toString();
                                n.ticker = p.value("ticker").toString();
                                n.replyId = p.value("replyId").toString();
                                n.dismissable = p.value("dismissable", true).toBool();
                                n.silent = p.value("silent").toBool();
                                acc->append(n);
                            }
                            if (--(*left) != 0 || id != m_selected) return;
                            // Something was posted or removed meanwhile: this list may undo it.
                            if (changes != m_notificationChanges && retries > 0) { loadNotifications(retries - 1); return; }
                            m_notifications.setAll(*acc);
                        });
             }
         });
}

void Backend::loadOneNotification(const QString &pid)
{
    const QString id = m_selected;
    getAll(this, pluginPath(id, "notifications") + QLatin1Char('/') + pid, kNotifIface,
           [this, id, pid](bool k, const QVariantMap &p) {
               if (!k || id != m_selected) return;
               NotificationInfo n;
               n.publicId = pid;
               n.appName = p.value("appName").toString();
               n.title = p.value("title").toString();
               n.text = p.value("text").toString();
               n.ticker = p.value("ticker").toString();
               n.replyId = p.value("replyId").toString();
               n.dismissable = p.value("dismissable", true).toBool();
               m_notifications.upsert(n);
           });
}

void Backend::dismissNotification(const QString &publicId)
{
    if (m_demo) { m_notifications.remove(publicId); return; }
    call(this, pluginPath(m_selected, "notifications") + QLatin1Char('/') + publicId, kNotifIface, QStringLiteral("dismiss"), {},
         [this, publicId](bool ok, const QVariantList &, const QString &e) { if (ok) m_notifications.remove(publicId); else fail(QStringLiteral("Dismiss"), e); });
}

void Backend::replyNotification(const QString &replyId, const QString &text)
{
    if (text.trimmed().isEmpty() || replyId.isEmpty()) return;
    plugin("notifications", "sendReply", {replyId, text}, QStringLiteral("Reply sent"));
}

// ---- remote commands -------------------------------------------------------------
void Backend::loadCommands()
{
    const QString id = m_selected;
    getAll(this, pluginPath(id, "remotecommands"), pluginIface("remotecommands"), [this, id](bool ok, const QVariantMap &p) {
        if (!ok || id != m_selected) return;
        const QByteArray raw = p.value("commands").typeId() == QMetaType::QByteArray ? p.value("commands").toByteArray()
                                                                                    : p.value("commands").toString().toUtf8();
        const QJsonObject obj = QJsonDocument::fromJson(raw).object();
        QList<CommandInfo> list;
        for (auto it = obj.begin(); it != obj.end(); ++it) {
            const QJsonObject c = it.value().toObject();
            list.append({it.key(), c.value("name").toString(), c.value("command").toString()});
        }
        std::sort(list.begin(), list.end(), [](const CommandInfo &a, const CommandInfo &b) { return a.name.toLower() < b.name.toLower(); });
        m_commands.setAll(list);
    });
}

void Backend::runCommand(const QString &key) { plugin("remotecommands", "triggerCommand", {key}, QStringLiteral("Command sent")); }

// ---- media ------------------------------------------------------------------------
void Backend::loadMedia()
{
    if (m_demo || !ready()) return;
    const QString id = m_selected;
    getAll(this, pluginPath(id, "mprisremote"), pluginIface("mprisremote"), [this, id](bool ok, const QVariantMap &p) {
        if (!ok || id != m_selected) return;
        const QVariantMap next = {{"player", p.value("player").toString()}, {"playerList", toStringList(p.value("playerList"))},
                   {"isPlaying", p.value("isPlaying").toBool()}, {"title", p.value("title").toString()},
                   {"artist", p.value("artist").toString()}, {"album", p.value("album").toString()},
                   {"volume", p.value("volume").toInt()}, {"length", p.value("length").toInt()},
                   {"position", p.value("position").toInt()}, {"canSeek", p.value("canSeek").toBool()},
                   {"art", m_media.value("art")}};
        if (next != m_media) { m_media = next; emit mediaChanged(); }
        loadArt();
    });
}

void Backend::setArt(const QString &url)
{
    if (m_media.value("art").toString() == url) return;
    m_media["art"] = url;
    emit mediaChanged();
}

// kdeconnectd publishes each phone player on the PC as an MPRIS service whose name is random
// ("org.mpris.MediaPlayer2.kdeconnect.mpris_<id>") and whose Identity ends with " - <device name>".
// The cover image is in that player's Metadata as "mpris:artUrl" (a file the plugin has downloaded).
void Backend::loadArt()
{
    if (m_demo || !ready()) return;
    const DeviceInfo *dev = m_devices.find(m_selected);
    if (!dev) return;
    const QString suffix = QStringLiteral(" - ") + dev->name, id = m_selected;
    QDBusMessage ln = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
                                                     QStringLiteral("org.freedesktop.DBus"), QStringLiteral("ListNames"));
    auto *w = new QDBusPendingCallWatcher(bus().asyncCall(ln, 3000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, suffix, id]() {
        const QDBusMessage r = w->reply();
        w->deleteLater();
        if (r.type() != QDBusMessage::ReplyMessage || id != m_selected) return;
        const QStringList names = toStringList(r.arguments().value(0));
        bool any = false;
        for (const QString &n : names) {
            if (!n.startsWith(QLatin1String("org.mpris.MediaPlayer2.kdeconnect."))) continue;
            any = true;
            getAllOn(this, n, QStringLiteral("/org/mpris/MediaPlayer2"), QStringLiteral("org.mpris.MediaPlayer2"),
                     [this, n, suffix, id](bool ok, const QVariantMap &p) {
                         if (!ok || id != m_selected || !p.value("Identity").toString().endsWith(suffix)) return;
                         getAllOn(this, n, QStringLiteral("/org/mpris/MediaPlayer2"), QStringLiteral("org.mpris.MediaPlayer2.Player"),
                                  [this, id](bool ok2, const QVariantMap &pp) {
                                      if (!ok2 || id != m_selected) return;
                                      const QVariantMap meta = qdbus_cast<QVariantMap>(pp.value("Metadata"));
                                      setArt(meta.value("mpris:artUrl").toString());
                                  });
                     });
        }
        if (!any) setArt(QString());
    });
}

void Backend::mediaAction(const QString &action)
{
    if (m_demo) {
        if (action == "PlayPause" || action == "Play" || action == "Pause") m_media["isPlaying"] = !m_media.value("isPlaying").toBool();
        emit mediaChanged();
        return;
    }
    plugin("mprisremote", "sendAction", {action});
    m_mediaTimer.start();
}

void Backend::sendVolume()
{
    if (m_volume < 0 || m_volumeDevice != m_selected) return;
    setProp(this, pluginPath(m_selected, "mprisremote"), pluginIface("mprisremote"), QStringLiteral("volume"), m_volume);
    m_volume = -1;
    m_volumeTimer.start();
}

void Backend::setMediaVolume(int percent)
{
    percent = qBound(0, percent, 100);
    if (m_demo) { m_media["volume"] = percent; emit mediaChanged(); return; }
    m_volume = percent;
    m_volumeDevice = m_selected;
    if (!m_volumeTimer.isActive()) sendVolume();
    m_media["volume"] = percent;
    emit mediaChanged();
}

void Backend::setMediaPlayer(const QString &player)
{
    if (m_demo) { m_media["player"] = player; emit mediaChanged(); return; }
    setProp(this, pluginPath(m_selected, "mprisremote"), pluginIface("mprisremote"), QStringLiteral("player"), player,
            [this](bool, const QVariantList &, const QString &) { m_mediaTimer.start(); });
}

// ---- sftp ---------------------------------------------------------------------------
void Backend::loadSftp()
{
    if (m_demo || !ready()) return;
    const QString id = m_selected;
    call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("isMounted"), {},
         [this, id](bool ok, const QVariantList &args, const QString &) {
             if (!ok || id != m_selected) return;
             const bool mounted = args.value(0).toBool();
             QVariantMap next = emptySftp();
             next["checked"] = true;
             next["error"] = m_sftp.value("error");
             if (!mounted) next["busy"] = m_sftp.value("busy");   // a mount may still be under way
             if (!mounted) {
                 // Ask the phone which storage locations it offers: with none, mounting cannot work.
                 call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("getDirectories"), {},
                      [this, id, next](bool k, const QVariantList &a2, const QString &) mutable {
                          if (id != m_selected) return;
                          Q_UNUSED(k)
                          QVariantList dirs;
                          const QVariantMap m = toStringMap(a2.value(0));
                          for (auto it = m.cbegin(); it != m.cend(); ++it) dirs.append(QVariantMap{{"path", it.key()}, {"name", it.value().toString()}});
                          next["dirs"] = dirs;
                          m_sftp = next;
                          emit sftpChanged();
                      });
                 return;
             }
             call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("mountPoint"), {},
                  [this, id, next](bool ok2, const QVariantList &a2, const QString &) mutable {
                      if (!ok2 || id != m_selected) return;
                      next["mounted"] = true;
                      next["error"] = QString();
                      next["mountPoint"] = a2.value(0).toString();
                      m_sftp = next;                 // show "mounted" immediately; the folder list follows
                      emit sftpChanged();
                      call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("getDirectories"), {},
                           [this, id, next](bool, const QVariantList &a3, const QString &) mutable {
                               if (id != m_selected) return;
                               QVariantList dirs;
                               const QVariantMap m = toStringMap(a3.value(0));
                               for (auto it = m.cbegin(); it != m.cend(); ++it) dirs.append(QVariantMap{{"path", it.key()}, {"name", it.value().toString()}});
                               next["dirs"] = dirs;
                               m_sftp = next;
                               emit sftpChanged();
                           });
                  });
         });
}

void Backend::mountSftp()
{
    if (m_demo) {
        m_sftp = emptySftp();
        // MRX_DEMO_MOUNT points the demo at a real folder so the file manager has something to browse.
        const QString mp = qEnvironmentVariable("MRX_DEMO_MOUNT", QStringLiteral("/run/user/1000/kdeconnect/demo"));
        m_sftp["mounted"] = true; m_sftp["mountPoint"] = mp; m_sftp["checked"] = true;
        m_sftp["dirs"] = QVariantList{QVariantMap{{"path", mp + "/sdcard"}, {"name", "Internal storage"}}};
        emit sftpChanged();
        return;
    }
    m_sftp["busy"] = true;
    m_sftp["error"] = QString();
    emit sftpChanged();
    const QString id = m_selected;
    call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("mountAndWait"), {},
         [this, id](bool ok, const QVariantList &args, const QString &e) {
             if (id != m_selected) return;
             if (ok && args.value(0).toBool()) { loadSftp(); return; }
             // The plugin keeps the reason (e.g. "sshfs finished with exit code 1"); fetch it for display.
             call(this, pluginPath(id, "sftp"), pluginIface("sftp"), QStringLiteral("getMountError"), {},
                  [this, id, e](bool, const QVariantList &a2, const QString &) {
                      if (id != m_selected) return;
                      QString msg = a2.value(0).toString();
                      if (msg.isEmpty()) msg = e.isEmpty() ? QStringLiteral("The mount did not complete.") : e;
                      m_sftp["busy"] = false;
                      m_sftp["error"] = msg;
                      emit sftpChanged();
                      emit toast(QStringLiteral("Mount failed: ") + msg, true);
                  });
         }, 40000);
}

void Backend::unmountSftp()
{
    if (m_demo) { m_sftp = emptySftp(); m_sftp["checked"] = true; emit sftpChanged(); return; }
    call(this, pluginPath(m_selected, "sftp"), pluginIface("sftp"), QStringLiteral("unmount"), {},
         [this](bool, const QVariantList &, const QString &) { loadSftp(); });
}

void Backend::openSftp()
{
    const QString mp = m_sftp.value("mountPoint").toString();
    if (!mp.isEmpty() && !m_demo) QDesktopServices::openUrl(QUrl::fromLocalFile(mp));
}

void Backend::openPath(const QString &path)
{
    if (!path.isEmpty() && !m_demo) QDesktopServices::openUrl(QUrl::fromLocalFile(path));
}

// ---- remote input ---------------------------------------------------------------------
static void inputCommand(Backend *b, const QString &id, const QVariantMap &cmd)
{
    call(b, pluginPath(id, "remotecontrol"), pluginIface("remotecontrol"), QStringLiteral("sendCommand"), {cmd});
}

void Backend::pointerMove(double dx, double dy) { if (ready() && !m_demo) inputCommand(this, m_selected, {{"dx", dx}, {"dy", dy}}); }
// The phone's accessibility service sums scroll deltas and only scrolls once the sum reaches about 500,
// so raw pixel deltas never get there; scale them so a short drag equals one notch.
void Backend::pointerScroll(double dy) { if (ready() && !m_demo) inputCommand(this, m_selected, {{"scroll", true}, {"dy", dy * 25.0}}); }
void Backend::pointerScrollStep(int direction) { if (ready() && !m_demo) inputCommand(this, m_selected, {{"scroll", true}, {"dy", direction * 600.0}}); }
void Backend::pointerClick(const QString &kind)
{
    if (!ready() || m_demo) return;
    const QString k = kind == "double" ? "doubleclick" : kind == "middle" ? "middleclick" : kind == "right" ? "rightclick" : "singleclick";
    inputCommand(this, m_selected, {{k, true}});
}
void Backend::typeText(const QString &text) { if (ready() && !m_demo && !text.isEmpty()) inputCommand(this, m_selected, {{"key", text}}); }
void Backend::pressKey(int specialKey) { if (ready() && !m_demo) inputCommand(this, m_selected, {{"specialKey", specialKey}}); }

// Current KDE Connect: sendSms(addresses: array of (s), text, attachment urls, subscription id).
// Older versions took two plain strings, so fall back to that when the new signature is not there.
void Backend::sendSms(const QString &number, const QString &text)
{
    if (number.trimmed().isEmpty() || text.trimmed().isEmpty() || !ready()) return;
    if (m_demo) { emit toast(QStringLiteral("Demo: message handed to the phone"), false); emit smsSent(); return; }
    const QString n = number.trimmed(), id = m_selected;
    QDBusArgument addr;
    addr.beginStructure();
    addr << n;
    addr.endStructure();
    const QVariantList addresses{QVariant::fromValue(addr)};
    call(this, pluginPath(id, "sms"), pluginIface("sms"), QStringLiteral("sendSms"),
         {QVariant(addresses), text, QVariant(QVariantList()), QVariant::fromValue(qlonglong(-1))},
         [this, id, n, text](bool ok, const QVariantList &, const QString &e) {
             if (ok) { emit toast(QStringLiteral("Message handed to the phone"), false); emit smsSent(); return; }
             call(this, pluginPath(id, "sms"), pluginIface("sms"), QStringLiteral("sendSms"), {n, text},
                  [this, e](bool ok2, const QVariantList &, const QString &e2) {
                      if (ok2) { emit toast(QStringLiteral("Message handed to the phone"), false); emit smsSent(); }
                      else fail(QStringLiteral("SMS"), e.isEmpty() ? e2 : e);
                  });
         });
}

// Every MPRIS player on the desktop sends these signals. Only the ones from a phone's player (KDE Connect names
// them "org.mpris.MediaPlayer2.kdeconnect.*") should make the media card read the phone again.
void Backend::onMprisChanged(const QString &sender)
{
    if (sender.isEmpty()) { m_mediaTimer.start(); return; }
    const auto known = m_mprisSender.constFind(sender);
    if (known != m_mprisSender.constEnd()) { if (known.value()) m_mediaTimer.start(); return; }
    // First time this sender is seen: find out which well-known name it owns, once.
    QDBusMessage ln = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
                                                     QStringLiteral("org.freedesktop.DBus"), QStringLiteral("ListNames"));
    auto *w = new QDBusPendingCallWatcher(bus().asyncCall(ln, 3000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, sender]() {
        const QDBusMessage r = w->reply();
        w->deleteLater();
        if (r.type() != QDBusMessage::ReplyMessage) { m_mediaTimer.start(); return; }   // cannot tell: behave as before
        const QStringList names = toStringList(r.arguments().value(0));
        QStringList players;
        for (const QString &n : names) if (n.startsWith(QLatin1String("org.mpris.MediaPlayer2."))) players << n;
        if (players.isEmpty()) return;
        if (m_mprisSender.size() > 512) m_mprisSender.clear();
        auto pending = QSharedPointer<int>::create(players.size());
        for (const QString &n : std::as_const(players)) {
            QDBusMessage go = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
                                                             QStringLiteral("org.freedesktop.DBus"), QStringLiteral("GetNameOwner"));
            go << n;
            auto *ow = new QDBusPendingCallWatcher(bus().asyncCall(go, 3000), this);
            connect(ow, &QDBusPendingCallWatcher::finished, this, [this, ow, n, sender, pending]() {
                const QDBusMessage rr = ow->reply();
                ow->deleteLater();
                if (rr.type() == QDBusMessage::ReplyMessage) {
                    const QString owner = rr.arguments().value(0).toString();
                    const bool phone = n.startsWith(QLatin1String("org.mpris.MediaPlayer2.kdeconnect."));
                    if (!owner.isEmpty() && (phone || !m_mprisSender.contains(owner))) m_mprisSender.insert(owner, phone);
                }
                if (--(*pending) == 0 && m_mprisSender.value(sender, false)) m_mediaTimer.start();
            });
        }
    });
}

// ---- daemon signals ---------------------------------------------------------------------
void Backend::onSignal(const QDBusMessage &msg)
{
    if (msg.type() != QDBusMessage::SignalMessage) return;
    const QString iface = msg.interface(), member = msg.member(), path = msg.path();
    const QString devPrefix = Root + QStringLiteral("/devices/");

    if (iface == DaemonIface) {
        if (member == "announcedNameChanged") loadAnnounced();
        else scheduleRefresh();
        return;
    }
    if (iface == QLatin1String("org.freedesktop.DBus.Properties") && path == QLatin1String("/org/mpris/MediaPlayer2")) {
        if (hasPlugin(QStringLiteral("mprisremote"))) onMprisChanged(msg.service());   // only a phone player matters
        return;
    }
    if (!path.startsWith(devPrefix)) return;
    const QStringList parts = path.mid(devPrefix.size()).split(QLatin1Char('/'));
    const QString id = parts.value(0);
    const QString plug = parts.value(1);

    if (iface == DeviceIface) { scheduleDevice(id); return; }
    const QString p = QStringLiteral("org.kde.kdeconnect.device.");
    if (iface == p + "battery" && member == "refreshed") {
        if (const DeviceInfo *c = m_devices.find(id)) {
            DeviceInfo d = *c;
            d.charging = msg.arguments().value(0).toBool();
            d.battery = msg.arguments().value(1).toInt();
            commit(d);
        }
    } else if (iface == p + "connectivity_report" && member == "refreshed") {
        loadConnectivity(id);
    } else if (id == m_selected) {
        if (iface == p + "notifications") {
            ++m_notificationChanges;
            if (member == "notificationPosted" || member == "notificationUpdated") loadOneNotification(msg.arguments().value(0).toString());
            else if (member == "notificationRemoved") m_notifications.remove(msg.arguments().value(0).toString());
            else if (member == "allNotificationsRemoved") m_notifications.clear();
        } else if (iface == p + "mprisremote") {
            m_mediaTimer.start();
        } else if (iface == p + "remotecommands") {
            loadCommands();
        } else if (iface == p + "sftp") {
            loadSftp();
        }
    }
    Q_UNUSED(plug)
}

// ---- demo data ----------------------------------------------------------------------------
void Backend::loadDemo()
{
    const QStringList all = {"battery", "ping", "findmyphone", "share", "clipboard", "notifications", "mprisremote",
                             "remotecontrol", "remotecommands", "sftp", "sms", "connectivity_report"};
    DeviceInfo a; a.id = "demo_pixel"; a.name = "Pixel 8 Pro"; a.type = "smartphone"; a.reachable = true; a.paired = true;
    a.battery = 78; a.charging = true; a.cellType = "5G · LTE"; a.cellStrength = 4; a.sims = {QVariantMap{{"name", "Jio"}, {"type", "5G"}, {"strength", 4}}, QVariantMap{{"name", "Airtel"}, {"type", "LTE"}, {"strength", 3}}}; a.plugins = all; a.supported = all;
    DeviceInfo b; b.id = "demo_tab"; b.name = "Galaxy Tab S9"; b.type = "tablet"; b.paired = true; b.supported = all;
    DeviceInfo c; c.id = "demo_redmi"; c.name = "Redmi Note 13"; c.type = "smartphone"; c.reachable = true; c.pairRequestedByPeer = true; c.supported = all;
    DeviceInfo d; d.id = "demo_laptop"; d.name = "Office Laptop"; d.type = "laptop"; d.reachable = true; d.supported = all;
    DeviceInfo e; e.id = "demo_old"; e.name = "Old Phone"; e.type = "smartphone"; e.reachable = true; e.paired = true; e.battery = 41;
    e.plugins = {"battery", "ping", "share"}; e.supported = all;
    for (const DeviceInfo &x : {a, b, c, d, e}) m_devices.upsert(x);
    m_announced = "MRX-Desktop";
    m_notifications.setAll({
        {"n1", "Messages", "Priya", "Are we still on for the 6 pm demo?", "", "r1", true, false},
        {"n2", "Gmail", "Anna University", "Internal marks have been published for CS3491", "", "", true, false},
        {"n3", "Authenticator", "GitHub", "Your sign-in code is 482 913", "", "", true, false},
        {"n4", "Termux", "SSH session", "Connected to the PC over the local network", "", "", true, false}});
    m_commands.setAll({{"c1", "Lock screen", "loginctl lock-session"}, {"c2", "Open terminal", "foot"},
                       {"c3", "Suspend", "systemctl suspend"}, {"c4", "Screenshot", "mrx-shot --area"}});
    m_media = {{"player", "Spotify"}, {"playerList", QStringList{"Spotify", "YouTube Music"}}, {"isPlaying", true},
               {"title", "Midnight City"}, {"artist", "M83"}, {"album", "Hurry Up, We're Dreaming"},
               {"volume", 62}, {"length", 243000}, {"position", 91000}, {"canSeek", true},
               {"art", qEnvironmentVariableIsSet("MRX_DEMO_ART") ? qEnvironmentVariable("MRX_DEMO_ART") : QStringLiteral("qrc:/MRXConnect/demo-art.png")}};
    m_sftp = emptySftp();
    if (qEnvironmentVariableIsSet("MRX_DEMO_MOUNTED")) {   // start with the phone already mounted (tests and screenshots)
        const QString mp = qEnvironmentVariable("MRX_DEMO_MOUNT", QStringLiteral("/run/user/1000/kdeconnect/demo"));
        m_sftp = emptySftp();
        m_sftp["mounted"] = true; m_sftp["mountPoint"] = mp; m_sftp["checked"] = true;
        m_sftp["dirs"] = QVariantList{QVariantMap{{"path", mp + "/sdcard"}, {"name", "Internal storage"}}};
    }
    m_selected = a.id;
    emit selectedChanged(); emit mediaChanged(); emit sftpChanged(); emit announcedNameChanged();
}
