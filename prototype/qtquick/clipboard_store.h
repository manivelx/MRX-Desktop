#pragma once

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QString>
#include <QStringList>

// The clipboard history without any Qt GUI: the newest `kMaximumEntries` texts.
//
// While the session runs the list lives in RAM, and a copy of it is kept in `livePath`
// (a tmpfs such as $XDG_RUNTIME_DIR) so a restarted shell does not lose it. The file on the
// SSD (`diskPath`) is written once, by persist(), when the shell is quitting - never on a
// timer and never per copy. After a crash or power loss the disk file simply holds the
// history of the previous clean exit.
class ClipboardStore {
public:
    static constexpr int kMaximumEntries = 100;
    static constexpr int kMaximumLength = 20000;

    ClipboardStore(QString livePath, QString diskPath)
        : livePath_(std::move(livePath)), diskPath_(std::move(diskPath)) {
        // The RAM copy is newer than the disk file whenever it exists.
        if (!livePath_.isEmpty() && read(livePath_))
            dirty_ = true; // not on disk yet
        else
            read(diskPath_);
    }

    const QStringList &entries() const { return entries_; }
    bool dirty() const { return dirty_; }

    // True when the list changed. Writes only the RAM copy.
    bool add(const QString &text) {
        if (text.trimmed().isEmpty() || text.size() > kMaximumLength)
            return false;
        if (!entries_.isEmpty() && entries_.first() == text)
            return false;
        entries_.removeAll(text);
        entries_.prepend(text);
        while (entries_.size() > kMaximumEntries)
            entries_.removeLast();
        dirty_ = true;
        writeLive();
        return true;
    }

    // An explicit user action: the history is gone from RAM and from the disk right away.
    void clear() {
        entries_.clear();
        writeLive();
        dirty_ = true;
        persist();
    }

    // The one write to the SSD. Does nothing when the disk file is already current.
    void persist() {
        if (!dirty_)
            return;
        if (write(diskPath_))
            dirty_ = false;
    }

private:
    bool read(const QString &path) {
        QFile f(path);
        if (path.isEmpty() || !f.open(QIODevice::ReadOnly))
            return false;
        entries_.clear();
        for (const QJsonValue &v : QJsonDocument::fromJson(f.readAll()).array())
            if (v.isString() && entries_.size() < kMaximumEntries)
                entries_ << v.toString();
        return true;
    }
    bool write(const QString &path) const {
        if (path.isEmpty())
            return false;
        QDir().mkpath(QFileInfo(path).absolutePath());
        QSaveFile f(path);
        if (!f.open(QIODevice::WriteOnly))
            return false;
        f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        f.write(QJsonDocument(QJsonArray::fromStringList(entries_)).toJson(QJsonDocument::Compact));
        return f.commit();
    }
    void writeLive() const { write(livePath_); }

    QString livePath_, diskPath_;
    QStringList entries_;
    bool dirty_ = false;
};
