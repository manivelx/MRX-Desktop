#pragma once
#include <QElapsedTimer>
#include <QObject>
#include <QProcess>
#include <QTimer>
#include <QVariantList>

// File operations for the in-app file manager (copy with progress and speed, new folder, rename, delete).
// Anything that changes or deletes files is refused unless it lies inside `root` (the mounted phone folder).
class FileOps : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(double progress READ progress NOTIFY changed)      // 0..1, or -1 when not known
    Q_PROPERTY(bool error READ error NOTIFY changed)
    Q_PROPERTY(QString root READ root WRITE setRoot NOTIFY changed)
public:
    explicit FileOps(QObject *parent = nullptr) : QObject(parent) {
        m_poll.setInterval(400);
        connect(&m_poll, &QTimer::timeout, this, &FileOps::pollProgress);
    }
    bool busy() const { return m_busy; }
    QString status() const { return m_status; }
    double progress() const { return m_progress; }
    bool error() const { return m_error; }
    QString root() const { return m_root; }
    void setRoot(const QString &r);

    Q_INVOKABLE void copy(const QVariantList &sources, const QString &destDir);
    Q_INVOKABLE void mkdir(const QString &parent, const QString &name);
    Q_INVOKABLE void remove(const QStringList &paths);
    Q_INVOKABLE void rename(const QString &path, const QString &newName);
    Q_INVOKABLE bool inside(const QString &path) const;

    /// A free path for `name` in `dir` (also used for files pulled over adb).
    static QString uniqueName(const QString &dir, const QString &name, const QStringList &taken = {});

signals:
    void changed();
    void finished(bool ok);       // lets the view reload

private:
    struct Job { QString src, dst; bool dir = false; qint64 size = 0; };
    void finish(bool ok, const QString &message);
    void measureNext();
    void runNext();
    void pollProgress();
    static QString fmt(qint64 bytes);

    QList<Job> m_jobs;
    QProcess *m_proc = nullptr, *m_du = nullptr;
    QTimer m_poll;
    QElapsedTimer m_clock;
    qint64 m_total = 0, m_done = 0, m_cur = 0;
    int m_count = 0, m_index = 0, m_measure = 0;
    QString m_root, m_status;
    double m_progress = -1;
    bool m_busy = false, m_error = false;
};
