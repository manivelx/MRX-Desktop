#include "fileops.h"
#include <QDir>
#include <QFileInfo>
#include <QUrl>

QString FileOps::fmt(qint64 b)
{
    if (b < 1024) return QString::number(b) + QStringLiteral(" B");
    const char *u[] = {"KiB", "MiB", "GiB", "TiB"};
    double v = b / 1024.0;
    int i = 0;
    while (v >= 1024 && i < 3) { v /= 1024; ++i; }
    return QString::number(v, 'f', v < 10 ? 1 : 0) + QLatin1Char(' ') + QLatin1String(u[i]);
}

void FileOps::setRoot(const QString &r)
{
    const QString clean = r.isEmpty() ? QString() : QDir::cleanPath(r);
    if (clean == m_root) return;
    m_root = clean;
    emit changed();
}

// ".." as a whole path part climbs out of a folder; "notes..old.txt" does not.
static bool climbs(const QString &path)
{
    return path.split(QLatin1Char('/')).contains(QStringLiteral(".."));
}

// True when the path is the root or below it, with no way to climb out through "..".
bool FileOps::inside(const QString &path) const
{
    if (m_root.isEmpty() || climbs(path)) return false;
    const QString p = QDir::cleanPath(path);
    return p == m_root || p.startsWith(m_root + QLatin1Char('/'));
}

// `taken` holds names already promised to earlier files of the same batch, so two sources with
// one name do not land on top of each other.
QString FileOps::uniqueName(const QString &dir, const QString &name, const QStringList &taken)
{
    const auto free = [&taken](const QString &path) { return !taken.contains(path) && !QFileInfo::exists(path); };
    if (free(dir + QLatin1Char('/') + name)) return dir + QLatin1Char('/') + name;
    const QFileInfo fi(name);
    const QString base = fi.completeBaseName().isEmpty() ? name : fi.completeBaseName();
    const QString ext = fi.suffix().isEmpty() ? QString() : QLatin1Char('.') + fi.suffix();
    for (int i = 1; i < 1000; ++i) {
        const QString cand = QStringLiteral("%1/%2 (%3)%4").arg(dir, base).arg(i).arg(ext);
        if (free(cand)) return cand;
    }
    return dir + QLatin1Char('/') + name;
}

void FileOps::finish(bool ok, const QString &message)
{
    m_poll.stop();
    m_busy = false;
    m_error = !ok;
    m_status = message;
    m_progress = ok ? 1.0 : -1;
    m_jobs.clear();
    emit changed();
    emit finished(ok);
}

void FileOps::copy(const QVariantList &sources, const QString &destDir)
{
    if (m_busy) return;
    if (destDir.isEmpty() || climbs(destDir)) { finish(false, QStringLiteral("Bad destination folder.")); return; }
    QDir().mkpath(destDir);
    m_jobs.clear();
    QStringList taken;
    for (const QVariant &v : sources) {
        const QString s = v.typeId() == QMetaType::QUrl ? v.toUrl().toLocalFile()
                          : (v.toString().startsWith(QLatin1String("file:")) ? QUrl(v.toString()).toLocalFile() : v.toString());
        const QFileInfo fi(s);
        if (s.isEmpty() || !fi.exists()) continue;
        Job j;
        j.src = fi.absoluteFilePath();
        j.dir = fi.isDir();
        j.size = j.dir ? -1 : fi.size();
        j.dst = uniqueName(destDir, fi.fileName(), taken);
        if (j.dir && (destDir == j.src || destDir.startsWith(j.src + QLatin1Char('/')))) continue;   // never copy a folder into itself
        taken << j.dst;
        m_jobs.append(j);
    }
    if (m_jobs.isEmpty()) { finish(false, QStringLiteral("Nothing to copy.")); return; }
    m_count = m_jobs.size(); m_index = 0; m_total = 0; m_done = 0; m_cur = 0; m_measure = 0;
    m_busy = true; m_error = false; m_progress = -1;
    m_status = QStringLiteral("Preparing...");
    m_clock.start();
    emit changed();
    measureNext();
}

// Folder sizes come from `du`, run one at a time so the UI never waits on the phone.
void FileOps::measureNext()
{
    while (m_measure < m_jobs.size() && !m_jobs[m_measure].dir) { m_total += m_jobs[m_measure].size; ++m_measure; }
    if (m_measure >= m_jobs.size()) { runNext(); return; }
    // measureNext runs inside the previous `du`'s finished handler: it must not delete that process right here.
    if (m_du) { m_du->disconnect(this); m_du->deleteLater(); }
    m_du = new QProcess(this);
    m_du->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_du, &QProcess::finished, this, [this](int, QProcess::ExitStatus) {
        const qint64 n = QString::fromLocal8Bit(m_du->readAll()).split(QLatin1Char('\t')).value(0).trimmed().toLongLong();
        m_jobs[m_measure].size = n;
        m_total += n;
        ++m_measure;
        measureNext();
    });
    m_du->start(QStringLiteral("du"), {QStringLiteral("-sb"), QStringLiteral("--"), m_jobs[m_measure].src});
}

void FileOps::runNext()
{
    if (m_jobs.isEmpty()) {
        const double s = qMax(0.05, m_clock.elapsed() / 1000.0);
        finish(true, QStringLiteral("Copied %1 %2  ·  %3 in %4 s  ·  %5/s")
                         .arg(m_count).arg(m_count == 1 ? QStringLiteral("item") : QStringLiteral("items"))
                         .arg(fmt(m_done)).arg(s, 0, 'f', 1).arg(fmt(qint64(m_done / s))));
        return;
    }
    const Job job = m_jobs.first();
    ++m_index;
    m_cur = 0;
    // runNext runs inside the previous `cp`'s finished handler: it must not delete that process right here.
    if (m_proc) { m_proc->disconnect(this); m_proc->deleteLater(); }
    m_proc = new QProcess(this);
    m_proc->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_proc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus st) {
        const Job j = m_jobs.takeFirst();
        if (code != 0 || st != QProcess::NormalExit) {
            finish(false, QStringLiteral("Failed: ") + QFileInfo(j.src).fileName() + QStringLiteral(" - ") + QString::fromLocal8Bit(m_proc->readAll()).trimmed().left(140));
            return;
        }
        m_done += j.size > 0 ? j.size : m_cur;
        runNext();
    });
    m_proc->start(QStringLiteral("cp"), {QStringLiteral("-r"), QStringLiteral("--"), job.src, job.dst});
    m_poll.start();
    pollProgress();
}

void FileOps::pollProgress()
{
    if (!m_busy || m_jobs.isEmpty()) return;
    const Job &j = m_jobs.first();
    if (!j.dir) m_cur = QFileInfo(j.dst).size();
    const qint64 sofar = m_done + m_cur;
    const double s = qMax(0.1, m_clock.elapsed() / 1000.0);
    m_progress = m_total > 0 ? qMin(1.0, double(sofar) / double(m_total)) : -1;
    m_status = QStringLiteral("(%1/%2) %3").arg(m_index).arg(m_count).arg(QFileInfo(j.src).fileName())
               + (sofar > 0 ? QStringLiteral("  ·  %1/s").arg(fmt(qint64(sofar / s))) : QString());
    emit changed();
}

void FileOps::mkdir(const QString &parent, const QString &name)
{
    // finish() would end the running job, so a request made during one is just ignored.
    if (m_busy) return;
    const QString n = name.trimmed();
    if (n.isEmpty() || n.contains(QLatin1Char('/')) || climbs(n) || n == QLatin1String(".")) { finish(false, QStringLiteral("That folder name is not allowed.")); return; }
    const QString p = QDir::cleanPath(parent + QLatin1Char('/') + n);
    if (!inside(p)) { finish(false, QStringLiteral("Refused: outside the phone folder.")); return; }
    if (QFileInfo::exists(p)) { finish(false, QStringLiteral("\"%1\" already exists.").arg(n)); return; }
    finish(QDir().mkdir(p), QDir().exists(p) ? QStringLiteral("Folder \"%1\" created").arg(n) : QStringLiteral("Could not create the folder."));
}

void FileOps::rename(const QString &path, const QString &newName)
{
    if (m_busy) return;
    const QString n = newName.trimmed();
    if (n.isEmpty() || n.contains(QLatin1Char('/')) || climbs(n) || n == QLatin1String(".")) { finish(false, QStringLiteral("That name is not allowed.")); return; }
    if (!inside(path)) { finish(false, QStringLiteral("Refused: outside the phone folder.")); return; }
    const QFileInfo fi(path);
    const QString target = fi.absolutePath() + QLatin1Char('/') + n;
    if (QFileInfo::exists(target)) { finish(false, QStringLiteral("\"%1\" already exists.").arg(n)); return; }
    const bool ok = QFile::rename(path, target);
    finish(ok, ok ? QStringLiteral("Renamed to \"%1\"").arg(n) : QStringLiteral("Could not rename."));
}

void FileOps::remove(const QStringList &paths)
{
    if (m_busy || paths.isEmpty()) return;
    for (const QString &p : paths)
        if (!inside(p) || QDir::cleanPath(p) == m_root) { finish(false, QStringLiteral("Refused: outside the phone folder.")); return; }
    m_busy = true; m_error = false; m_progress = -1;
    m_status = QStringLiteral("Deleting...");
    emit changed();
    if (m_proc) { m_proc->disconnect(this); m_proc->deleteLater(); }
    m_proc = new QProcess(this);
    m_proc->setProcessChannelMode(QProcess::MergedChannels);
    const int n = paths.size();
    connect(m_proc, &QProcess::finished, this, [this, n](int code, QProcess::ExitStatus) {
        finish(code == 0, code == 0 ? QStringLiteral("Deleted %1 %2").arg(n).arg(n == 1 ? QStringLiteral("item") : QStringLiteral("items"))
                                    : QStringLiteral("Delete failed: ") + QString::fromLocal8Bit(m_proc->readAll()).trimmed().left(140));
    });
    QStringList args{QStringLiteral("-rf"), QStringLiteral("--")};
    for (const QString &p : paths) args << QDir::cleanPath(p);
    m_proc->start(QStringLiteral("rm"), args);
}
