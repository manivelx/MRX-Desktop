#pragma once

#include <QDir>
#include <QFile>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QStandardPaths>
#include <QVariantList>

// Live audio levels for the player cards, read from cava. cava runs only while a
// card that is on screen asks for it (listen), so an idle desktop reads no audio.
// `values` holds `bars` numbers from 0 to 1, `level` one smoothed loudness. Without
// cava installed both stay at zero and the cards rest.
class AudioLevels final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList values READ values NOTIFY valuesChanged)
    Q_PROPERTY(qreal level READ level NOTIFY valuesChanged)
public:
    static constexpr int bars = 18;

    explicit AudioLevels(QObject *parent = nullptr) : QObject(parent), values_(zeros()) {}
    ~AudioLevels() override { stop(); }

    QVariantList values() const { return values_; }
    qreal level() const { return level_; }
    bool running() const { return cava_ != nullptr; }

    Q_INVOKABLE void listen(QObject *who, bool on) {
        if (!who)
            return;
        if (on && !listeners_.contains(who)) {
            listeners_.insert(who);
            connect(who, &QObject::destroyed, this, &AudioLevels::forget);
            if (listeners_.size() == 1)
                start();
        } else if (!on && listeners_.contains(who)) {
            disconnect(who, &QObject::destroyed, this, &AudioLevels::forget);
            forget(who);
        }
    }

    // One line of cava's ascii output ("12;0;100;...") as values from 0 to 1.
    static QVariantList parseFrame(const QByteArray &line) {
        QVariantList out = zeros();
        int n = 0;
        for (const QByteArray &part : line.trimmed().split(';')) {
            if (part.isEmpty() || n >= bars)
                continue;
            out[n++] = qBound(0, part.toInt(), 100) / 100.0;
        }
        return out;
    }

signals:
    void valuesChanged();

private:
    static QVariantList zeros() {
        QVariantList z;
        z.reserve(bars);
        for (int i = 0; i < bars; ++i)
            z.append(0.0);
        return z;
    }
    void forget(QObject *who) {
        if (listeners_.remove(who) && listeners_.isEmpty())
            stop();
    }
    void start() {
        const QString program = QStandardPaths::findExecutable(QStringLiteral("cava"));
        if (program.isEmpty())
            return;
        QString dir = qEnvironmentVariable("XDG_RUNTIME_DIR");
        if (dir.isEmpty())
            dir = QDir::tempPath();
        QFile conf(dir + QStringLiteral("/mrx-cava.conf"));
        if (!conf.open(QIODevice::WriteOnly | QIODevice::Truncate))
            return;
        conf.write("[general]\nbars = " + QByteArray::number(bars) +
                   "\nframerate = 25\nautosens = 1\n\n"
                   "[output]\nmethod = raw\nraw_target = /dev/stdout\ndata_format = ascii\n"
                   "ascii_max_range = 100\nchannels = mono\n\n"
                   "[smoothing]\nnoise_reduction = 77\n");
        conf.close();
        cava_ = new QProcess(this);
        cava_->setStandardErrorFile(QProcess::nullDevice());
        connect(cava_, &QProcess::readyReadStandardOutput, this, [this] { read(); });
        connect(cava_, &QProcess::finished, this, [this] { rest(); });
        cava_->start(program, {QStringLiteral("-p"), conf.fileName()});
    }
    void stop() {
        if (cava_) {
            QProcess *old = cava_;
            cava_ = nullptr;
            old->disconnect(this);
            old->kill();
            old->waitForFinished(200);
            old->deleteLater();
        }
        rest();
    }
    // Only the newest complete frame matters; older ones are dropped.
    void read() {
        QByteArray last;
        while (cava_ && cava_->canReadLine())
            last = cava_->readLine();
        if (last.isEmpty())
            return;
        const QVariantList next = parseFrame(last);
        double peak = 0;
        for (const QVariant &v : next)
            peak = qMax(peak, v.toDouble());
        double level = level_ * 0.5 + qMin(1.0, peak * 1.4) * 0.5;
        if (level < 0.01)
            level = 0;
        if (next == values_ && qFuzzyCompare(1.0 + level, 1.0 + level_))
            return;
        values_ = next;
        level_ = level;
        emit valuesChanged();
    }
    void rest() {
        if (level_ == 0 && values_ == zeros())
            return;
        values_ = zeros();
        level_ = 0;
        emit valuesChanged();
    }

    QSet<QObject *> listeners_;
    QProcess *cava_ = nullptr;
    QVariantList values_;
    double level_ = 0;
};
