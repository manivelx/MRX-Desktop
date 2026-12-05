#pragma once

#include <QClipboard>
#include <QGuiApplication>
#include <QMimeData>
#include <QObject>
#include <QStringList>

// Recent text copies, kept in memory only and lost when the shell exits.
// Entries a password manager marks as secret are not recorded.
class ClipboardHistory final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList entries READ entries NOTIFY changed)

public:
    explicit ClipboardHistory(QObject *parent = nullptr) : QObject(parent) {
        connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this,
                &ClipboardHistory::capture);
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
        emit changed();
    }

signals:
    void changed();
    void copied();

private:
    static constexpr int kMaximumEntries = 20;
    static constexpr int kMaximumLength = 20000;

    void capture() {
        const QMimeData *data = QGuiApplication::clipboard()->mimeData();
        if (!data || !data->hasText() ||
            data->hasFormat(QStringLiteral("x-kde-passwordManagerHint")))
            return;
        const QString text = data->text();
        if (text.trimmed().isEmpty() || text.size() > kMaximumLength)
            return;
        entries_.removeAll(text);
        entries_.prepend(text);
        while (entries_.size() > kMaximumEntries)
            entries_.removeLast();
        emit changed();
    }

    QStringList entries_;
};
