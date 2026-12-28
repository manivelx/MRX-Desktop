#pragma once

#include "audio_levels.h"
#include "bt_battery.h"
#include "mpris_client.h"
#include "process_table.h"

#include "process_list.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QStandardPaths>
#include <QDir>
#include <QFileInfo>
#include <QPointer>
#include <QProcess>
#include <QSaveFile>
#include "window_icons.h"
#include <QDateTime>
#include <QFileSystemWatcher>
#include <QUrl>
#include <QRegularExpression>
#include <QStorageInfo>
#include <QSysInfo>
#include <QSet>
#include <QElapsedTimer>
#include <QDBusConnection>
#include <QTimer>

#include <memory>
#include <QVariantList>

#include <csignal>
#include <sys/types.h>
#include <unistd.h>

// Small helpers behind the Processes panel and the OCR key. Every external
// program is started with fixed arguments; nothing the user types reaches a shell.
class SystemTools final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList processes READ processes NOTIFY processesChanged)
    Q_PROPERTY(QVariantMap processTable READ processTable NOTIFY processTableChanged)
    // ram, zram, gpu (percent, -1 when unknown), cpuTemp and gpuTemp (degrees C, -1 when unknown).
    Q_PROPERTY(QVariantMap metrics READ metrics NOTIFY metricsChanged)
    Q_PROPERTY(QVariantList wifiNearby READ wifiNearby NOTIFY nearbyChanged)
    Q_PROPERTY(QVariantList bluetoothNearby READ bluetoothNearby NOTIFY nearbyChanged)
    Q_PROPERTY(bool wifiScanning READ wifiScanning NOTIFY nearbyChanged)
    Q_PROPERTY(QString bluetoothConnected READ bluetoothConnected NOTIFY linksChanged)
    // Connected Bluetooth devices: [{name, address, battery}] (battery -1 when unknown).
    Q_PROPERTY(QObject *mpris READ mpris CONSTANT)
    Q_PROPERTY(QObject *audio READ audio CONSTANT)
    Q_PROPERTY(QVariantList bluetoothDevices READ bluetoothDevices NOTIFY linksChanged)
    Q_PROPERTY(bool bluetoothScanning READ bluetoothScanning NOTIFY nearbyChanged)
    // What the last connect attempt is doing: kind ("wifi"/"bluetooth"), name and
    // state ("", "connecting", "connected", "failed", "password").
    Q_PROPERTY(QVariantMap connection READ connection NOTIFY connectionChanged)
    // Quick-settings state: ssid, profile, warp, nightlight, caffeine and which tools exist.
    Q_PROPERTY(QVariantMap quick READ quick NOTIFY quickChanged)
    Q_PROPERTY(QVariantMap machine READ machine NOTIFY machineChanged)
    Q_PROPERTY(QVariantList backups READ backups NOTIFY backupsChanged)
    Q_PROPERTY(QVariantList outputs READ outputs NOTIFY outputsChanged)
    // state: current, available or unknown; behind: commits; checked: text.
    Q_PROPERTY(QVariantMap update READ update NOTIFY updateChanged)
    // Weather from wttr.in (place picked by IP): ok, text, temp, humidity, wind, place.
    Q_PROPERTY(QVariantMap weather READ weather NOTIFY weatherChanged)

public:
    explicit SystemTools(QObject *parent = nullptr) : QObject(parent) { watchLinks(); }
    QVariantList processes() const { return processes_; }
    QVariantMap processTable() const { return processTable_; }

    QVariantMap metrics() const { return metrics_; }
    QVariantMap quick() const { return quick_; }
    QVariantMap machine() const { return machine_; }
    QVariantList outputs() const { return outputs_; }
    QVariantMap update() const { return update_; }
    QVariantMap weather() const { return weather_; }

    // `gpu` false skips nvidia-smi; the last GPU readings are kept.
    Q_INVOKABLE void refreshMetrics(bool gpu = true) {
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
        const QStorageInfo rootDisk = QStorageInfo::root();
        if (rootDisk.isValid() && rootDisk.bytesTotal() > 0)
        {
            next.insert(QStringLiteral("disk"), int(100.0 * double(rootDisk.bytesTotal() - rootDisk.bytesAvailable()) / double(rootDisk.bytesTotal())));
            next.insert(QStringLiteral("diskFreeGb"), int(rootDisk.bytesAvailable() / 1000000000LL));
            next.insert(QStringLiteral("diskTotalGb"), int(rootDisk.bytesTotal() / 1000000000LL));
        }
        metrics_ = next;
        emit metricsChanged();
        if (!gpu)
            return;
        // One probe at a time. A hung nvidia-smi is killed after 5 s; one that cannot be
        // killed keeps its place, so a second never piles up behind it.
        captureOnce(QStringLiteral("gpu"), QStringLiteral("nvidia-smi"),
                    {QStringLiteral("--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total"),
                     QStringLiteral("--format=csv,noheader,nounits")},
                    [this](const QString &out) {
            const QStringList fields = out.trimmed().split(QLatin1Char(','));
            bool a = false, b = false;
            const int load = fields.value(0).trimmed().toInt(&a);
            const int heat = fields.value(1).trimmed().toInt(&b);
            if (!a && !b)
                return;
            if (a)
                metrics_.insert(QStringLiteral("gpu"), load);
            if (b)
                metrics_.insert(QStringLiteral("gpuTemp"), heat);
            bool c = false, d = false;
            const int vramUsed = fields.value(2).trimmed().toInt(&c);
            const int vramTotal = fields.value(3).trimmed().toInt(&d);
            if (c && d && vramTotal > 0) {
                metrics_.insert(QStringLiteral("vram"), qBound(0, 100 * vramUsed / vramTotal, 100));
                metrics_.insert(QStringLiteral("vramUsedMb"), vramUsed);
                metrics_.insert(QStringLiteral("vramTotalMb"), vramTotal);
            }
            emit metricsChanged();
        }, 5000);
    }

    QVariantList wifiNearby() const { return wifiNearby_; }
    QVariantList bluetoothNearby() const { return btNearby_; }
    QString bluetoothConnected() const { return btConnectedName_; }
    QObject *mpris() { return &mpris_; }
    QObject *audio() { return &audio_; }
    QVariantList bluetoothDevices() const { return btDevices_; }

    // Cheap check of what is connected right now (Bluetooth devices and the Wi-Fi
    // network). The panels call it often so a link made elsewhere shows up at once.
    // The newest screenshots in ~/Pictures/Screenshots, as file URLs.
    static QString screenshotDir() { return QDir::homePath() + QStringLiteral("/Pictures/Screenshots"); }
    // The Essential page lists the folder live: it is watched from the first listing on.
    void watchScreenshots() {
        if (shotWatcher_)
            return;
        QDir().mkpath(screenshotDir());
        shotWatcher_ = new QFileSystemWatcher(this);
        shotWatcher_->addPath(screenshotDir());
        // Files appear a moment before they are complete; wait for the burst to end.
        auto *settle = new QTimer(this);
        settle->setSingleShot(true);
        settle->setInterval(300);
        connect(settle, &QTimer::timeout, this, &SystemTools::screenshotsChanged);
        connect(shotWatcher_, &QFileSystemWatcher::directoryChanged, settle, qOverload<>(&QTimer::start));
    }
    // Only files inside the screenshots folder can be touched from the UI.
    static QString shotPath(const QString &url) {
        const QString path = QUrl(url).toLocalFile();
        const QFileInfo info(path);
        const QString dir = QFileInfo(screenshotDir()).canonicalFilePath();
        return (!dir.isEmpty() && info.exists() && info.canonicalPath() == dir) ? info.canonicalFilePath() : QString();
    }
    Q_INVOKABLE bool deleteScreenshot(const QString &url) {
        const QString path = shotPath(url);
        const bool ok = !path.isEmpty() && QFile::remove(path);
        return ok;
    }
    // Opens a screenshot in an image viewer that is installed. xdg-open alone asks "which
    // application?" when no default is set, so it is only the last resort.
    Q_INVOKABLE void openScreenshot(const QString &url) {
        const QString path = QUrl(url).toLocalFile();
        if (path.isEmpty() || !QFileInfo::exists(path))
            return;
        for (const char *viewer : {"imv", "feh", "nsxiv", "sxiv", "eog", "loupe", "gwenview", "ristretto", "gpicview", "mirage"}) {
            const QString found = QStandardPaths::findExecutable(QString::fromLatin1(viewer));
            if (found.isEmpty())
                continue;
            QProcess::startDetached(found, {path});
            return;
        }
        QProcess::startDetached(QStringLiteral("xdg-open"), {path});
    }
    Q_INVOKABLE void copyScreenshot(const QString &url) {
        const QString path = shotPath(url);
        if (path.isEmpty())
            return;
        QProcess::startDetached(QStringLiteral("sh"),
                                {QStringLiteral("-c"),
                                 QStringLiteral("command -v xclip >/dev/null && xclip -selection clipboard -t image/png -i \"$1\" "
                                                "|| notify-send -a MRX 'Copy needs xclip' 'sudo pacman -S xclip' 2>/dev/null"),
                                 QStringLiteral("sh"), path});
    }
    // Pictures for the wallpaper carousel: the two built-in ones, then every image in the
    // MRX wallpaper folders (installed by install.sh) and ~/Pictures/Wallpapers.
    Q_INVOKABLE QVariantList wallpapers(const QString &current = QString()) {
        QVariantList out;
        auto add = [&out](const QString &name, const QString &value, const QString &preview) {
            out.append(QVariantMap{{QStringLiteral("name"), name}, {QStringLiteral("value"), value},
                                   {QStringLiteral("preview"), preview}});
        };
        add(QStringLiteral("Manga Dark"), QStringLiteral("manga-dark"), QStringLiteral("qrc:/mrx/wallpapers/manga-dark.png"));
        add(QStringLiteral("Manga Light"), QStringLiteral("manga-light"), QStringLiteral("qrc:/mrx/wallpapers/manga-light.png"));
        const QString data = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
        const QStringList dirs{data + QStringLiteral("/mrx/wallpapers"), QStringLiteral("/usr/share/mrx/wallpapers"),
                               QStringLiteral("/usr/local/share/mrx/wallpapers"),
                               QDir::homePath() + QStringLiteral("/Pictures/Wallpapers")};
        QSet<QString> seen;
        for (const QString &dir : dirs) {
            const QFileInfoList files = QDir(dir).entryInfoList({QStringLiteral("*.jpg"), QStringLiteral("*.jpeg"),
                                                                 QStringLiteral("*.png"), QStringLiteral("*.webp")},
                                                                QDir::Files | QDir::Readable, QDir::Name);
            for (const QFileInfo &file : files) {
                const QString path = file.canonicalFilePath();
                // The installer's copy and the one in ~/Pictures are the same picture: show one,
                // keeping the path that is in use.
                const QString key = file.fileName() + QLatin1Char('/') + QString::number(file.size());
                if (path.size() > 4000)
                    continue;
                if (seen.contains(key)) {
                    if (path == current)
                        for (QVariant &entry : out) {
                            QVariantMap map = entry.toMap();
                            const QFileInfo other(map.value(QStringLiteral("value")).toString());
                            if (other.fileName() == file.fileName() && other.size() == file.size()) {
                                map[QStringLiteral("value")] = path;
                                entry = map;
                            }
                        }
                    continue;
                }
                seen.insert(key);
                QString title = file.completeBaseName();
                title.replace(QLatin1Char('-'), QLatin1Char(' ')).replace(QLatin1Char('_'), QLatin1Char(' '));
                if (!title.isEmpty())
                    title[0] = title[0].toUpper();
                add(title, path, QUrl::fromLocalFile(path).toString());
            }
        }
        return out;
    }

    Q_INVOKABLE QVariantList screenshots(int limit = 30) {
        watchScreenshots();
        const QDir dir(screenshotDir());
        QVariantList out;
        const QFileInfoList files = dir.entryInfoList({QStringLiteral("*.png"), QStringLiteral("*.jpg")},
                                                      QDir::Files, QDir::Time);
        for (const QFileInfo &file : files) {
            if (out.size() >= limit)
                break;
            out.append(QVariantMap{{QStringLiteral("url"), QUrl::fromLocalFile(file.absoluteFilePath()).toString()},
                                   {QStringLiteral("name"), file.fileName()},
                                   {QStringLiteral("modified"), file.lastModified().toSecsSinceEpoch()}});
        }
        return out;
    }

    Q_INVOKABLE void refreshLinks() {
        captureOnce(QStringLiteral("links-bt"), QStringLiteral("bluetoothctl"), {QStringLiteral("devices"), QStringLiteral("Connected")},
                [this](const QString &out) {
            QStringList names, addresses;
            for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const QStringList parts = line.split(QLatin1Char(' '));
                if (parts.size() < 3 || parts.at(0) != QLatin1String("Device")) continue;
                addresses << parts.at(1).toUpper();
                names << parts.mid(2).join(QLatin1Char(' '));
            }
            const QString joined = names.join(QStringLiteral(", "));
            bool nearbyTouched = false;
            for (int i = 0; i < btNearby_.size(); ++i) {
                QVariantMap device = btNearby_.at(i).toMap();
                const bool now = addresses.contains(device.value(QStringLiteral("address")).toString().toUpper());
                if (device.value(QStringLiteral("connected")).toBool() != now) {
                    device.insert(QStringLiteral("connected"), now);
                    btNearby_[i] = device;
                    nearbyTouched = true;
                }
            }
            btConnectedAddresses_ = addresses;
            if (joined != btConnectedName_) { btConnectedName_ = joined; emit linksChanged(); }
            if (nearbyTouched) emit nearbyChanged();
            // Battery of each connected device (AirPods, headsets...) when it reports one.
            const bool due = btBatteryPoll_.due(addresses, btBatteryClock_.elapsed());
            if (addresses.isEmpty()) {
                ++btBatteryGeneration_;
                if (!btDevices_.isEmpty()) { btDevices_.clear(); emit linksChanged(); }
                return;
            }
            if (!due)
                return;
            const int generation = ++btBatteryGeneration_; // drops answers from older rounds
            const auto round = std::make_shared<BatteryRound>(addresses, names);
            for (int i = 0; i < addresses.size(); ++i) {
                capture(QStringLiteral("bluetoothctl"), {QStringLiteral("info"), addresses.at(i)},
                        [this, round, i, generation](const QString &info) {
                    if (!round->answer(i, info) || generation != btBatteryGeneration_)
                        return;
                    const QVariantList devices = round->devices();
                    if (devices != btDevices_) {
                        btDevices_ = devices;
                        emit linksChanged();
                    }
                });
            }
        });
        captureOnce(QStringLiteral("links-nm"), QStringLiteral("nmcli"), {QStringLiteral("-t"), QStringLiteral("-f"),
                QStringLiteral("active,ssid"), QStringLiteral("dev"), QStringLiteral("wifi"),
                QStringLiteral("list"), QStringLiteral("--rescan"), QStringLiteral("no")},
                [this](const QString &out) {
            QString name;
            for (const QString &line : out.split(QLatin1Char('\n')))
                if (line.startsWith(QStringLiteral("yes:")))
                    name = line.mid(4);
            if (quick_.value(QStringLiteral("ssid")).toString() != name)
                setQuick(QStringLiteral("ssid"), name);
        });
    }
    bool wifiScanning() const { return wifiScanning_; }
    bool bluetoothScanning() const { return btScanning_; }
    QVariantMap connection() const { return connection_; }

    // Look for networks or Bluetooth devices; results appear in `nearby`.
    // `quiet`: opening a page must not start discovery while a device is connected -
    // an inquiry makes connected audio stutter. The Rescan button still does.
    Q_INVOKABLE void scan(const QString &kind, bool quiet = false) {
        const bool wifi = kind == QLatin1String("wifi");
        // A newer scan of the same kind makes older results stale; the two kinds
        // keep separate lists so one page never shows the other's devices.
        const int generation = wifi ? ++wifiGeneration_ : ++btGeneration_;
        // (list reference removed: unused)
        bool &scanning = wifi ? wifiScanning_ : btScanning_;
        const auto stale = [this, wifi, generation] {
            return generation != (wifi ? wifiGeneration_ : btGeneration_);
        };
        scanning = true;
        emit nearbyChanged();
        const auto finish = [this, wifi, stale] {
            if (stale())
                return;
            (wifi ? wifiScanning_ : btScanning_) = false;
            emit nearbyChanged();
        };
        if (wifi) {
            if (QStandardPaths::findExecutable(QStringLiteral("nmcli")).isEmpty()) { finish(); return; }
            // The cached list first, so the page is not empty while the radio rescans.
            const auto parse = [this, stale](const QString &out) {
                if (stale()) return;
                QVariantList fresh;
                QSet<QString> seen;
                for (const QString &raw : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    // IN-USE:SIGNAL:SECURITY:SSID, with ':' inside values escaped as '\:'.
                    QString line = raw;
                    line.replace(QStringLiteral("\\:"), QStringLiteral("\x01"));
                    const QStringList parts = line.split(QLatin1Char(':'));
                    if (parts.size() < 4) continue;
                    const QString name = parts.mid(3).join(QLatin1Char(':')).replace(QLatin1Char('\x01'), QLatin1Char(':'));
                    if (name.isEmpty() || seen.contains(name)) continue;
                    seen.insert(name);
                    fresh.append(QVariantMap{{QStringLiteral("name"), name},
                                             {QStringLiteral("strength"), parts.at(1).toInt()},
                                             {QStringLiteral("secured"), !parts.at(2).isEmpty() && parts.at(2) != QLatin1String("--")},
                                             {QStringLiteral("connected"), parts.at(0) == QLatin1String("*")}});
                }
                wifiNearby_ = fresh;
                emit nearbyChanged();
            };
            const QStringList columns{QStringLiteral("-t"), QStringLiteral("-f"),
                    QStringLiteral("IN-USE,SIGNAL,SECURITY,SSID"), QStringLiteral("dev"), QStringLiteral("wifi"),
                    QStringLiteral("list"), QStringLiteral("--rescan")};
            capture(QStringLiteral("nmcli"), columns + QStringList{QStringLiteral("no")}, parse);
            capture(QStringLiteral("nmcli"), columns + QStringList{QStringLiteral("yes")},
                    [parse, finish](const QString &out) { parse(out); finish(); });
        } else {
            if (QStandardPaths::findExecutable(QStringLiteral("bluetoothctl")).isEmpty()) { finish(); return; }
            // Known devices at once (with the connected ones marked), then a discovery pass.
            refreshLinks();
            capture(QStringLiteral("bluetoothctl"), {QStringLiteral("devices")}, [this, stale](const QString &out) {
                if (stale() || !btNearby_.isEmpty()) return;
                for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    const QStringList parts = line.split(QLatin1Char(' '));
                    if (parts.size() < 3 || parts.at(0) != QLatin1String("Device")) continue;
                    btNearby_.append(QVariantMap{{QStringLiteral("name"), parts.mid(2).join(QLatin1Char(' '))},
                                                 {QStringLiteral("address"), parts.at(1)},
                                                 {QStringLiteral("strength"), -1},
                                                 {QStringLiteral("connected"), btConnectedAddresses_.contains(parts.at(1).toUpper())}});
                }
                emit nearbyChanged();
            });
            const bool discover = !quiet || btConnectedAddresses_.isEmpty();
            auto *inquiry = new QProcess(this);
            btInquiry_ = inquiry;
            connect(inquiry, &QProcess::finished, this, [this, inquiry, finish, stale] {
                inquiry->deleteLater();
                if (stale()) return;
                capture(QStringLiteral("bluetoothctl"), {QStringLiteral("devices")},
                        [this, finish, stale](const QString &out) {
                    if (stale()) return;
                    btNearby_.clear();
                    for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                        const QStringList parts = line.split(QLatin1Char(' '));
                        if (parts.size() < 3 || parts.at(0) != QLatin1String("Device")) continue;
                        btNearby_.append(QVariantMap{{QStringLiteral("name"), parts.mid(2).join(QLatin1Char(' '))},
                                                     {QStringLiteral("address"), parts.at(1)},
                                                     {QStringLiteral("strength"), -1},
                                                     {QStringLiteral("connected"), false}});
                    }
                    // Devices that are already connected are shown as connected.
                    capture(QStringLiteral("bluetoothctl"), {QStringLiteral("devices"), QStringLiteral("Connected")},
                            [this, finish, stale](const QString &joined) {
                        if (stale()) return;
                        for (int i = 0; i < btNearby_.size(); ++i) {
                            QVariantMap device = btNearby_.at(i).toMap();
                            if (joined.contains(device.value(QStringLiteral("address")).toString(), Qt::CaseInsensitive)) {
                                device.insert(QStringLiteral("connected"), true);
                                btNearby_[i] = device;
                            }
                        }
                        finish();
                    });
                });
            });
            if (discover)
                inquiry->start(QStringLiteral("bluetoothctl"),
                               {QStringLiteral("--timeout"), QStringLiteral("4"), QStringLiteral("scan"), QStringLiteral("on")});
            else
                inquiry->start(QStringLiteral("true"), {});
        }
    }

    // System facts for the Usage tab: OS, kernel, uptime, memory and disk in GB, network rates.
    Q_INVOKABLE void refreshMachine() {
        QVariantMap m = machine_;
        if (!m.contains(QStringLiteral("os"))) {
            QFile osr(QStringLiteral("/etc/os-release"));
            if (osr.open(QIODevice::ReadOnly)) {
                for (const QByteArray &line : osr.readAll().split('\n'))
                    if (line.startsWith("PRETTY_NAME="))
                        m.insert(QStringLiteral("os"), QString::fromUtf8(line.mid(12)).remove(QLatin1Char('"')));
            }
            QFile cpu(QStringLiteral("/proc/cpuinfo"));
            if (cpu.open(QIODevice::ReadOnly)) {
                for (const QByteArray &line : cpu.readAll().split('\n'))
                    if (line.startsWith("model name")) {
                        m.insert(QStringLiteral("cpuModel"), QString::fromUtf8(line.mid(line.indexOf(':') + 1)).trimmed());
                        break;
                    }
            }
            m.insert(QStringLiteral("kernel"), QSysInfo::kernelVersion());
            m.insert(QStringLiteral("host"), QSysInfo::machineHostName());
        }
        QFile up(QStringLiteral("/proc/uptime"));
        if (up.open(QIODevice::ReadOnly)) {
            const int minutes = int(up.readAll().split(' ').value(0).toDouble() / 60);
            m.insert(QStringLiteral("uptime"), minutes >= 60 ? QStringLiteral("%1h %2m").arg(minutes / 60).arg(minutes % 60)
                                                              : QStringLiteral("%1m").arg(minutes));
        }
        QFile mem(QStringLiteral("/proc/meminfo"));
        if (mem.open(QIODevice::ReadOnly)) {
            qint64 total = 0, available = 0;
            for (const QByteArray &line : mem.readAll().split('\n')) {
                const QList<QByteArray> parts = line.simplified().split(' ');
                if (parts.size() < 2) continue;
                if (parts.at(0) == "MemTotal:") total = parts.at(1).toLongLong();
                else if (parts.at(0) == "MemAvailable:") available = parts.at(1).toLongLong();
            }
            m.insert(QStringLiteral("ramTotal"), double(total) / 1048576.0);
            m.insert(QStringLiteral("ramUsed"), double(total - available) / 1048576.0);
        }
        const QStorageInfo root = QStorageInfo::root();
        if (root.isValid()) {
            m.insert(QStringLiteral("diskTotal"), double(root.bytesTotal()) / 1073741824.0);
            m.insert(QStringLiteral("diskUsed"), double(root.bytesTotal() - root.bytesAvailable()) / 1073741824.0);
        }
        // Network rate from the byte counters, summed over real interfaces.
        QFile net(QStringLiteral("/proc/net/dev"));
        if (net.open(QIODevice::ReadOnly)) {
            qint64 rx = 0, tx = 0;
            for (const QByteArray &line : net.readAll().split('\n')) {
                const int colon = line.indexOf(':');
                if (colon < 0) continue;
                const QByteArray name = line.left(colon).trimmed();
                if (name == "lo" || name.startsWith("docker") || name.startsWith("veth") || name.startsWith("br-")) continue;
                const QList<QByteArray> f = line.mid(colon + 1).simplified().split(' ');
                if (f.size() < 9) continue;
                rx += f.at(0).toLongLong();
                tx += f.at(8).toLongLong();
            }
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            if (netStamp_ > 0 && now > netStamp_) {
                const double secs = double(now - netStamp_) / 1000.0;
                m.insert(QStringLiteral("down"), qint64(qMax<qint64>(0, rx - netRx_) / secs));
                m.insert(QStringLiteral("up"), qint64(qMax<qint64>(0, tx - netTx_) / secs));
            }
            netRx_ = rx; netTx_ = tx; netStamp_ = now;
        }
        machine_ = m;
        emit machineChanged();
    }

    // Playback devices from `wpctl status`; the default one is flagged.
    Q_INVOKABLE void refreshOutputs() {
        if (QStandardPaths::findExecutable(QStringLiteral("wpctl")).isEmpty())
            return;
        capture(QStringLiteral("wpctl"), {QStringLiteral("status")}, [this](const QString &out) {
            QVariantList list;
            bool inSinks = false;
            for (const QString &raw : out.split(QLatin1Char('\n'))) {
                const QString line = QString(raw).remove(QStringLiteral("│")).remove(QStringLiteral("├")).remove(QStringLiteral("└")).remove(QStringLiteral("─"));
                const QString trimmed = line.trimmed();
                if (trimmed.startsWith(QLatin1String("Sinks:"))) { inSinks = true; continue; }
                if (inSinks && (trimmed.isEmpty() || trimmed.endsWith(QLatin1Char(':')))) { if (!list.isEmpty()) break; else continue; }
                if (!inSinks) continue;
                static const QRegularExpression re(QStringLiteral("^(\\*?)\\s*(\\d+)\\.\\s+(.+?)(\\s+\\[vol:.*)?$"));
                const auto match = re.match(trimmed);
                if (match.hasMatch())
                    list.append(QVariantMap{{QStringLiteral("id"), match.captured(2).toInt()},
                                            {QStringLiteral("name"), match.captured(3)},
                                            {QStringLiteral("current"), !match.captured(1).isEmpty()}});
            }
            outputs_ = list;
            emit outputsChanged();
        });
    }

    Q_INVOKABLE void setOutput(int id) {
        QProcess::startDetached(QStringLiteral("wpctl"), {QStringLiteral("set-default"), QString::number(id)});
        QTimer::singleShot(400, this, [this] { refreshOutputs(); });
    }

    // Join a network that NetworkManager already knows (or an open one).
    // Join a Wi-Fi network. A saved or open network connects straight away; one
    // that needs a password sets state "password" so the page can ask for it.
    Q_INVOKABLE void joinNetwork(const QString &name, const QString &password = QString()) {
        if (name.isEmpty())
            return;
        setConnection(QStringLiteral("wifi"), name, QStringLiteral("connecting"));
        // The password goes in through standard input (--ask), never as an argument.
        QStringList args{QStringLiteral("-w"), QStringLiteral("20")};
        if (!password.isEmpty())
            args << QStringLiteral("--ask");
        args << QStringLiteral("dev") << QStringLiteral("wifi") << QStringLiteral("connect") << name;
        capture(QStringLiteral("nmcli"), args, [this, name, password](const QString &out) {
            const QString text = out.toLower();
            if (text.contains(QLatin1String("successfully activated")))
                setConnection(QStringLiteral("wifi"), name, QStringLiteral("connected"));
            else if (password.isEmpty() && (text.contains(QLatin1String("secrets were required")) ||
                                            text.contains(QLatin1String("password"))))
                setConnection(QStringLiteral("wifi"), name, QStringLiteral("password"));
            else
                setConnection(QStringLiteral("wifi"), name, QStringLiteral("failed"));
            QTimer::singleShot(1500, this, [this] { refreshQuick(); scan(QStringLiteral("wifi")); });
        }, 25000, password.isEmpty() ? QByteArray() : password.toUtf8() + '\n');
    }

    // Connect a Bluetooth device; an unpaired one is paired and trusted first.
    Q_INVOKABLE void connectBluetooth(const QString &address, const QString &name, bool alreadyConnected = false) {
        if (address.isEmpty())
            return;
        if (alreadyConnected) {
            // Nothing to do: report it as joined instead of "connecting" forever.
            setConnection(QStringLiteral("bluetooth"), name, QStringLiteral("connected"));
            return;
        }
        setConnection(QStringLiteral("bluetooth"), name, QStringLiteral("connecting"));
        // A running discovery slows connecting down; ending our scan process stops it.
        if (btInquiry_)
            btInquiry_->kill();
        // Plain bluetoothctl returns as soon as BlueZ answers. Its --timeout option
        // keeps it running for the whole time even after success, so `timeout` is used
        // only as the upper limit. The adapter is powered on only when it is off.
        const QString script = QStringLiteral(
            "rfkill unblock bluetooth 2>/dev/null\n"
            "bluetoothctl show | grep -q 'Powered: yes' || { bluetoothctl power on; sleep 1; }\n"
            "try() { out=$(timeout 15 bluetoothctl connect \"$1\" 2>&1); echo \"$out\"; "
            "case $out in *'Connection successful'*|*AlreadyConnected*) exit 0;; esac; }\n"
            "try \"$1\"\n"
            "case $out in\n"
            // A stale pairing key: the device was reset or paired elsewhere. Pair it
            // again (it has to be in pairing mode).
            "*key-missing*) bluetoothctl remove \"$1\"; timeout 10 bluetoothctl --timeout 8 scan on >/dev/null;;\n"
            // Already paired: a second try is enough for a device that was still waking up.
            "*) if bluetoothctl info \"$1\" | grep -q 'Paired: yes'; then sleep 1; try \"$1\"; exit 1; fi;;\n"
            "esac\n"
            "timeout 30 bluetoothctl pair \"$1\"; bluetoothctl trust \"$1\"; try \"$1\"; exit 1");
        capture(QStringLiteral("sh"), {QStringLiteral("-c"), script, QStringLiteral("sh"), address},
                [this, name](const QString &out) {
            const bool ok = out.contains(QLatin1String("Connection successful")) ||
                            out.contains(QLatin1String("AlreadyConnected"));
            setConnection(QStringLiteral("bluetooth"), name,
                          ok ? QStringLiteral("connected") : QStringLiteral("failed"));
            refreshLinks();
        }, 100000); // the script's own steps add up to well over the default 8 s
    }

    Q_INVOKABLE void clearConnection() { setConnection(QString(), QString(), QString()); }

    Q_INVOKABLE void refreshQuick() {
        setQuick(QStringLiteral("hasRecorder"), !QStandardPaths::findExecutable(QStringLiteral("ffmpeg")).isEmpty());
        const auto has = [](const char *program) {
            return !QStandardPaths::findExecutable(QString::fromLatin1(program)).isEmpty();
        };
        quick_.insert(QStringLiteral("hasWarp"), has("warp-cli"));
        quick_.insert(QStringLiteral("hasProfiles"), has("powerprofilesctl"));
        quick_.insert(QStringLiteral("hasNightLight"), !nightTool().isEmpty());
        nightKelvin_ = readNightKelvin();
        nightOn_ = nightKelvin_ < 6500;
        quick_.insert(QStringLiteral("nightlight"), nightOn_);
        quick_.insert(QStringLiteral("caffeine"), caffeineOn_);
        emit quickChanged();
        capture(QStringLiteral("nmcli"), {QStringLiteral("-t"), QStringLiteral("-f"),
                QStringLiteral("active,ssid"), QStringLiteral("dev"), QStringLiteral("wifi"),
                QStringLiteral("list"), QStringLiteral("--rescan"), QStringLiteral("no")},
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

    // Screen recording with ffmpeg's X11 grab; a second call stops it cleanly.
    Q_INVOKABLE void toggleRecording() {
        if (recorder_ && recorder_->state() != QProcess::NotRunning) {
            recorder_->write("q");
            recorder_->closeWriteChannel();
            return;
        }
        if (QStandardPaths::findExecutable(QStringLiteral("ffmpeg")).isEmpty()) {
            QProcess::startDetached(QStringLiteral("notify-send"), {QStringLiteral("-a"), QStringLiteral("MRX"),
                QStringLiteral("Recording needs ffmpeg"), QStringLiteral("sudo pacman -S ffmpeg")});
            return;
        }
        const QString dir = QDir::homePath() + QStringLiteral("/Videos");
        QDir().mkpath(dir);
        const QString file = dir + QStringLiteral("/mrx-") +
                             QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")) + QStringLiteral(".mkv");
        delete recorder_;
        recorder_ = new QProcess(this);
        connect(recorder_, &QProcess::finished, this, [this, file](int code, QProcess::ExitStatus status) {
            setQuick(QStringLiteral("recording"), false);
            // Only a clean exit that left a file is a saved recording.
            const bool saved = status == QProcess::NormalExit && code == 0 && QFileInfo(file).size() > 0;
            if (!saved)
                QFile::remove(file);
            QProcess::startDetached(QStringLiteral("notify-send"), {QStringLiteral("-a"), QStringLiteral("MRX"),
                saved ? QStringLiteral("Recording saved") : QStringLiteral("Recording failed"),
                saved ? file : QStringLiteral("ffmpeg could not record the screen")});
        });
        recorder_->start(QStringLiteral("ffmpeg"), {QStringLiteral("-loglevel"), QStringLiteral("error"),
            QStringLiteral("-f"), QStringLiteral("x11grab"), QStringLiteral("-framerate"), QStringLiteral("30"),
            QStringLiteral("-i"), qEnvironmentVariable("DISPLAY", QStringLiteral(":0")),
            QStringLiteral("-c:v"), QStringLiteral("libx264"), QStringLiteral("-preset"), QStringLiteral("ultrafast"),
            QStringLiteral("-crf"), QStringLiteral("28"), file});
        setQuick(QStringLiteral("recording"), true);
    }

    // Idle behaviour through the X screensaver and DPMS. Zero turns a part off.
    Q_INVOKABLE void applyIdle(int lockSeconds, int screenOffSeconds) {
        if (QStandardPaths::findExecutable(QStringLiteral("xset")).isEmpty())
            return;
        lockSeconds = qBound(0, lockSeconds, 86400);
        screenOffSeconds = qBound(0, screenOffSeconds, 86400);
        // Remembered so keep-awake can put them back; while keep-awake is on they must not undo it.
        idleLockSeconds_ = lockSeconds;
        idleOffSeconds_ = screenOffSeconds;
        if (caffeineOn_)
            return;
        QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("s"), QStringLiteral("noblank")});
        QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("s"), QString::number(lockSeconds), QString::number(lockSeconds)});
        if (screenOffSeconds > 0)
            QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("+dpms"), QStringLiteral("dpms"), QStringLiteral("0"), QStringLiteral("0"), QString::number(screenOffSeconds)});
        else
            QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("-dpms")});
    }

    // Key repeat: delay in milliseconds and repeats per second.
    Q_INVOKABLE void applyKeyRepeat(int delayMs, int rate) {
        if (QStandardPaths::findExecutable(QStringLiteral("xset")).isEmpty())
            return;
        QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("r"), QStringLiteral("rate"),
                                QString::number(qBound(150, delayMs, 1000)), QString::number(qBound(5, rate, 60))});
    }

    // Settings backups are profiles written by the window manager.
    Q_INVOKABLE void backupSettings() {
        const QString name = QStringLiteral("backup-") + QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss"));
        capture(QStringLiteral("mrxctl"), {QStringLiteral("profile"), QStringLiteral("export"), name},
                [this](const QString &) { refreshBackups(); });
    }
    Q_INVOKABLE void restoreBackup(const QString &name) {
        capture(QStringLiteral("mrxctl"), {QStringLiteral("profile"), QStringLiteral("import"), name}, [](const QString &) {});
    }
    Q_INVOKABLE void refreshBackups() {
        QString base = qEnvironmentVariable("MRX_CONFIG_HOME");
        if (base.isEmpty()) {
            const QString xdg = qEnvironmentVariable("XDG_CONFIG_HOME");
            base = (xdg.isEmpty() ? QDir::homePath() + QStringLiteral("/.config") : xdg) + QStringLiteral("/mrx");
        }
        QVariantList list;
        const QFileInfoList files = QDir(base + QStringLiteral("/profiles"))
            .entryInfoList({QStringLiteral("*.toml")}, QDir::Files, QDir::Time);
        for (const QFileInfo &file : files)
            list.append(QVariantMap{{QStringLiteral("name"), file.completeBaseName()},
                                    {QStringLiteral("when"), file.lastModified().toString(QStringLiteral("dd/MM/yyyy HH:mm"))}});
        backups_ = list.mid(0, 12);
        emit backupsChanged();
    }
    QVariantList backups() const { return backups_; }

    Q_INVOKABLE void cycleProfile() {
        const QString now = quick_.value(QStringLiteral("profile")).toString();
        const QString next = now == QLatin1String("balanced") ? QStringLiteral("performance")
                           : now == QLatin1String("performance") ? QStringLiteral("power-saver")
                                                                 : QStringLiteral("balanced");
        QProcess::startDetached(QStringLiteral("powerprofilesctl"), {QStringLiteral("set"), next});
        setQuick(QStringLiteral("profile"), next);
    }
    Q_INVOKABLE void setPowerProfile(const QString &name) {
        if (name != QLatin1String("power-saver") && name != QLatin1String("balanced") && name != QLatin1String("performance"))
            return;
        QProcess::startDetached(QStringLiteral("powerprofilesctl"), {QStringLiteral("set"), name});
        setQuick(QStringLiteral("profile"), name);
    }

    // Settings pages call MRX's own helper scripts through these two methods. Only the names
    // below run, never a path or an arbitrary command.
    static bool helperAllowed(const QString &name) {
        static const QSet<QString> allowed{QStringLiteral("mrx-input"), QStringLiteral("mrx-sound"),
                                           QStringLiteral("mrx-startup"), QStringLiteral("mrx-display"),
                                           QStringLiteral("mrx-defaults"), QStringLiteral("mrx-shortcuts"),
                                           QStringLiteral("mrx-network"), QStringLiteral("mrx-update"), QStringLiteral("mrx-phone"), QStringLiteral("mrx-bluetooth")};
        return allowed.contains(name);
    }
    Q_INVOKABLE void helper(const QString &name, const QStringList &args = {}) {
        if (helperAllowed(name))
            QProcess::startDetached(name, args);
    }
    // Same, but `input` is written to the helper's standard input (a password), so it never
    // appears in the process list. The process is cleaned up when it ends.
    Q_INVOKABLE void helperWithInput(const QString &name, const QStringList &args, const QString &input) {
        if (!helperAllowed(name) || QStandardPaths::findExecutable(name).isEmpty())
            return;
        auto *process = new QProcess(this);
        connect(process, &QProcess::finished, process, &QObject::deleteLater);
        connect(process, &QProcess::errorOccurred, process, [process](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart)
                process->deleteLater();
        });
        process->start(name, args);
        process->write(input.toUtf8() + '\n');
        process->closeWriteChannel();
    }
    // Short read-only queries (device lists, startup list), never blocking the interface: the
    // answer arrives as helperTextReady(tag, text), with a two-second limit. An unknown or missing helper answers with empty text.
    Q_INVOKABLE void helperTextAsync(const QString &tag, const QString &name, const QStringList &args = {}) {
        if (!helperAllowed(name) || QStandardPaths::findExecutable(name).isEmpty()) {
            QTimer::singleShot(0, this, [this, tag] { emit helperTextReady(tag, QString()); });
            return;
        }
        // One query per tag at a time: a slow helper never piles up behind a periodic refresh.
        captureOnce(QStringLiteral("helper:") + tag, name, args,
                    [this, tag](const QString &out) { emit helperTextReady(tag, out.trimmed()); }, 2000);
    }
    Q_INVOKABLE void toggleWarp() {
        const bool on = quick_.value(QStringLiteral("warp")).toString() == QLatin1String("on");
        QProcess::startDetached(QStringLiteral("warp-cli"),
                                {on ? QStringLiteral("disconnect") : QStringLiteral("connect")});
        setQuick(QStringLiteral("warp"), on ? QStringLiteral("off") : QStringLiteral("on"));
    }
    Q_INVOKABLE void toggleNightLight() {
        if (nightTool().isEmpty())
            return;
        nightOn_ = !nightOn_;
        nightKelvin_ = nightOn_ ? (lastNight_ < 6500 ? lastNight_ : 4000) : 6500;
        runDisplay({QStringLiteral("nightlight"), nightOn_ ? QString::number(nightKelvin_) : QStringLiteral("off")});
        setQuick(QStringLiteral("nightlight"), nightOn_);
        emit displayChanged();
    }
    // Colour temperature in kelvin; 6500 means no tint. Works on any monitor through xrandr.
    Q_INVOKABLE int nightTemperature() const { return nightKelvin_; }
    Q_INVOKABLE void setNightTemperature(int kelvin) {
        nightKelvin_ = qBound(2500, kelvin, 6500);
        if (nightKelvin_ < 6500)
            lastNight_ = nightKelvin_;
        nightOn_ = nightKelvin_ < 6500;
        runDisplay({QStringLiteral("nightlight"), nightOn_ ? QString::number(nightKelvin_) : QStringLiteral("off")});
        setQuick(QStringLiteral("nightlight"), nightOn_);
        emit displayChanged();
    }
    // Screen brightness 5-100: the backlight on laptops, software dimming on desktop monitors.
    // The answer arrives as brightnessReady(); 100 when mrx-display is missing or does not answer.
    Q_INVOKABLE void loadBrightness() {
        if (QStandardPaths::findExecutable(QStringLiteral("mrx-display")).isEmpty()) {
            QTimer::singleShot(0, this, [this] { emit brightnessReady(100); });
            return;
        }
        capture(QStringLiteral("mrx-display"), {QStringLiteral("state")}, [this](const QString &out) {
            const int level = out.split(QLatin1Char(' ')).value(0).toInt();
            emit brightnessReady(level > 0 ? qBound(5, level, 100) : 100);
        }, 1500);
    }
    Q_INVOKABLE void setBrightness(int percent) {
        runDisplay({QStringLiteral("brightness"), QString::number(qBound(5, percent, 100))});
    }
    // Refresh rates the output supports, highest first; the one in use ends in "*".
    // The answer arrives as refreshRatesReady(output, rates); empty when mrx-display is missing.
    Q_INVOKABLE void loadRefreshRates(const QString &output) {
        if (QStandardPaths::findExecutable(QStringLiteral("mrx-display")).isEmpty()) {
            QTimer::singleShot(0, this, [this, output] { emit refreshRatesReady(output, {}); });
            return;
        }
        capture(QStringLiteral("mrx-display"), {QStringLiteral("rates"), output}, [this, output](const QString &out) {
            emit refreshRatesReady(output, out.split(QLatin1Char('\n'), Qt::SkipEmptyParts));
        }, 1500);
    }
    Q_INVOKABLE void setRefreshRate(const QString &output, int hz) {
        runDisplay({QStringLiteral("rate"), output, QString::number(hz)});
        emit displayChanged();
    }
    // Keeps the screen awake: no blanking, no power saving, until switched off.
    Q_INVOKABLE void toggleCaffeine() {
        caffeineOn_ = !caffeineOn_;
        if (caffeineOn_)
            QProcess::startDetached(QStringLiteral("xset"), {QStringLiteral("s"), QStringLiteral("off"), QStringLiteral("-dpms")});
        else if (idleLockSeconds_ >= 0)
            applyIdle(idleLockSeconds_, idleOffSeconds_);   // back to the user's own lock and screen-off times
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
            if (state == QLatin1String("current") || state == QLatin1String("available") || state == QLatin1String("error"))
                info.insert(QStringLiteral("state"), state);
            info.insert(QStringLiteral("branch"), root.value(QStringLiteral("branch")).toString());
            info.insert(QStringLiteral("message"), root.value(QStringLiteral("message")).toString());
            info.insert(QStringLiteral("behind"), root.value(QStringLiteral("behind")).toInt());
            info.insert(QStringLiteral("checked"), root.value(QStringLiteral("checked")).toString());
        }
        info.insert(QStringLiteral("checking"), updateCheck_ != nullptr);
        if (!updateCheckError_.isEmpty()) {
            info.insert(QStringLiteral("state"), QStringLiteral("error"));
            info.insert(QStringLiteral("message"), updateCheckError_);
        }
        update_ = info;
        emit updateChanged();
    }
    // Runs the check and reports when it really ends; "checking" drives the animation.
    Q_INVOKABLE void checkUpdates() {
        if (updateCheck_)
            return;
        updateCheckError_.clear();
        auto *process = new QProcess(this);
        updateCheck_ = process;
        const auto done = [this, process](const QString &error) {
            if (updateCheck_ != process)
                return;
            updateCheck_ = nullptr;
            updateCheckError_ = error;
            refreshUpdateInfo();
            process->deleteLater();
        };
        connect(process, &QProcess::finished, this, [done](int code, QProcess::ExitStatus status) {
            done(status == QProcess::NormalExit && code == 0 ? QString() : QStringLiteral("The check did not finish"));
        });
        connect(process, &QProcess::errorOccurred, this, [done](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart)
                done(QStringLiteral("mrx-update was not found"));
        });
        QTimer::singleShot(60000, process, &QProcess::kill);
        refreshUpdateInfo();
        process->start(QStringLiteral("mrx-update"), {QStringLiteral("check")});
    }
    // Applying runs in the background; Settings shows its phases (mrx-update progress).
    Q_INVOKABLE void applyUpdate() {
        QProcess::startDetached(QStringLiteral("env"),
                                {QStringLiteral("MRX_PROGRESS=1"), QStringLiteral("mrx-update"), QStringLiteral("apply")});
    }

    Q_INVOKABLE void refreshProcesses() {
        if (running_)
            return;
        running_ = new QProcess(this);
        connect(running_, &QProcess::finished, this, [this] {
            processes_ = processCpu_.measure(parseProcessList(running_->readAllStandardOutput(), 100000));
            running_->deleteLater();
            running_ = nullptr;
            emit processesChanged();
        });
        running_->start(QStringLiteral("ps"),
                        {QStringLiteral("-u"), QString::number(getuid()), QStringLiteral("-o"),
                         QStringLiteral("pid=,pcpu=,pmem=,comm=")});
    }

    // Every process, grouped by name, for the Processes page.
    Q_INVOKABLE void refreshProcessTable() {
        if (tableRun_)
            return;
        tableRun_ = new QProcess(this);
        connect(tableRun_, &QProcess::finished, this, [this] {
            processTable_ = processTableBuilder_.build(tableRun_->readAllStandardOutput());
            tableRun_->deleteLater();
            tableRun_ = nullptr;
            emit processTableChanged();
        });
        tableRun_->start(QStringLiteral("ps"), {QStringLiteral("-eo"), QStringLiteral("pid=,uid=,rss=,comm=")});
    }
    // End every process of one of the user's own programs.
    Q_INVOKABLE void terminateAll(const QVariantList &pids) {
        for (const QVariant &p : pids) {
            const int pid = p.toInt();
            if (pid > 1 && pid != getpid())
                ::kill(static_cast<pid_t>(pid), SIGTERM);
        }
        QTimer::singleShot(500, this, &SystemTools::refreshProcessTable);
    }

    // Politely ask one of the user's own processes to stop.
    Q_INVOKABLE void terminate(int pid) {
        if (pid > 1 && pid != getpid())
            ::kill(static_cast<pid_t>(pid), SIGTERM);
        QTimer::singleShot(400, this, &SystemTools::refreshProcesses);
    }

    // Drag a region, read its text with tesseract and put it on the clipboard.
    // Select a region, read its text and copy it. The text is also handed to the
    // Essential Space (ocrFinished) so it is kept there as a note.
    Q_INVOKABLE void runOcr() {
        static const char script[] =
            "for tool in maim tesseract xclip; do\n"
            "  command -v \"$tool\" >/dev/null || { notify-send -a MRX 'OCR needs maim, tesseract and xclip' \"Missing: $tool\" 2>/dev/null; exit 0; }\n"
            "done\n"
            "f=$(mktemp --suffix=.png) || exit 0\n"
            "maim -s \"$f\" 2>/dev/null || { rm -f \"$f\"; exit 0; }\n"
            "text=$(tesseract \"$f\" - 2>/dev/null)\n"
            "rm -f \"$f\"\n"
            "if [ -n \"$text\" ]; then\n"
            "  printf %s \"$text\" | xclip -selection clipboard\n"
            "  notify-send -a MRX 'Text copied and saved to Essential Space' \"$(printf %s \"$text\" | head -c 120)\" 2>/dev/null\n"
            "  printf %s \"$text\"\n"
            "else\n"
            "  notify-send -a MRX 'No text found' 2>/dev/null\n"
            "fi\n";
        auto *process = new QProcess(this);
        connect(process, &QProcess::finished, this, [this, process] {
            const QString text = QString::fromUtf8(process->readAllStandardOutput()).trimmed();
            process->deleteLater();
            if (!text.isEmpty())
                emit ocrFinished(text);
        });
        process->start(QStringLiteral("sh"), {QStringLiteral("-c"), QString::fromLatin1(script)});
    }

    // One short fetch; the rail asks at most every half hour. Nothing is sent
    // beyond the request itself, and a failure just shows "offline".
    // The shell's own window-class to icon map, shared with the dock.
    void setWindowIcons(const WindowIconResolver *icons) { windowIcons_ = icons; }
    Q_INVOKABLE QString iconForClass(const QString &wmClass) const {
        return windowIcons_ ? windowIcons_->iconFor(wmClass) : wmClass.toLower();
    }
    Q_INVOKABLE void refreshWeather() {
        if (weatherBusy_ || QStandardPaths::findExecutable(QStringLiteral("curl")).isEmpty())
            return;
        weatherBusy_ = true;
        auto *proc = new QProcess(this);
        connect(proc, &QProcess::finished, this, [this, proc] {
            const QString out = QString::fromUtf8(proc->readAllStandardOutput()).trimmed();
            const QStringList f = out.split(QLatin1Char('|'));
            QVariantMap w{{QStringLiteral("ok"), false}};
            if (proc->exitCode() == 0 && f.size() >= 5 && !out.contains(QLatin1String("Unknown"))) {
                w = {{QStringLiteral("ok"), true}, {QStringLiteral("text"), f.at(0).trimmed()},
                     {QStringLiteral("temp"), f.at(1).trimmed()}, {QStringLiteral("humidity"), f.at(2).trimmed()},
                     {QStringLiteral("wind"), f.at(3).trimmed()}, {QStringLiteral("place"), f.at(4).trimmed()}};
            }
            weather_ = w;
            weatherBusy_ = false;
            emit weatherChanged();
            proc->deleteLater();
        });
        proc->start(QStringLiteral("curl"), {QStringLiteral("-s"), QStringLiteral("-m"), QStringLiteral("8"),
                                              QStringLiteral("https://wttr.in/?format=%C|%t|%h|%w|%l")});
    }

    // Small text files under ~/.local/share/mrx, for notes and AI settings.
    // The name is a fixed token, never a path.
    Q_INVOKABLE QString readText(const QString &name) const {
        QFile f(textPath(name));
        if (!f.open(QIODevice::ReadOnly))
            return QString();
        return QString::fromUtf8(f.read(1 << 20));
    }
    Q_INVOKABLE void writeText(const QString &name, const QString &text) const {
        const QString path = textPath(name);
        if (path.isEmpty())
            return;
        QDir().mkpath(QFileInfo(path).absolutePath());
        QSaveFile f(path);
        if (f.open(QIODevice::WriteOnly)) {
            f.write(text.toUtf8().left(1 << 20));
            f.commit();
        }
    }

public slots:
    void onLinkSignal() { if (linkSettle_) linkSettle_->start(); }
    void onBluezProperties(const QString &, const QVariantMap &, const QStringList &) { onLinkSignal(); }
    void onNetworkState(uint) { onLinkSignal(); }
    void onActiveState(uint, uint) { onLinkSignal(); }

signals:
    void screenshotsChanged();
    void ocrFinished(const QString &text);
    void weatherChanged();
    void processesChanged();
    void processTableChanged();
    void metricsChanged();
    void linksChanged();
    void nearbyChanged();
    void connectionChanged();
    void machineChanged();
    void backupsChanged();
    void outputsChanged();
    void quickChanged();
    void displayChanged();
    void helperTextReady(const QString &tag, const QString &text);
    void brightnessReady(int level);
    void refreshRatesReady(const QString &output, const QStringList &rates);
    void updateChanged();

private:
    // Bluetooth and Wi-Fi changes arrive as D-Bus signals, so the link state is read when
    // something changes (a short pause merges a burst into one read) instead of every few
    // seconds by starting bluetoothctl and nmcli. A slow timer in panel.qml remains a safety net.
    void watchLinks() {
        auto *settle = new QTimer(this);
        settle->setSingleShot(true);
        settle->setInterval(400);
        connect(settle, &QTimer::timeout, this, [this] { refreshLinks(); });
        auto bus = QDBusConnection::systemBus();
        if (!bus.isConnected())
            return;
        // Any BlueZ object (adapter, device, battery) changing a property.
        bus.connect(QStringLiteral("org.bluez"), QString(), QStringLiteral("org.freedesktop.DBus.Properties"),
                    QStringLiteral("PropertiesChanged"), this,
                    SLOT(onBluezProperties(QString, QVariantMap, QStringList)));
        // NetworkManager: overall state and the active connection's state.
        bus.connect(QStringLiteral("org.freedesktop.NetworkManager"), QString(),
                    QStringLiteral("org.freedesktop.NetworkManager"), QStringLiteral("StateChanged"),
                    this, SLOT(onNetworkState(uint)));
        bus.connect(QStringLiteral("org.freedesktop.NetworkManager"), QString(),
                    QStringLiteral("org.freedesktop.NetworkManager.Connection.Active"),
                    QStringLiteral("StateChanged"), this, SLOT(onActiveState(uint, uint)));
        linkSettle_ = settle;
    }
    QPointer<QTimer> linkSettle_;
    int idleLockSeconds_ = -1;
    int idleOffSeconds_ = -1;

    QFileSystemWatcher *shotWatcher_ = nullptr;
    // The night light is applied by mrx-display (xrandr), so it needs no extra package.
    static QString nightTool() { return QStandardPaths::findExecutable(QStringLiteral("mrx-display")); }
    static void runDisplay(const QStringList &args) {
        QProcess::startDetached(QStringLiteral("mrx-display"), args);
    }
    static int readNightKelvin() {
        QFile file(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + QStringLiteral("/mrx-nightlight"));
        if (!file.open(QIODevice::ReadOnly))
            return 6500;
        return qBound(2500, QString::fromUtf8(file.readAll()).trimmed().toInt(), 6500);
    }
    void setQuick(const QString &key, const QVariant &value) {
        if (quick_.value(key) == value)
            return;
        quick_.insert(key, value);
        emit quickChanged();
    }
    // Run a program with fixed arguments and hand its output to `done`. A program that never
    // answers is killed after `timeoutMs`, and one that cannot start is cleaned up, so a hung
    // bluetoothctl or nmcli can never pile up behind the periodic refresh.
    // `input` goes to the program's standard input (a password, say, which must never be an
    // argument: arguments are readable by every process on the machine).
    template <typename Done> void capture(const QString &program, const QStringList &args, Done done,
                                          int timeoutMs = 8000, const QByteArray &input = QByteArray()) {
        if (QStandardPaths::findExecutable(program).isEmpty()) {
            done(QString());
            return;
        }
        auto *process = new QProcess(this);
        connect(process, &QProcess::finished, this, [process, done] {
            done(QString::fromUtf8(process->readAllStandardOutput()));
            process->deleteLater();
        });
        connect(process, &QProcess::errorOccurred, process, [process, done](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart) {
                done(QString());
                process->deleteLater();
            }
        });
        QTimer::singleShot(timeoutMs, process, [process] {
            if (process->state() != QProcess::NotRunning)
                process->kill();
        });
        process->start(program, args);
        if (!input.isEmpty()) {
            process->write(input);
            process->closeWriteChannel();
        }
    }
    // Same, but a second call with the same key is dropped while the first is still running.
    template <typename Done> void captureOnce(const QString &key, const QString &program,
                                              const QStringList &args, Done done, int timeoutMs = 8000) {
        if (inflight_.contains(key))
            return;
        inflight_.insert(key);
        capture(program, args, [this, key, done](const QString &out) {
            inflight_.remove(key);
            done(out);
        }, timeoutMs);
    }
    QSet<QString> inflight_;

    QVariantMap metrics_{{QStringLiteral("ram"), -1}, {QStringLiteral("zram"), -1}, {QStringLiteral("gpu"), -1}, {QStringLiteral("disk"), -1},
                         {QStringLiteral("cpuTemp"), -1}, {QStringLiteral("gpuTemp"), -1}};
    QVariantMap quick_;
    QPointer<QProcess> btInquiry_;
    QVariantMap machine_;
    QVariantMap weather_;
    bool weatherBusy_ = false;
    const WindowIconResolver *windowIcons_ = nullptr;
    static QString textPath(const QString &name) {
        static const QStringList allowed{QStringLiteral("rail-notes"), QStringLiteral("ai-settings")};
        if (!allowed.contains(name))
            return QString();
        QString home = qEnvironmentVariable("XDG_DATA_HOME");
        if (home.isEmpty())
            home = QDir::homePath() + QStringLiteral("/.local/share");
        return home + QStringLiteral("/mrx/") + name + QStringLiteral(".txt");
    }
    QProcess *recorder_ = nullptr;
    QVariantList outputs_;
    QVariantList backups_;
    qint64 netRx_ = 0, netTx_ = 0, netStamp_ = 0;
    QVariantList wifiNearby_;
    QVariantList btNearby_;
    QString btConnectedName_;
    QStringList btConnectedAddresses_;
    QVariantList btDevices_;
    int btBatteryGeneration_ = 0;
    BatteryPoll btBatteryPoll_;
    QElapsedTimer btBatteryClock_ = [] { QElapsedTimer t; t.start(); return t; }();
    MprisClient mpris_;
    AudioLevels audio_;
    bool wifiScanning_ = false;
    bool btScanning_ = false;
    int wifiGeneration_ = 0;
    int btGeneration_ = 0;
    QVariantMap connection_;
    void setConnection(const QString &kind, const QString &name, const QString &state) {
        connection_ = QVariantMap{{QStringLiteral("kind"), kind}, {QStringLiteral("name"), name},
                                  {QStringLiteral("state"), state}};
        emit connectionChanged();
        if (state == QLatin1String("connected") || state == QLatin1String("failed")) {
            // The result stays visible for a few seconds, then clears.
            QTimer::singleShot(4000, this, [this, name, state] {
                if (connection_.value(QStringLiteral("name")).toString() == name &&
                    connection_.value(QStringLiteral("state")).toString() == state)
                    setConnection(QString(), QString(), QString());
            });
        }
    }
    QProcess *updateCheck_ = nullptr;
    QString updateCheckError_;
    QVariantMap update_{{QStringLiteral("state"), QStringLiteral("unknown")}, {QStringLiteral("behind"), 0}};
    bool nightOn_ = false;
    int nightKelvin_ = 6500;
    int lastNight_ = 4000;
    bool caffeineOn_ = false;
    QVariantList processes_;
    QVariantMap processTable_;
    ProcessTable processTableBuilder_;
    QProcess *tableRun_ = nullptr;
    ProcessCpu processCpu_;
    QProcess *running_ = nullptr;
};
