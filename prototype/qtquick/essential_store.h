#pragma once

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

// Everything Essential Space and Essential Apps remember: captured notes, the
// small apps the user added, and the Glyph Matrix mode. It lives in one JSON
// file in the user's data directory and is rewritten atomically on each change.
class EssentialStore final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList notes READ notes NOTIFY changed)
    Q_PROPERTY(QVariantList apps READ apps NOTIFY changed)
    Q_PROPERTY(QString glyphMode READ glyphMode WRITE setGlyphMode NOTIFY changed)
    Q_PROPERTY(QString glyphStyle READ glyphStyle WRITE setGlyphStyle NOTIFY changed)
    Q_PROPERTY(bool widgetsHidden READ widgetsHidden WRITE setWidgetsHidden NOTIFY changed)
    Q_PROPERTY(bool dockAutoHide READ dockAutoHide WRITE setDockAutoHide NOTIFY changed)
    Q_PROPERTY(bool dockDisabled READ dockDisabled WRITE setDockDisabled NOTIFY changed)
    Q_PROPERTY(QVariantMap prefs READ prefs NOTIFY changed)

public:
    static constexpr int kMaxNotes = 500;
    static constexpr int kMaxApps = 24;
    static constexpr int kMaxNoteLength = 2000;

    explicit EssentialStore(QString path = defaultPath(), QObject *parent = nullptr)
        : QObject(parent), path_(std::move(path)) {
        load();
        // One write shortly after the last change, not one per change (a dragged slider or two
        // quick taps used to rewrite and sync the whole file each time). Event-driven, never periodic.
        saveTimer_.setSingleShot(true);
        saveTimer_.setInterval(400);
        connect(&saveTimer_, &QTimer::timeout, this, [this] { flush(); });
    }
    ~EssentialStore() override { flush(); }

    // Writes now if something changed since the last write.
    void flush() {
        saveTimer_.stop();
        if (!dirty_)
            return;
        dirty_ = false;
        save();
    }

    static QString defaultPath() {
        return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) +
               QStringLiteral("/mrx/essential.json");
    }

    QVariantList notes() const { return notes_; }
    QVariantList apps() const { return apps_; }
    QString glyphMode() const { return glyphMode_; }
    QString glyphStyle() const { return glyphStyle_; }

    QVariantMap prefs() const { return prefs_; }
    // Small shell preferences (bar indicators, idle times, ...). Keys are short words.
    Q_INVOKABLE QVariant pref(const QString &key, const QVariant &fallback = {}) const {
        return prefs_.contains(key) ? prefs_.value(key) : fallback;
    }
    // Pinned apps for the top bar: [{id, name, icon}], at most 8.
    Q_INVOKABLE QVariantList pinnedApps() const { return prefs_.value(QStringLiteral("pinned_apps")).toList(); }
    Q_INVOKABLE bool isPinned(const QString &desktopId) const {
        for (const QVariant &v : pinnedApps())
            if (v.toMap().value(QStringLiteral("id")).toString() == desktopId)
                return true;
        return false;
    }
    Q_INVOKABLE void togglePin(const QString &desktopId, const QString &name, const QString &icon) {
        if (desktopId.isEmpty() || desktopId.size() > 120)
            return;
        QVariantList list = pinnedApps();
        for (int i = 0; i < list.size(); ++i) {
            if (list.at(i).toMap().value(QStringLiteral("id")).toString() == desktopId) {
                list.removeAt(i);
                setPref(QStringLiteral("pinned_apps"), list);
                return;
            }
        }
        if (list.size() >= 8)
            return;
        list.append(QVariantMap{{QStringLiteral("id"), desktopId}, {QStringLiteral("name"), name.left(60)},
                                {QStringLiteral("icon"), icon.left(120)}});
        setPref(QStringLiteral("pinned_apps"), list);
    }
    Q_INVOKABLE void setPref(const QString &key, const QVariant &value) {
        if (key.isEmpty() || key.size() > 40 || prefs_.value(key) == value)
            return;
        if (!prefs_.contains(key) && prefs_.size() >= 64)
            return;
        prefs_.insert(key, value);
        commit();
    }
    bool dockAutoHide() const { return dockAutoHide_; }
    void setDockAutoHide(bool hide) {
        if (hide == dockAutoHide_)
            return;
        dockAutoHide_ = hide;
        commit();
    }
    bool dockDisabled() const { return dockDisabled_; }
    void setDockDisabled(bool disabled) {
        if (disabled == dockDisabled_)
            return;
        dockDisabled_ = disabled;
        commit();
    }
    bool widgetsHidden() const { return widgetsHidden_; }
    void setWidgetsHidden(bool hidden) {
        if (hidden == widgetsHidden_)
            return;
        widgetsHidden_ = hidden;
        commit();
    }
    void setGlyphMode(const QString &mode) {
        if (!kModes.contains(mode) || mode == glyphMode_)
            return;
        glyphMode_ = mode;
        commit();
    }
    void setGlyphStyle(const QString &style) {
        if (!kStyles.contains(style) || style == glyphStyle_)
            return;
        glyphStyle_ = style;
        commit();
    }

    // Returns the new note's id, or 0 when the text is empty.
    Q_INVOKABLE int addNote(const QString &text) {
        const QString clean = text.trimmed().left(kMaxNoteLength);
        if (clean.isEmpty())
            return 0;
        const int id = ++lastId_;
        notes_.prepend(QVariantMap{{QStringLiteral("id"), id},
                                   {QStringLiteral("text"), clean},
                                   {QStringLiteral("created"), QDateTime::currentSecsSinceEpoch()}});
        while (notes_.size() > kMaxNotes)
            notes_.removeLast();
        commit();
        return id;
    }
    Q_INVOKABLE void removeNote(int id) {
        for (int i = 0; i < notes_.size(); ++i) {
            if (notes_.at(i).toMap().value(QStringLiteral("id")).toInt() == id) {
                notes_.removeAt(i);
                commit();
                return;
            }
        }
    }
    // Notes whose text contains every word of the query, newest first.
    Q_INVOKABLE QVariantList searchNotes(const QString &query) const {
        const QStringList words = query.toLower().split(QLatin1Char(' '), Qt::SkipEmptyParts);
        if (words.isEmpty())
            return notes_;
        QVariantList found;
        for (const QVariant &item : notes_) {
            const QString text = item.toMap().value(QStringLiteral("text")).toString().toLower();
            bool all = true;
            for (const QString &word : words)
                all = all && text.contains(word);
            if (all)
                found.append(item);
        }
        return found;
    }

    // Returns the new app's id, or 0 for an unknown kind or a full list.
    Q_INVOKABLE int addApp(const QString &kind) {
        if (!kKinds.contains(kind) || apps_.size() >= kMaxApps)
            return 0;
        const int id = ++lastId_;
        apps_.append(QVariantMap{{QStringLiteral("id"), id},
                                 {QStringLiteral("kind"), kind},
                                 {QStringLiteral("pinned"), false},
                                 {QStringLiteral("data"), QVariantMap{}}});
        commit();
        return id;
    }
    Q_INVOKABLE void removeApp(int id) {
        for (int i = 0; i < apps_.size(); ++i) {
            if (apps_.at(i).toMap().value(QStringLiteral("id")).toInt() == id) {
                apps_.removeAt(i);
                commit();
                return;
            }
        }
    }
    Q_INVOKABLE void setPinned(int id, bool pinned) {
        updateApp(id, [pinned](QVariantMap &app) { app.insert(QStringLiteral("pinned"), pinned); });
    }
    // Small per-app values, such as a water count or a countdown target.
    Q_INVOKABLE void setData(int id, const QString &key, const QVariant &value) {
        if (key.isEmpty() || key.size() > 32)
            return;
        updateApp(id, [&](QVariantMap &app) {
            QVariantMap data = app.value(QStringLiteral("data")).toMap();
            data.insert(key, value);
            app.insert(QStringLiteral("data"), data);
        });
    }

    static const QStringList kKinds;
    static const QStringList kModes;
    static const QStringList kStyles;

signals:
    void changed();

private:
    template <typename Edit> void updateApp(int id, Edit edit) {
        for (int i = 0; i < apps_.size(); ++i) {
            QVariantMap app = apps_.at(i).toMap();
            if (app.value(QStringLiteral("id")).toInt() == id) {
                edit(app);
                apps_[i] = app;
                commit();
                return;
            }
        }
    }

    void commit() {
        dirty_ = true;
        saveTimer_.start();
        emit changed();
    }

    void load() {
        QFile file(path_);
        if (!file.open(QIODevice::ReadOnly))
            return;
        const QJsonObject root = QJsonDocument::fromJson(file.read(4 * 1024 * 1024)).object();
        notes_ = root.value(QStringLiteral("notes")).toArray().toVariantList().mid(0, kMaxNotes);
        apps_ = root.value(QStringLiteral("apps")).toArray().toVariantList().mid(0, kMaxApps);
        const QString mode = root.value(QStringLiteral("glyph_mode")).toString();
        if (kModes.contains(mode))
            glyphMode_ = mode;
        const QString style = root.value(QStringLiteral("glyph_style")).toString();
        if (kStyles.contains(style))
            glyphStyle_ = style;
        widgetsHidden_ = root.value(QStringLiteral("widgets_hidden")).toBool();
        dockAutoHide_ = root.value(QStringLiteral("dock_auto_hide")).toBool();
        dockDisabled_ = root.value(QStringLiteral("dock_disabled")).toBool();
        prefs_ = root.value(QStringLiteral("prefs")).toObject().toVariantMap();
        lastId_ = root.value(QStringLiteral("last_id")).toInt();
        for (const QVariant &item : std::as_const(notes_))
            lastId_ = qMax(lastId_, item.toMap().value(QStringLiteral("id")).toInt());
        for (const QVariant &item : std::as_const(apps_))
            lastId_ = qMax(lastId_, item.toMap().value(QStringLiteral("id")).toInt());
    }

    void save() const {
        QDir().mkpath(QFileInfo(path_).absolutePath());
        QSaveFile file(path_);
        if (!file.open(QIODevice::WriteOnly))
            return;
        const QJsonObject root{
            {QStringLiteral("notes"), QJsonArray::fromVariantList(notes_)},
            {QStringLiteral("apps"), QJsonArray::fromVariantList(apps_)},
            {QStringLiteral("glyph_mode"), glyphMode_},
            {QStringLiteral("glyph_style"), glyphStyle_},
            {QStringLiteral("widgets_hidden"), widgetsHidden_},
            {QStringLiteral("dock_auto_hide"), dockAutoHide_},
            {QStringLiteral("dock_disabled"), dockDisabled_},
            {QStringLiteral("prefs"), QJsonObject::fromVariantMap(prefs_)},
            {QStringLiteral("last_id"), lastId_}};
        file.write(QJsonDocument(root).toJson(QJsonDocument::Compact));
        file.commit();
    }

    QString path_;
    QTimer saveTimer_;
    bool dirty_ = false;
    QVariantMap prefs_;
    QVariantList notes_;
    QVariantList apps_;
    QString glyphMode_ = QStringLiteral("clock");
    QString glyphStyle_ = QStringLiteral("matrix");
    bool widgetsHidden_ = false;
    bool dockAutoHide_ = false;
    bool dockDisabled_ = false;
    int lastId_ = 0;
};

inline const QStringList EssentialStore::kKinds = {
    QStringLiteral("countdown"), QStringLiteral("pomodoro"), QStringLiteral("dice"),
    QStringLiteral("water"), QStringLiteral("note")};
inline const QStringList EssentialStore::kModes = {
    QStringLiteral("clock"), QStringLiteral("face"), QStringLiteral("rhythm"),
    QStringLiteral("load")};
inline const QStringList EssentialStore::kStyles = {
    QStringLiteral("matrix"), QStringLiteral("bar"), QStringLiteral("strip")};
