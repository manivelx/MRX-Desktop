#pragma once
#include <QClipboard>
#include <QDBusConnection>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QObject>
#include <QQuickWindow>
#include <QSettings>
#include <QStandardPaths>
#include <QDir>
#include <QUrl>

// Persistent UI preferences. Command-line overrides are applied without being saved.
class Prefs : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY changed)
    Q_PROPERTY(QString accent READ accent WRITE setAccent NOTIFY changed)
    Q_PROPERTY(double scale READ scale WRITE setScale NOTIFY changed)
    Q_PROPERTY(bool animate READ animate WRITE setAnimate NOTIFY changed)
    Q_PROPERTY(int sidebarWidth READ sidebarWidth WRITE setSidebarWidth NOTIFY changed)   // device list width, unscaled units
    Q_PROPERTY(QString lastDir READ lastDir WRITE setLastDir NOTIFY changed)   // file picker: where it was last open
public:
    Prefs() : m_s(QStringLiteral("mrx"), QStringLiteral("mrx-connect")) {
        const QString envMode = qEnvironmentVariable("MRX_THEME");
        m_mode = m_s.value("mode", envMode.isEmpty() ? "dark" : envMode).toString();
        m_accent = m_s.value("accent", "#d71921").toString();
        m_scale = m_s.value("scale", 1.0).toDouble();
        m_animate = m_s.value("animate", true).toBool();
    }
    int sidebarWidth() const { return qBound(200, m_s.value("sidebarWidth", 272).toInt(), 440); }
    void setSidebarWidth(int v) { v = qBound(200, v, 440); if (v != sidebarWidth()) { m_s.setValue("sidebarWidth", v); emit changed(); } }
    QString lastDir() const { return m_s.value("lastDir").toString(); }
    void setLastDir(const QString &v) { if (v != lastDir()) { m_s.setValue("lastDir", v); emit changed(); } }
    QString mode() const { return m_mode; }
    QString accent() const { return m_accent; }
    double scale() const { return m_scale; }
    bool animate() const { return m_animate; }
    void setMode(const QString &v) { if (v != m_mode && (v == "dark" || v == "light" || v == "manga")) { m_mode = v; m_s.setValue("mode", v); emit changed(); } }
    void setAccent(const QString &v) { if (v != m_accent && QColor::isValidColorName(v)) { m_accent = v; m_s.setValue("accent", v); emit changed(); } }
    void setScale(double v) { v = qBound(0.8, v, 1.6); if (!qFuzzyCompare(v, m_scale)) { m_scale = v; m_s.setValue("scale", v); emit changed(); } }
    void setAnimate(bool v) { if (v != m_animate) { m_animate = v; m_s.setValue("animate", v); emit changed(); } }
    // Not persisted.
    void override(const QString &mode, const QString &accent, double scale) {
        if (!mode.isEmpty()) m_mode = mode;
        if (!accent.isEmpty()) m_accent = accent;
        if (scale > 0) m_scale = qBound(0.8, scale, 1.6);
        emit changed();
    }
signals:
    void changed();
private:
    QSettings m_s;
    QString m_mode, m_accent;
    double m_scale = 1.0;
    bool m_animate = true;
};

// Small helpers for QML.
class Tools : public QObject {
    Q_OBJECT
public:
    Q_INVOKABLE bool save(QObject *window, const QString &path) {
        auto *w = qobject_cast<QQuickWindow *>(window);
        return w && w->grabWindow().save(path);
    }
    Q_INVOKABLE void quit() { QGuiApplication::quit(); }
    // Well-known folders as file:// URLs for the file picker; empty when the folder does not exist.
    Q_INVOKABLE QString place(const QString &name) const {
        static const QHash<QString, QStandardPaths::StandardLocation> map = {
            {"home", QStandardPaths::HomeLocation}, {"desktop", QStandardPaths::DesktopLocation},
            {"documents", QStandardPaths::DocumentsLocation}, {"downloads", QStandardPaths::DownloadLocation},
            {"pictures", QStandardPaths::PicturesLocation}, {"music", QStandardPaths::MusicLocation},
            {"videos", QStandardPaths::MoviesLocation}};
        const QString p = QStandardPaths::writableLocation(map.value(name, QStandardPaths::HomeLocation));
        return !p.isEmpty() && QDir(p).exists() ? QUrl::fromLocalFile(p).toString() : QString();
    }
    Q_INVOKABLE QString rootUrl() const { return QUrl::fromLocalFile(QStringLiteral("/")).toString(); }
    Q_INVOKABLE QString urlForPath(const QString &path) const { return QUrl::fromLocalFile(path).toString(); }
    Q_INVOKABLE void copyText(const QString &text) { QGuiApplication::clipboard()->setText(text); }
    Q_INVOKABLE QString localPath(const QUrl &u) const { return u.toLocalFile(); }
    Q_INVOKABLE QString fileName(const QUrl &u) const { return QFileInfo(u.toLocalFile()).fileName(); }
};

// Single-instance control surface, exported as org.mrx.Connect on the session bus.
class AppService : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.mrx.Connect")
public slots:
    Q_SCRIPTABLE void Show() { emit showRequested(); }
    Q_SCRIPTABLE void Hide() { emit hideRequested(); }
    Q_SCRIPTABLE void Toggle() { emit toggleRequested(); }
    Q_SCRIPTABLE void Quit() { QGuiApplication::quit(); }
    Q_SCRIPTABLE void Send(const QStringList &files) { emit sendRequested(files); }
    Q_SCRIPTABLE void Webcam(const QString &action) { emit webcamRequested(action); }   // "start", "stop" or "toggle"
signals:
    void webcamRequested(const QString &action);
    void showRequested();
    void hideRequested();
    void toggleRequested();
    void sendRequested(const QStringList &files);
};
