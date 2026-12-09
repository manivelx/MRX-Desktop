#pragma once

#include <QClipboard>
#include <QGuiApplication>
#include <QMimeData>
#include <QFileInfo>
#include <QObject>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QTimer>

// Text copies, newest first, kept across restarts in ~/.local/share/mrx/clipboard-history.json
// (owner-only file). Capped at 300 entries.
// Entries a password manager marks as secret are not recorded.
class ClipboardHistory final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList entries READ entries NOTIFY changed)

public:
    explicit ClipboardHistory(QObject *parent = nullptr) : QObject(parent) {
        connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this,
                &ClipboardHistory::capture);
        load();
        // dataChanged is not delivered for every owner change on X11, so look now and then.
        auto *poll = new QTimer(this);
        poll->setInterval(1500);
        connect(poll, &QTimer::timeout, this, &ClipboardHistory::capture);
        poll->start();
    }

    QStringList entries() const { return entries_; }

    Q_INVOKABLE void copy(int index) {
        if (index >= 0 && index < entries_.size())
        {
            QGuiApplication::clipboard()->setText(entries_.at(index));
            emit copied();
        }
    }

    Q_INVOKABLE void clear() {
        entries_.clear();
        save();
        emit changed();
    }

signals:
    void changed();
    void copied();

private:
    static constexpr int kMaximumEntries = 300;
    static constexpr int kMaximumLength = 20000;

    void capture() {
        const QMimeData *data = QGuiApplication::clipboard()->mimeData();
        if (!data || !data->hasText() ||
            data->hasFormat(QStringLiteral("x-kde-passwordManagerHint")))
            return;
        const QString text = data->text();
        if (text.trimmed().isEmpty() || text.size() > kMaximumLength)
            return;
        if (!entries_.isEmpty() && entries_.first() == text)
            return;
        entries_.removeAll(text);
        entries_.prepend(text);
        while (entries_.size() > kMaximumEntries)
            entries_.removeLast();
        save();
        emit changed();
    }

    static QString path() {
        return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) +
               QStringLiteral("/mrx/clipboard-history.json");
    }
    void load() {
        QFile f(path());
        if (!f.open(QIODevice::ReadOnly)) return;
        for (const QJsonValue &v : QJsonDocument::fromJson(f.readAll()).array())
            if (v.isString() && entries_.size() < kMaximumEntries) entries_ << v.toString();
    }
    void save() {
        QDir().mkpath(QFileInfo(path()).absolutePath());
        QSaveFile f(path());
        if (!f.open(QIODevice::WriteOnly)) return;
        f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        f.write(QJsonDocument(QJsonArray::fromStringList(entries_)).toJson(QJsonDocument::Compact));
        f.commit();
    }

    QStringList entries_;
};
