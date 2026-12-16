#pragma once

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusContext>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QObject>
#include <QTimer>
#include <QVariantMap>

// The media player the shell shows, read straight from D-Bus (MPRIS), with no
// playerctl and no polling: players announce changes and this follows them.
// The active player is the one playing, else the one that changed last.
// `media` is {} when no player exists, otherwise
//   {player, playing, title, artist, album, artUrl, length, position,
//    canNext, canPrevious, canSeek, track}
// with length and position in seconds. Position is a snapshot; the UI
// advances it with its own timer while playing and calls refreshPosition().
class MprisClient final : public QObject, protected QDBusContext {
    Q_OBJECT
    Q_PROPERTY(QVariantMap media READ media NOTIFY mediaChanged)
public:
    explicit MprisClient(QObject *parent = nullptr)
        : QObject(parent), bus_(QDBusConnection::sessionBus()) {
        if (!bus_.isConnected())
            return;
        // A wildcard QDBusServiceWatcher does not report players that start after the
        // shell (a browser only appears on the bus once something plays), so follow the
        // bus daemon's own NameOwnerChanged instead.
        bus_.connect(QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
                     QStringLiteral("org.freedesktop.DBus"), QStringLiteral("NameOwnerChanged"), this,
                     SLOT(onOwnerChanged(QString, QString, QString)));
        bus_.connect(QString(), kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                     QStringLiteral("PropertiesChanged"), this,
                     SLOT(onPropertiesChanged(QString, QVariantMap, QStringList)));
        bus_.connect(QString(), kPath, kPlayer, QStringLiteral("Seeked"), this, SLOT(onSeeked(qlonglong)));
        const QStringList names = bus_.interface()->registeredServiceNames().value();
        for (const QString &name : names)
            if (name.startsWith(kPrefix))
                addPlayer(name);
        // Some players (browsers in particular) do not announce every change, so what
        // the panels show is re-read now and then. It costs nothing when no player runs.
        auto *poll = new QTimer(this);
        poll->setInterval(2000);
        connect(poll, &QTimer::timeout, this, [this] {
            // Safety net: pick up a player the signal missed.
            const QStringList live = bus_.interface()->registeredServiceNames().value();
            for (const QString &n : live)
                if (n.startsWith(kPrefix) && !players_.contains(n))
                    addPlayer(n);
            const QStringList names = players_.keys();
            for (const QString &name : names)
                fetch(name);
        });
        poll->start();
    }

    QVariantMap media() const { return media_; }

    // Bluetooth headsets (through BlueZ's MPRIS proxy) and some players answer Play and Pause
    // but not PlayPause, so ask for the opposite of the current state explicitly and fall
    // back to PlayPause when that is refused.
    Q_INVOKABLE void playPause() {
        if (active_.isEmpty()) return;
        const QString status = players_.value(active_).value(QStringLiteral("PlaybackStatus")).toString();
        const QString first = status == QLatin1String("Playing") ? QStringLiteral("Pause") : QStringLiteral("Play");
        const QString asked = active_;
        auto *w = new QDBusPendingCallWatcher(
            bus_.asyncCall(QDBusMessage::createMethodCall(asked, kPath, kPlayer, first), 1500), this);
        connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, asked] {
            const bool failed = QDBusPendingReply<>(*w).isError();
            w->deleteLater();
            if (failed)
                bus_.asyncCall(QDBusMessage::createMethodCall(asked, kPath, kPlayer, QStringLiteral("PlayPause")));
            QTimer::singleShot(250, this, [this, asked] { if (players_.contains(asked)) fetch(asked); });
        });
    }
    Q_INVOKABLE void next() { call(QStringLiteral("Next")); }
    Q_INVOKABLE void previous() { call(QStringLiteral("Previous")); }
    // Jump by a number of seconds (negative goes back).
    Q_INVOKABLE void seekBy(double seconds) {
        if (active_.isEmpty()) return;
        QDBusMessage m = QDBusMessage::createMethodCall(active_, kPath, kPlayer, QStringLiteral("Seek"));
        m << qlonglong(seconds * 1000000.0);
        bus_.asyncCall(m);
    }
    // Jump to an absolute second.
    Q_INVOKABLE void seekTo(double seconds) {
        if (active_.isEmpty() || trackId_.path().isEmpty()) return;
        position_ = seconds;
        QDBusMessage m = QDBusMessage::createMethodCall(active_, kPath, kPlayer, QStringLiteral("SetPosition"));
        m << QVariant::fromValue(trackId_) << qlonglong(seconds * 1000000.0);
        bus_.asyncCall(m);
        media_.insert(QStringLiteral("position"), seconds);
        emit mediaChanged();
    }
    Q_INVOKABLE void refreshPosition() {
        if (active_.isEmpty()) return;
        QDBusMessage m = QDBusMessage::createMethodCall(active_, kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                        QStringLiteral("Get"));
        m << QString(kPlayer) << QStringLiteral("Position");
        const QString asked = active_;
        auto *w = new QDBusPendingCallWatcher(bus_.asyncCall(m, 800), this);
        connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, asked] {
            QDBusPendingReply<QDBusVariant> r = *w;
            w->deleteLater();
            if (r.isError() || asked != active_) return;
            setPosition(double(r.value().variant().toLongLong()) / 1e6);
        });
    }

signals:
    void mediaChanged();

private slots:
    void onOwnerChanged(const QString &name, const QString &, const QString &owner) {
        if (!name.startsWith(kPrefix))
            return;
        if (owner.isEmpty())
            dropPlayer(name);
        else
            addPlayer(name);
    }
    void onPropertiesChanged(const QString &iface, const QVariantMap &changed, const QStringList &) {
        if (iface != QLatin1String(kPlayer)) return;
        const QString sender = message().service();
        const QString name = owners_.key(sender);
        if (name.isEmpty()) return;
        QVariantMap &state = players_[name];
        // The stored position belongs to the old track; never carry it into the new one.
        if (changed.contains(QStringLiteral("Metadata")))
            state.remove(QStringLiteral("Position"));
        for (auto it = changed.begin(); it != changed.end(); ++it)
            state.insert(it.key(), it.value());
        unpack(state);
        if (changed.contains(QStringLiteral("PlaybackStatus")) || active_.isEmpty() ||
            changed.contains(QStringLiteral("Metadata")))
            choose(name);
        else if (name == active_)
            publish();
    }
    void onSeeked(qlonglong micro) {
        const QString name = owners_.key(message().service());
        if (name.isEmpty() || name != active_) return;
        setPosition(double(micro) / 1e6);
    }

private:
    static constexpr const char *kPrefix = "org.mpris.MediaPlayer2.";
    static constexpr const char *kPlayer = "org.mpris.MediaPlayer2.Player";
    inline static const QString kPath = QStringLiteral("/org/mpris/MediaPlayer2");

    void addPlayer(const QString &name) {
        if (players_.contains(name)) return;
        // playerctld is a proxy that stays on the bus after the real player closes and keeps
        // reporting the last track as playing; the shell must not treat it as a player.
        if (name.endsWith(QLatin1String(".playerctld"))) return;
        players_.insert(name, {});
        // The unique bus name identifies the sender of later signals.
        const QDBusReply<QString> owner = bus_.interface()->serviceOwner(name);
        if (owner.isValid())
            owners_.insert(name, owner.value());
        fetch(name);
    }
    // Read every property of one player. Used when it appears and again by the poll below.
    void fetch(const QString &name) {
        QDBusMessage m = QDBusMessage::createMethodCall(name, kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                        QStringLiteral("GetAll"));
        m << QString(kPlayer);
        auto *w = new QDBusPendingCallWatcher(bus_.asyncCall(m, 1500), this);
        connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, name] {
            QDBusPendingReply<QVariantMap> r = *w;
            w->deleteLater();
            if (r.isError()) {
                qWarning("MPRIS: reading %s failed: %s", qPrintable(name), qPrintable(r.error().message()));
                return;
            }
            if (!players_.contains(name)) return;
            QVariantMap fresh = r.value();
            unpack(fresh);
            const QVariantMap before = players_.value(name);
            if (fresh == before) return;
            players_[name] = fresh;
            // Position moves all the time while playing: that alone must not make this
            // player the active one (two playing players would take turns).
            QVariantMap a = fresh, b = before;
            a.remove(QStringLiteral("Position"));
            b.remove(QStringLiteral("Position"));
            if (a != b)
                choose(name);
            else if (name == active_ && fresh.contains(QStringLiteral("Position")))
                setPosition(double(fresh.value(QStringLiteral("Position")).toLongLong()) / 1e6);
        });
    }
    // Metadata arrives as a raw D-Bus argument, which never compares equal to
    // itself; keep it as a plain map so an unchanged player reads as unchanged.
    static void unpack(QVariantMap &state) {
        const auto it = state.find(QStringLiteral("Metadata"));
        if (it != state.end())
            *it = qdbus_cast<QVariantMap>(*it);
    }
    void dropPlayer(const QString &name) {
        players_.remove(name);
        owners_.remove(name);
        if (name == active_) { active_.clear(); choose(QString()); }
    }
    // Make `candidate` active when it plays or nothing better exists; fall back
    // to any player that is still around when the active one left.
    void choose(const QString &candidate) {
        const auto playing = [this](const QString &n) {
            return players_.value(n).value(QStringLiteral("PlaybackStatus")).toString() == QLatin1String("Playing");
        };
        if (!candidate.isEmpty() && (active_.isEmpty() || playing(candidate) || !playing(active_)))
            active_ = candidate;
        if (active_.isEmpty() || !players_.contains(active_)) {
            active_.clear();
            for (auto it = players_.begin(); it != players_.end(); ++it)
                if (playing(it.key())) { active_ = it.key(); break; }
            if (active_.isEmpty() && !players_.isEmpty()) active_ = players_.firstKey();
        }
        publish();
        refreshPosition();
    }
    void setPosition(double seconds) {
        position_ = seconds;
        if (media_.isEmpty() || qAbs(media_.value(QStringLiteral("position")).toDouble() - seconds) <= 0.4)
            return;
        media_.insert(QStringLiteral("position"), seconds);
        emit mediaChanged();
    }
    void publish() {
        QVariantMap out;
        if (!active_.isEmpty()) {
            const QVariantMap p = players_.value(active_);
            const QVariantMap meta = qdbus_cast<QVariantMap>(p.value(QStringLiteral("Metadata")));
            const QString status = p.value(QStringLiteral("PlaybackStatus")).toString();
            const bool emptyTrack = meta.value(QStringLiteral("xesam:title")).toString().isEmpty();
            if (emptyTrack && status != QLatin1String("Playing")) {
                // A player with nothing loaded: show "Nothing is playing".
                if (media_ != out) { media_ = out; emit mediaChanged(); }
                return;
            }
            QString artist;
            const QVariant a = meta.value(QStringLiteral("xesam:artist"));
            if (a.canConvert<QStringList>()) artist = a.toStringList().join(QStringLiteral(", "));
            if (meta.contains(QStringLiteral("mpris:trackid")))
                trackId_ = QDBusObjectPath(meta.value(QStringLiteral("mpris:trackid")).value<QDBusObjectPath>());
            // A new track (or another player) starts from that player's own position.
            const QString track = active_ + QLatin1Char('\n') + trackId_.path() + QLatin1Char('\n') +
                                  meta.value(QStringLiteral("xesam:title")).toString() + QLatin1Char('\n') + artist;
            if (track != track_) {
                track_ = track;
                position_ = double(p.value(QStringLiteral("Position")).toLongLong()) / 1e6;
            }
            out = QVariantMap{
                {QStringLiteral("player"), active_.mid(int(qstrlen(kPrefix))).section(QLatin1Char('.'), 0, 0)},
                {QStringLiteral("playing"), status == QLatin1String("Playing")},
                {QStringLiteral("status"), status},
                {QStringLiteral("title"), meta.value(QStringLiteral("xesam:title")).toString()},
                {QStringLiteral("artist"), artist},
                {QStringLiteral("album"), meta.value(QStringLiteral("xesam:album")).toString()},
                {QStringLiteral("artUrl"), meta.value(QStringLiteral("mpris:artUrl")).toString()},
                {QStringLiteral("length"), double(meta.value(QStringLiteral("mpris:length")).toLongLong()) / 1e6},
                {QStringLiteral("position"), position_},
                {QStringLiteral("track"), track},
                {QStringLiteral("canNext"), p.value(QStringLiteral("CanGoNext"), true).toBool()},
                {QStringLiteral("canPrevious"), p.value(QStringLiteral("CanGoPrevious"), true).toBool()},
                {QStringLiteral("canSeek"), p.value(QStringLiteral("CanSeek"), false).toBool()}};
        }
        if (out != media_) {
            media_ = out;
            emit mediaChanged();
        }
    }
    void call(const QString &method) {
        if (active_.isEmpty()) return;
        bus_.asyncCall(QDBusMessage::createMethodCall(active_, kPath, kPlayer, method));
    }

    QDBusConnection bus_;
    QMap<QString, QVariantMap> players_;
    QMap<QString, QString> owners_;
    QString active_;
    QDBusObjectPath trackId_;
    QString track_;
    double position_ = 0;
    QVariantMap media_;
};
