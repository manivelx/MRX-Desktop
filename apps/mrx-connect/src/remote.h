#pragma once
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QSslCertificate>
#include <QSslKey>
#include <QSslServer>
#include <QSslSocket>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTimer>

// Remote desktop for a phone browser: x11vnc (localhost only) behind an HTTPS/WSS server built into the app,
// serving the bundled noVNC client. Everything the phone sees travels over TLS; the page lives under a random
// path token and the VNC session needs a one-time password.
class RemoteDesktop : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool active READ active NOTIFY changed)
    Q_PROPERTY(bool starting READ starting NOTIFY changed)
    Q_PROPERTY(QString url READ url NOTIFY changed)
    Q_PROPERTY(QString password READ password NOTIFY changed)
    Q_PROPERTY(QString fingerprint READ fingerprint NOTIFY changed)
    Q_PROPERTY(int clients READ clients NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(bool x11vncFound READ x11vncFound NOTIFY changed)
    Q_PROPERTY(bool allowControl READ allowControl WRITE setAllowControl NOTIFY changed)
    Q_PROPERTY(bool shareClipboard READ shareClipboard WRITE setShareClipboard NOTIFY changed)
    Q_PROPERTY(int minutes READ minutes WRITE setMinutes NOTIFY changed)
    Q_PROPERTY(int remainingMinutes READ remainingMinutes NOTIFY changed)
public:
    explicit RemoteDesktop(QObject *parent = nullptr);
    ~RemoteDesktop() override { stop(); }

    bool active() const { return m_server && m_server->isListening() && !m_starting; }
    bool starting() const { return m_starting; }
    QString url() const { return m_url; }
    QString password() const { return m_password; }
    QString fingerprint() const { return m_fingerprint; }
    int clients() const { return m_ws; }
    QString error() const { return m_error; }
    bool x11vncFound() const;
    bool allowControl() const { return m_control; }
    bool shareClipboard() const { return m_clipboard; }
    int minutes() const { return m_minutes; }
    int remainingMinutes() const;
    void setAllowControl(bool v) { if (v != m_control) { m_control = v; emit changed(); } }
    void setShareClipboard(bool v) { if (v != m_clipboard) { m_clipboard = v; emit changed(); } }
    void setMinutes(int m);

    Q_INVOKABLE void start();
    Q_INVOKABLE void stop();

signals:
    void changed();

private:
    struct Client {
        QSslSocket *tls = nullptr;
        QTcpSocket *vnc = nullptr;
        QByteArray in;          // bytes received, not yet parsed
        QByteArray message;     // fragmented WebSocket message being assembled
        bool websocket = false;
        bool closing = false;
    };

    bool prepareCertificate();
    static QString lanAddress();
    void fail(const QString &why);
    void waitForVnc(int tries);
    void listen();
    void onConnection();
    void onTlsData(Client *c);
    void handleHttp(Client *c);
    void handleFrames(Client *c);
    void upgrade(Client *c, const QHash<QByteArray, QByteArray> &headers);
    void respond(Client *c, int code, const QByteArray &type, const QByteArray &body, bool keepAlive);
    void sendFrame(Client *c, int opcode, const QByteArray &payload);
    void pump(Client *c);
    void drop(Client *c);

    QSslServer *m_server = nullptr;
    QProcess *m_vnc = nullptr;
    QTemporaryDir *m_tmp = nullptr;
    QTimer m_stopTimer, m_tick;
    QHash<QSslSocket *, Client *> m_clients;
    QSslCertificate m_cert;
    QSslKey m_key;
    QString m_token, m_password, m_url, m_fingerprint, m_error;
    int m_vncPort = 0, m_port = 0, m_ws = 0, m_minutes = 30;
    qint64 m_stopAt = 0;
    bool m_starting = false, m_control = true, m_clipboard = false;
};
