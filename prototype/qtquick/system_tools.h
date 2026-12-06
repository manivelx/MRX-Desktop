#pragma once

#include "process_list.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QStandardPaths>
#include <QDir>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <QVariantList>

#include <csignal>
#include <sys/types.h>
#include <unistd.h>

// Small helpers behind the Processes panel and the OCR key. Every external
// program is started with fixed arguments; nothing the user types reaches a shell.
class SystemTools final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList processes READ processes NOTIFY processesChanged)
    // ram, zram, gpu (percent, -1 when unknown), cpuTemp and gpuTemp (degrees C, -1 when unknown).
    Q_PROPERTY(QVariantMap metrics READ metrics NOTIFY metricsChanged)
    Q_PROPERTY(QVariantList nearby READ nearby NOTIFY nearbyChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY nearbyChanged)
    // Quick-settings state: ssid, profile, warp, nightlight, caffeine and which tools exist.
    Q_PROPERTY(QVariantMap quick READ quick NOTIFY quickChanged)
    // state: current, available or unknown; behind: commits; checked: text.
    Q_PROPERTY(QVariantMap update READ update NOTIFY updateChanged)

public:
    using QObject::QObject;
    QVariantList processes() const { return processes_; }

    QVariantMap metrics() const { return metrics_; }
    QVariantMap quick() const { return quick_; }
    QVariantMap update() const { return update_; }

    Q_INVOKABLE void refreshMetrics() {
        QVariantMap next{{QStringLiteral("ram"), -1}, {QStringLiteral("zram"), -1},
                         {QStringLiteral("gpu"), metrics_.value(QStringLiteral("gpu"), -1)},
                         {QStringLiteral("cpuTemp"), -1}, {QStringLiteral("gpuTemp"),
                         metrics_.value(QStringLiteral("gpuTemp"), -1)}};
        QFile mem(QStringLiteral("/proc/meminfo"));
        if (mem.open(QIODevice::ReadOnly)) {
            qint64 total = 0, available = 0;
            for (const QByteArray &line : mem.readAll().split('\n')) {
                const QList<QByteArray> parts = line.simplified().split(' ');
                if (parts.size() < 2)
                    continue;
                if (parts.at(0) == "MemTotal:")
                    total = parts.at(1).toLongLong();
                else if (parts.at(0) == "MemAvailable:")
                    available = parts.at(1).toLongLong();
            }
            if (total > 0)
                next.insert(QStringLiteral("ram"), int(100.0 * double(total - available) / double(total)));
        }
        // zram: mm_stat is "orig_data_size compr_data_size mem_used_total ..."; disksize is the capacity.
        QFile stat(QStringLiteral("/sys/block/zram0/mm_stat"));
        QFile size(QStringLiteral("/sys/block/zram0/disksize"));
        if (stat.open(QIODevice::ReadOnly) && size.open(QIODevice::ReadOnly)) {
            const qint64 used = stat.readAll().simplified().split(' ').value(0).toLongLong();
            const qint64 capacity = size.readAll().trimmed().toLongLong();
            if (capacity > 0)
                next.insert(QStringLiteral("zram"), int(qMin<qint64>(100, 100 * used / capacity)));
        }
        // CPU temperature: the first hwmon sensor named like a CPU driver.
        const QDir hwmon(QStringLiteral("/sys/class/hwmon"));
        for (const QString &entry : hwmon.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
            QFile name(hwmon.filePath(entry + QStringLiteral("/name")));
            if (!name.open(QIODevice::ReadOnly))
                continue;
            const QByteArray driver = name.readAll().trimmed();
            if (driver != "k10temp" && driver != "coretemp" && driver != "zenpower")
                continue;
            QFile temp(hwmon.filePath(entry + QStringLiteral("/temp1_input")));
            if (temp.open(QIODevice::ReadOnly)) {
                next.insert(QStringLiteral("cpuTemp"), int(temp.readAll().trimmed().toLongLong() / 1000));
                break;
            }
        }
        metrics_ = next;
        emit metricsChanged();
        if (!gpuProbe_ && !QStandardPaths::findExecutable(QStringLiteral("nvidia-smi")).isEmpty()) {
            gpuProbe_ = new QProcess(this);
            connect(gpuProbe_, &QProcess::finished, this, [this] {
                const QList<QByteArray> fields = gpuProbe_->readAllStandardOutput().trimmed().split(',');
                bool a = false, b = false;
                const int load = fields.value(0).trimmed().toInt(&a);
                const int heat = fields.value(1).trimmed().toInt(&b);
                if (a)
                    metrics_.insert(QStringLiteral("gpu"), load);
                if (b)
                    metrics_.insert(QStringLiteral("gpuTemp"), heat);
                gpuProbe_->deleteLater();
                gpuProbe_ = nullptr;
                emit metricsChanged();
            });
            gpuProbe_->start(QStringLiteral("nvidia-smi"),
                             {QStringLiteral("--query-gpu=utilization.gpu,temperature.gpu"),
                              QStringLiteral("--format=csv,noheader,nounits")});
        }
    }

    QVariantList nearby() const { return nearby_; }
    bool scanning() const { return scanning_; }

    // Look for networks or Bluetooth devices; results appear in `nearby`.
    Q_INVOKABLE void scan(const QString &kind) {
        // A newer scan (for example after switching tabs) makes older results stale.
        const int generation = ++scanGeneration_;
        scanning_ = true;
        nearby_.clear();
        emit nearbyChanged();
        const auto finish = [this, generation] {
            if (generation != scanGeneration_)
                return;
            scanning_ = false;
            emit nearbyChanged();
        };
        if (kind == QLatin1String("wifi")) {
            if (QStandardPaths::findExecutable(QStringLiteral("nmcli")).isEmpty()) { finish(); return; }
            capture(QStringLiteral("nmcli"), {QStringLiteral("-t"), QStringLiteral("-f"),
                    QStringLiteral("IN-USE,SIGNAL,SSID"), QStringLiteral("dev"), QStringLiteral("wifi"),
                    QStringLiteral("list"), QStringLiteral("--rescan"), QStringLiteral("yes")},
                    [this, finish, generation](const QString &out) {
                if (generation != scanGeneration_) return;
                QSet<QString> seen;
                for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    // IN-USE:SIGNAL:SSID — the SSID is last and may itself contain colons.
                    const QStringList parts = line.split(QLatin1Char(':'));
                    if (parts.size() < 3) continue;
                    const QString name = parts.mid(2).join(QLatin1Char(':'));
                    if (name.isEmpty() || seen.contains(name)) continue;
                    seen.insert(name);
                    nearby_.append(QVariantMap{{QStringLiteral("name"), name},
                                               {QStringLiteral("strength"), parts.at(1).toInt()},
                                               {QStringLiteral("connected"), parts.at(0) == QLatin1String("*")}});
                }
                finish();
            });
        } else {
            if (QStandardPaths::findExecutable(QStringLiteral("bluetoothctl")).isEmpty()) { finish(); return; }
            // A short discovery pass, then everything the controller knows about.
            capture(QStringLiteral("bluetoothctl"), {QStringLiteral("--timeout"), QStringLiteral("4"),
                    QStringLiteral("scan"), QStringLiteral("on")}, [this, finish, generation](const QString &) {
                if (generation != scanGeneration_) return;
                capture(QStringLiteral("bluetoothctl"), {QStringLiteral("devices")},
                        [this, finish, generation](const QString &out) {
                    if (generation != scanGeneration_) return;
                    for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                        const QStringList parts = line.split(QLatin1Char(' '));
                        if (parts.size() < 3 || parts.at(0) != QLatin1String("Device")) continue;
                        nearby_.append(QVariantMap{{QStringLiteral("name"), parts.mid(2).join(QLatin1Char(' '))},
                                                   {QStringLiteral("strength"), -1},
                                                   {QStringLiteral("connected"), false}});
                    }
                    finish();
                });
            });
        }
    }

    Q_INVOKABLE void refreshQuick() {
        const auto has = [](const char *program) {
            return !QStandardPaths::findExecutable(QString::fromLatin1(program)).isEmpty();
        };
        quick_.insert(QStringLiteral("hasWarp"), has("warp-cli"));
        quick_.insert(QStringLiteral("hasProfiles"), has("powerprofilesctl"));
        quick_.insert(QStringLiteral("hasNightLight"), !nightTool().isEmpty());
        quick_.insert(QStringLiteral("nightlight"), nightOn_);
        quick_.insert(QStringLiteral("caffeine"), caffeineOn_);
        emit quickChanged();
        capture(QStringLiteral("nmcli"), {QStringLiteral("-t"), QStringLiteral("-f"),
                QStringLiteral("active,ssid"), QStringLiteral("dev"), QStringLiteral("wifi")},
                [this](const QString &out) {
            QString name;
            for (const QString &line : out.split(QLatin1Char('\n')))
                if (line.startsWith(QStringLiteral("yes:")))
                    name = line.mid(4);
            setQuick(QStringLiteral("ssid"), name);
        });
        if (has("powerprofilesctl"))
            capture(QStringLiteral("powerprofilesctl"), {QStringLiteral("get")},
                    [this](const QString &out) { setQuick(QStringLiteral("profile"), out.trimmed()); });
        if (has("warp-cli"))
            capture(QStringLiteral("warp-cli"), {QStringLiteral("status")}, [this](const QString &out) {
                setQuick(QStringLiteral("warp"),
                         out.contains(QStringLiteral("Connected")) &&
                                 !out.contains(QStringLiteral("Disconnected"))
                             ? QStringLiteral("on") : QStringLiteral("off"));
            });
        refreshUpdateInfo();
    }

    Q_INVOKABLE void cycleProfile() {
        const QString now = quick_.value(QStringLiteral("profile")).toString();
        const QString next = now == QLatin1String("balanced") ? QStringLiteral("performance")
                           : now == QLatin1String("performance") ? QStringLiteral("power-saver")
                                                                 : QStringLiteral("balanced");
        QProcess::startDetached(QStringLiteral("powerprofilesctl"), {QStringLiteral("set"), next});
        setQuick(QStringLiteral("profile"), next);
    }
    Q_INVOKABLE void toggleWarp() {
        const bool on = quick_.value(QStringLiteral("warp")).toString() == QLatin1String("on");
        QProcess::startDetached(QStringLiteral("warp-cli"),
                                {on ? QStringLiteral("disconnect") : QStringLiteral("connect")});
        setQuick(QStringLiteral("warp"), on ? QStringLiteral("off") : QStringLiteral("on"));
    }
    Q_INVOKABLE void toggleNightLight() {
        const QString tool = nightTool();
        if (tool.isEmpty())
            return;
        nightOn_ = !nightOn_;
        if (nightOn_)
            QProcess::startDetached(tool, {QStringLiteral("-P"), QStringLiteral("-O"), QStringLiteral("3500")});
        else
            QProcess::startDetached(tool, {QStringLiteral("-x")});
        setQuick(QStringLiteral("nightlight"), nightOn_);
    }
    // Keeps the screen awake: no blanking, no power saving, until switched off.
    Q_INVOKABLE void toggleCaffeine() {
        caffeineOn_ = !caffeineOn_;
        if (caffeineOn_)
            QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("s"), QStringLiteral("off"), QStringLiteral("-dpms")});
        else
            QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("s"), QStringLiteral("on"), QStringLiteral("+dpms")});
        setQuick(QStringLiteral("caffeine"), caffeineOn_);
    }

    // The updater (`mrx-update`) writes its findings to a small JSON file.
    Q_INVOKABLE void refreshUpdateInfo() {
        QString stateHome = qEnvironmentVariable("XDG_STATE_HOME");
        if (stateHome.isEmpty())
            stateHome = QDir::homePath() + QStringLiteral("/.local/state");
        const QString path = stateHome + QStringLiteral("/mrx/update.json");
        QFile file(path);
        QVariantMap info{{QStringLiteral("state"), QStringLiteral("unknown")},
                         {QStringLiteral("behind"), 0}, {QStringLiteral("checked"), QString()}};
        if (file.open(QIODevice::ReadOnly)) {
            const QJsonObject root = QJsonDocument::fromJson(file.read(64 * 1024)).object();
            const QString state = root.value(QStringLiteral("state")).toString();
            if (state == QLatin1String("current") || state == QLatin1String("available"))
                info.insert(QStringLiteral("state"), state);
            info.insert(QStringLiteral("behind"), root.value(QStringLiteral("behind")).toInt());
            info.insert(QStringLiteral("checked"), root.value(QStringLiteral("checked")).toString());
        }
        update_ = info;
        emit updateChanged();
    }
    Q_INVOKABLE void checkUpdates() {
        QProcess::startDetached(QStringLiteral("mrx-update"), {QStringLiteral("check")});
        QTimer::singleShot(8000, this, &SystemTools::refreshUpdateInfo);
    }
    // Applying shows its progress, so it runs in a terminal window.
    Q_INVOKABLE void applyUpdate() {
        for (const char *terminal : {"alacritty", "kitty", "xterm"})
            if (!QStandardPaths::findExecutable(QString::fromLatin1(terminal)).isEmpty()) {
                QProcess::startDetached(QString::fromLatin1(terminal),
                                        {QStringLiteral("-e"), QStringLiteral("mrx-update"), QStringLiteral("apply")});
                return;
            }
    }

    Q_INVOKABLE void refreshProcesses() {
        if (running_)
            return;
        running_ = new QProcess(this);
        connect(running_, &QProcess::finished, this, [this] {
            processes_ = parseProcessList(running_->readAllStandardOutput());
            running_->deleteLater();
            running_ = nullptr;
            emit processesChanged();
        });
        running_->start(QStringLiteral("ps"),
                        {QStringLiteral("-u"), QString::number(getuid()), QStringLiteral("-o"),
                         QStringLiteral("pid=,pcpu=,pmem=,comm="), QStringLiteral("--sort=-pcpu")});
    }

    // Politely ask one of the user's own processes to stop.
    Q_INVOKABLE void terminate(int pid) {
        if (pid > 1 && pid != getpid())
            ::kill(static_cast<pid_t>(pid), SIGTERM);
        QTimer::singleShot(400, this, &SystemTools::refreshProcesses);
    }

    // Drag a region, read its text with tesseract and put it on the clipboard.
    Q_INVOKABLE void runOcr() {
        static const char script[] =
            "f=$(mktemp --suffix=.png) || exit 1\n"
            "maim -s \"$f\" || { rm -f \"$f\"; exit 0; }\n"
            "text=$(tesseract \"$f\" - 2>/dev/null)\n"
            "rm -f \"$f\"\n"
            "if [ -n \"$text\" ]; then\n"
            "  printf %s \"$text\" | xclip -selection clipboard\n"
            "  notify-send 'Text copied' \"$(printf %s \"$text\" | head -c 120)\"\n"
            "else\n"
            "  notify-send 'No text found'\n"
            "fi\n";
        QProcess::startDetached(QStringLiteral("sh"), {QStringLiteral("-c"), QString::fromLatin1(script)});
    }

signals:
    void processesChanged();
    void metricsChanged();
    void nearbyChanged();
    void quickChanged();
    void updateChanged();

private:
    static QString nightTool() {
        for (const char *name : {"redshift", "gammastep"}) {
            const QString found = QStandardPaths::findExecutable(QString::fromLatin1(name));
            if (!found.isEmpty())
                return found;
        }
        return {};
    }
    void setQuick(const QString &key, const QVariant &value) {
        if (quick_.value(key) == value)
            return;
        quick_.insert(key, value);
        emit quickChanged();
    }
    // Run a program with fixed arguments and hand its output to `done`.
    template <typename Done> void capture(const QString &program, const QStringList &args, Done done) {
        if (QStandardPaths::findExecutable(program).isEmpty())
            return;
        auto *process = new QProcess(this);
        connect(process, &QProcess::finished, this, [process, done] {
            done(QString::fromUtf8(process->readAllStandardOutput()));
            process->deleteLater();
        });
        process->start(program, args);
    }

    QVariantMap metrics_{{QStringLiteral("ram"), -1}, {QStringLiteral("zram"), -1}, {QStringLiteral("gpu"), -1},
                         {QStringLiteral("cpuTemp"), -1}, {QStringLiteral("gpuTemp"), -1}};
    QVariantMap quick_;
    QVariantList nearby_;
    bool scanning_ = false;
    int scanGeneration_ = 0;
    QVariantMap update_{{QStringLiteral("state"), QStringLiteral("unknown")}, {QStringLiteral("behind"), 0}};
    QProcess *gpuProbe_ = nullptr;
    bool nightOn_ = false;
    bool caffeineOn_ = false;
    QVariantList processes_;
    QProcess *running_ = nullptr;
};
