#pragma once

#include "clipboard_store.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QMimeData>
#include <QObject>
#include <QStandardPaths>
#include <QStringList>
#include <QTimer>

// Text copies, newest first (the last 100). They live in RAM while the session runs, with a copy
// in $XDG_RUNTIME_DIR (tmpfs) so a restarted shell keeps them; the file on the SSD,
// ~/.local/share/mrx/clipboard-history.json (owner-only), is written once, when the shell quits.
// Entries a password manager marks as secret are not recorded.
class ClipboardHistory final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList entries READ entries NOTIFY changed)

public:
    explicit ClipboardHistory(QObject *parent = nullptr)
        : QObject(parent), store_(livePath(), diskPath()) {
        connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this,
                &ClipboardHistory::capture);
        // dataChanged is not delivered for every owner change on X11, so look now and then.
        auto *poll = new QTimer(this);
        poll->setInterval(1500);
        connect(poll, &QTimer::timeout, this, &ClipboardHistory::capture);
        poll->start();
    }

    QStringList entries() const { return store_.entries(); }

    Q_INVOKABLE void copy(int index) {
        if (index >= 0 && index < store_.entries().size())
        {
            QGuiApplication::clipboard()->setText(store_.entries().at(index));
            emit copied();
        }
    }

    Q_INVOKABLE void clear() {
        store_.clear();
        emit changed();
    }

    // The single write to the SSD: called when the shell is quitting.
    void persist() { store_.persist(); }

signals:
    void changed();
    void copied();

private:
    void capture() {
        const QMimeData *data = QGuiApplication::clipboard()->mimeData();
        if (!data || !data->hasText() ||
            data->hasFormat(QStringLiteral("x-kde-passwordManagerHint")))
            return;
        if (store_.add(data->text()))
            emit changed();
    }

    static QString livePath() {
        const QString runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
        return runtime.isEmpty() ? QString() : runtime + QStringLiteral("/mrx/clipboard-history.json");
    }
    static QString diskPath() {
        return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) +
               QStringLiteral("/mrx/clipboard-history.json");
    }

    ClipboardStore store_;
};
