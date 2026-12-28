#include "remote.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QNetworkInterface>
#include <QRandomGenerator>
#include <QStandardPaths>
#include <QUrl>
#include <sys/prctl.h>
#include <csignal>

namespace {
const QByteArray kGuid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";   // RFC 6455
constexpr int kMaxSockets = 32;
constexpr int kMaxViewers = 2;
constexpr qint64 kMaxFrame = 4 * 1024 * 1024;

QByteArray randomHex(int bytes)
{
    QByteArray raw(bytes, 0);
    for (char &c : raw) c = char(QRandomGenerator::system()->bounded(256));
    return raw.toHex();
}

QString randomPassword()
{
    static const char alphabet[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";   // no look-alike characters
    QString p;
    for (int i = 0; i < 8; ++i) p += QLatin1Char(alphabet[QRandomGenerator::system()->bounded(int(sizeof(alphabet) - 1))]);
    return p;
}

QByteArray mime(const QString &name)
{
    if (name.endsWith(".html")) return "text/html; charset=utf-8";
    if (name.endsWith(".js") || name.endsWith(".mjs")) return "text/javascript; charset=utf-8";
    if (name.endsWith(".css")) return "text/css; charset=utf-8";
    if (name.endsWith(".json")) return "application/json";
    if (name.endsWith(".svg")) return "image/svg+xml";
    if (name.endsWith(".png")) return "image/png";
    if (name.endsWith(".ico")) return "image/x-icon";
    if (name.endsWith(".mp3")) return "audio/mpeg";
    if (name.endsWith(".oga")) return "audio/ogg";
    if (name.endsWith(".woff2")) return "font/woff2";
    if (name.endsWith(".woff")) return "font/woff";
    if (name.endsWith(".ttf")) return "font/ttf";
    return "application/octet-stream";
}
}

RemoteDesktop::RemoteDesktop(QObject *parent) : QObject(parent)
{
    m_stopTimer.setSingleShot(true);
    connect(&m_stopTimer, &QTimer::timeout, this, [this]() { stop(); });
    m_tick.setInterval(30000);   // keeps the "stops in N min" label fresh, only while sharing
    connect(&m_tick, &QTimer::timeout, this, [this]() { emit changed(); });
}

bool RemoteDesktop::x11vncFound() const { return !QStandardPaths::findExecutable(QStringLiteral("x11vnc")).isEmpty(); }

int RemoteDesktop::remainingMinutes() const
{
    if (!active() || m_minutes == 0) return 0;
    return qMax(0, int((m_stopAt - QDateTime::currentMSecsSinceEpoch() + 59999) / 60000));
}

void RemoteDesktop::setMinutes(int m)
{
    if (m == m_minutes) return;
    m_minutes = m;
    if (m_server) {
        if (m > 0) { m_stopAt = QDateTime::currentMSecsSinceEpoch() + qint64(m) * 60000; m_stopTimer.start(m * 60000); }
        else m_stopTimer.stop();
    }
    emit changed();
}

QString RemoteDesktop::lanAddress()
{
    QString fallback;
    for (const QNetworkInterface &ni : QNetworkInterface::allInterfaces()) {
        if (!(ni.flags() & QNetworkInterface::IsUp) || !(ni.flags() & QNetworkInterface::IsRunning) || (ni.flags() & QNetworkInterface::IsLoopBack))
            continue;
        for (const QNetworkAddressEntry &e : ni.addressEntries()) {
            const QHostAddress a = e.ip();
            if (a.protocol() != QAbstractSocket::IPv4Protocol) continue;
            const quint32 v = a.toIPv4Address();
            const bool priv = (v >> 24) == 10 || (v >> 20) == 0xAC1 || (v >> 16) == 0xC0A8;
            if (priv) return a.toString();
            if (fallback.isEmpty()) fallback = a.toString();
        }
    }
    return fallback.isEmpty() ? QStringLiteral("127.0.0.1") : fallback;
}

void RemoteDesktop::fail(const QString &why)
{
    m_error = why;
    stop();
    m_error = why;   // stop() clears state but the message must survive
    emit changed();
}

// Self-signed certificate, kept between sessions so the fingerprint stays the same. It is regenerated when the
// PC's address is not covered any more.
bool RemoteDesktop::prepareCertificate()
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation) + QStringLiteral("/remote");
    QDir().mkpath(dir);
    QFile::setPermissions(dir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
    const QString certPath = dir + QStringLiteral("/cert.pem"), keyPath = dir + QStringLiteral("/key.pem"), ipsPath = dir + QStringLiteral("/ips.txt");
    const QString ip = lanAddress();

    QString known;
    if (QFile f(ipsPath); f.open(QIODevice::ReadOnly)) known = QString::fromUtf8(f.readAll());
    const bool fresh = QFileInfo::exists(certPath) && QFileInfo::exists(keyPath) && known.split('\n').contains(ip)
                       && QFileInfo(certPath).lastModified().daysTo(QDateTime::currentDateTime()) < 700;
    if (!fresh) {
        const QString openssl = QStandardPaths::findExecutable(QStringLiteral("openssl"));
        if (openssl.isEmpty()) { m_error = QStringLiteral("openssl is needed once to create the certificate."); return false; }
        QStringList sans{QStringLiteral("DNS:localhost"), QStringLiteral("IP:127.0.0.1"), QStringLiteral("IP:") + ip};
        QProcess p;
        p.start(openssl, {QStringLiteral("req"), QStringLiteral("-x509"), QStringLiteral("-newkey"), QStringLiteral("ec"),
                          QStringLiteral("-pkeyopt"), QStringLiteral("ec_paramgen_curve:prime256v1"), QStringLiteral("-nodes"),
                          QStringLiteral("-keyout"), keyPath, QStringLiteral("-out"), certPath, QStringLiteral("-days"), QStringLiteral("825"),
                          QStringLiteral("-subj"), QStringLiteral("/CN=MRX Connect"), QStringLiteral("-addext"), QStringLiteral("subjectAltName=") + sans.join(',')});
        if (!p.waitForFinished(15000) || p.exitCode() != 0) {   // runs once, off the hot path, on first use only
            m_error = QStringLiteral("Could not create the certificate: ") + QString::fromLocal8Bit(p.readAllStandardError()).left(160);
            return false;
        }
        QFile::setPermissions(keyPath, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        QFile f(ipsPath);
        if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) f.write((QStringList{QStringLiteral("127.0.0.1"), ip}).join('\n').toUtf8());
    }
    const QList<QSslCertificate> certs = QSslCertificate::fromPath(certPath);
    QFile kf(keyPath);
    if (certs.isEmpty() || !kf.open(QIODevice::ReadOnly)) { m_error = QStringLiteral("The certificate could not be read."); return false; }
    m_cert = certs.first();
    m_key = QSslKey(&kf, QSsl::Ec, QSsl::Pem);
    if (m_key.isNull()) { m_error = QStringLiteral("The certificate key could not be read."); return false; }
    m_fingerprint = QString::fromLatin1(m_cert.digest(QCryptographicHash::Sha256).toHex(':')).toUpper();
    return true;
}

void RemoteDesktop::start()
{
    if (m_server || m_starting) return;
    m_error.clear();
    if (QGuiApplication::platformName().startsWith(QLatin1String("wayland"))) { fail(QStringLiteral("Remote desktop needs an X11 session; this app is running on Wayland.")); return; }
    if (!QSslSocket::supportsSsl()) { fail(QStringLiteral("This Qt build has no TLS support.")); return; }
    if (!x11vncFound()) { fail(QStringLiteral("x11vnc is not installed.")); return; }
    const QString display = qEnvironmentVariable("DISPLAY");
    if (display.isEmpty()) { fail(QStringLiteral("No X display found (DISPLAY is not set).")); return; }
    if (!prepareCertificate()) { const QString e = m_error; fail(e); return; }

    m_starting = true;
    m_token = QString::fromLatin1(randomHex(16));
    m_password = randomPassword();
    emit changed();

    // Free localhost port for x11vnc.
    {
        QTcpServer probe;
        if (!probe.listen(QHostAddress::LocalHost, 0)) { fail(QStringLiteral("No free local port.")); return; }
        m_vncPort = probe.serverPort();
    }
    m_tmp = new QTemporaryDir;
    QFile pw(m_tmp->path() + QStringLiteral("/pw"));
    if (!pw.open(QIODevice::WriteOnly)) { fail(QStringLiteral("Could not prepare the session password.")); return; }
    pw.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    pw.write(m_password.toUtf8() + "\n");
    pw.close();

    QStringList args{QStringLiteral("-display"), display, QStringLiteral("-localhost"), QStringLiteral("-rfbport"), QString::number(m_vncPort),
                     QStringLiteral("-passwdfile"), pw.fileName(), QStringLiteral("-forever"), QStringLiteral("-shared"),
                     QStringLiteral("-noipv6"), QStringLiteral("-nolookup"), QStringLiteral("-quiet"), QStringLiteral("-noxrecord")};
    if (!m_control) args << QStringLiteral("-viewonly");
    if (!m_clipboard) args << QStringLiteral("-nosel");
    m_vnc = new QProcess(this);
    m_vnc->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_vnc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus) {
        if (m_vnc && (m_starting || m_server)) {
            const QString out = QString::fromLocal8Bit(m_vnc->readAll()).trimmed().right(180);
            fail(QStringLiteral("x11vnc stopped (code %1). %2").arg(code).arg(out));
        }
    });
    // If this app dies for any reason (crash, kill), the VNC server must die with it: the kernel sends SIGKILL.
    m_vnc->setChildProcessModifier([]() { prctl(PR_SET_PDEATHSIG, SIGKILL); });
    m_vnc->start(QStringLiteral("x11vnc"), args);
    waitForVnc(60);
}

// Poll (never block) until x11vnc accepts connections, then open the TLS side.
void RemoteDesktop::waitForVnc(int tries)
{
    if (!m_starting) return;
    auto *s = new QTcpSocket(this);
    connect(s, &QTcpSocket::connected, this, [this, s]() { s->deleteLater(); listen(); });
    connect(s, &QTcpSocket::errorOccurred, this, [this, s, tries]() {
        s->deleteLater();
        if (tries <= 0) { fail(QStringLiteral("x11vnc did not start in time.")); return; }
        QTimer::singleShot(150, this, [this, tries]() { waitForVnc(tries - 1); });
    });
    s->connectToHost(QHostAddress::LocalHost, quint16(m_vncPort));
}

void RemoteDesktop::listen()
{
    if (!m_starting) return;
    m_server = new QSslServer(this);
    QSslConfiguration conf = QSslConfiguration::defaultConfiguration();
    conf.setProtocol(QSsl::TlsV1_2OrLater);
    conf.setLocalCertificate(m_cert);
    conf.setPrivateKey(m_key);
    conf.setPeerVerifyMode(QSslSocket::VerifyNone);
    m_server->setSslConfiguration(conf);
    bool ok = false;
    for (int port = 8443; port < 8460 && !ok; ++port) ok = m_server->listen(QHostAddress::AnyIPv4, quint16(port));
    if (!ok) { fail(QStringLiteral("Could not open a port for the remote desktop.")); return; }
    m_port = m_server->serverPort();
    connect(m_server, &QTcpServer::pendingConnectionAvailable, this, &RemoteDesktop::onConnection);

    const QString host = lanAddress();
    m_url = QStringLiteral("https://%1:%2/%3/vnc.html?autoconnect=true&resize=scale&reconnect=true&path=%3/ws%4#password=%5")
                .arg(host).arg(m_port).arg(m_token).arg(m_control ? QString() : QStringLiteral("&view_only=true")).arg(m_password);
    m_starting = false;
    if (m_minutes > 0) { m_stopAt = QDateTime::currentMSecsSinceEpoch() + qint64(m_minutes) * 60000; m_stopTimer.start(m_minutes * 60000); }
    m_tick.start();
    emit changed();
}

void RemoteDesktop::stop()
{
    m_starting = false;
    m_stopTimer.stop();
    m_tick.stop();
    for (Client *c : m_clients.values()) drop(c);
    m_clients.clear();
    m_ws = 0;
    if (m_server) { m_server->close(); m_server->deleteLater(); m_server = nullptr; }
    if (m_vnc) {
        // Stopped without waiting: the window must not freeze while x11vnc shuts down.
        QProcess *p = m_vnc;
        m_vnc = nullptr;
        p->disconnect(this);
        connect(p, &QProcess::finished, p, &QObject::deleteLater);
        p->terminate();
        QTimer::singleShot(1500, p, [p]() { if (p->state() != QProcess::NotRunning) p->kill(); });
    }
    delete m_tmp;
    m_tmp = nullptr;
    m_url.clear(); m_token.clear(); m_password.clear();
    emit changed();
}

void RemoteDesktop::onConnection()
{
    while (m_server && m_server->hasPendingConnections()) {
        auto *tls = qobject_cast<QSslSocket *>(m_server->nextPendingConnection());
        if (!tls) continue;
        if (m_clients.size() >= kMaxSockets) { tls->abort(); tls->deleteLater(); continue; }
        auto *c = new Client;
        c->tls = tls;
        m_clients.insert(tls, c);
        connect(tls, &QSslSocket::readyRead, this, [this, c]() { onTlsData(c); });
        connect(tls, &QSslSocket::disconnected, this, [this, c]() { drop(c); });
        connect(tls, &QSslSocket::bytesWritten, this, [this, c]() { if (c->websocket) pump(c); });
        connect(tls, &QSslSocket::encryptedBytesWritten, this, [this, c]() { if (c->websocket) pump(c); });
        // A connection that never says anything useful is not worth keeping.
        QTimer::singleShot(15000, tls, [this, c, tls]() { if (m_clients.contains(tls) && !c->websocket) tls->abort(); });
    }
}

void RemoteDesktop::drop(Client *c)
{
    if (!c || !c->tls || !m_clients.contains(c->tls)) return;
    m_clients.remove(c->tls);
    if (c->websocket) { --m_ws; emit changed(); }
    if (c->vnc) { c->vnc->disconnect(this); c->vnc->abort(); c->vnc->deleteLater(); }
    c->tls->disconnect(this);
    c->tls->abort();
    c->tls->deleteLater();
    delete c;
}

void RemoteDesktop::onTlsData(Client *c)
{
    c->in += c->tls->readAll();
    if (c->websocket) handleFrames(c);
    else handleHttp(c);
}

void RemoteDesktop::respond(Client *c, int code, const QByteArray &type, const QByteArray &body, bool keepAlive)
{
    const char *text = code == 200 ? "OK" : code == 101 ? "Switching Protocols" : code == 403 ? "Forbidden" : code == 400 ? "Bad Request" : "Not Found";
    c->tls->write("HTTP/1.1 " + QByteArray::number(code) + " " + text + "\r\nContent-Type: " + type
                  + "\r\nContent-Length: " + QByteArray::number(body.size())
                  + "\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
                  + (keepAlive ? "Connection: keep-alive\r\n\r\n" : "Connection: close\r\n\r\n") + body);
    if (!keepAlive) c->tls->disconnectFromHost();
}

void RemoteDesktop::handleHttp(Client *c)
{
    for (;;) {
        const int end = c->in.indexOf("\r\n\r\n");
        if (end < 0) { if (c->in.size() > 16384) c->tls->abort(); return; }
        const QList<QByteArray> lines = c->in.left(end).split('\n');
        c->in.remove(0, end + 4);
        const QList<QByteArray> first = lines.value(0).trimmed().split(' ');
        QHash<QByteArray, QByteArray> h;
        for (int i = 1; i < lines.size(); ++i) {
            const int colon = lines[i].indexOf(':');
            if (colon > 0) h.insert(lines[i].left(colon).trimmed().toLower(), lines[i].mid(colon + 1).trimmed());
        }
        if (first.size() < 2 || first[0] != "GET") { respond(c, 400, "text/plain", "bad request", false); return; }

        QString path = QUrl::fromPercentEncoding(first[1]);
        const int q = path.indexOf('?');
        if (q >= 0) path = path.left(q);
        // Everything lives under /<token>/; anything else looks like nothing is here.
        const QString prefix = QLatin1Char('/') + m_token;
        if (m_token.isEmpty() || !(path == prefix || path.startsWith(prefix + QLatin1Char('/')))) { respond(c, 404, "text/plain", "not found", false); return; }
        QString rest = path.mid(prefix.size());
        if (rest.startsWith('/')) rest = rest.mid(1);

        if (rest == QLatin1String("ws")) { upgrade(c, h); return; }
        if (rest.isEmpty()) rest = QStringLiteral("vnc.html");
        if (rest.contains(QStringLiteral(".."))) { respond(c, 404, "text/plain", "not found", false); return; }
        QFile f(QStringLiteral(":/novnc/") + rest);
        if (!f.open(QIODevice::ReadOnly)) { respond(c, 404, "text/plain", "not found", h.value("connection").toLower() == "keep-alive"); return; }
        respond(c, 200, mime(rest), f.readAll(), h.value("connection").toLower() != "close");
    }
}

void RemoteDesktop::upgrade(Client *c, const QHash<QByteArray, QByteArray> &h)
{
    const QByteArray key = h.value("sec-websocket-key");
    if (h.value("upgrade").toLower() != "websocket" || key.isEmpty()) { respond(c, 400, "text/plain", "bad request", false); return; }
    // Refuse pages from other sites talking to this server: the Origin must be this very host:port.
    const QByteArray origin = h.value("origin");
    if (!origin.isEmpty() && QUrl::fromEncoded(origin).authority().toLatin1() != h.value("host")) {
        respond(c, 403, "text/plain", "forbidden", false);
        return;
    }
    if (m_ws >= kMaxViewers) { respond(c, 403, "text/plain", "too many viewers", false); return; }

    c->vnc = new QTcpSocket(this);
    c->vnc->setReadBufferSize(1 << 20);   // so a slow viewer pushes back on x11vnc
    connect(c->vnc, &QTcpSocket::readyRead, this, [this, c]() { pump(c); });
    connect(c->vnc, &QTcpSocket::disconnected, this, [this, c]() { if (m_clients.contains(c->tls)) { sendFrame(c, 0x8, QByteArray()); c->tls->disconnectFromHost(); } });
    c->vnc->connectToHost(QHostAddress::LocalHost, quint16(m_vncPort));

    const QByteArray accept = QCryptographicHash::hash(key + kGuid, QCryptographicHash::Sha1).toBase64();
    QByteArray resp = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n";
    if (h.value("sec-websocket-protocol").contains("binary")) resp += "Sec-WebSocket-Protocol: binary\r\n";
    c->tls->write(resp + "\r\n");
    c->websocket = true;
    ++m_ws;
    emit changed();
    if (!c->in.isEmpty()) handleFrames(c);
}

void RemoteDesktop::sendFrame(Client *c, int opcode, const QByteArray &payload)
{
    QByteArray head;
    head.append(char(0x80 | opcode));
    const qint64 n = payload.size();
    if (n < 126) head.append(char(n));
    else if (n < 65536) { head.append(char(126)); head.append(char(n >> 8)); head.append(char(n & 0xFF)); }
    else { head.append(char(127)); for (int i = 7; i >= 0; --i) head.append(char((n >> (8 * i)) & 0xFF)); }
    c->tls->write(head);
    c->tls->write(payload);
}

void RemoteDesktop::handleFrames(Client *c)
{
    while (c->in.size() >= 2) {
        const quint8 b0 = quint8(c->in[0]), b1 = quint8(c->in[1]);
        const bool fin = b0 & 0x80, masked = b1 & 0x80;
        const int op = b0 & 0x0F;
        quint64 len = b1 & 0x7F;
        int idx = 2;
        if (len == 126) {
            if (c->in.size() < 4) return;
            len = (quint64(quint8(c->in[2])) << 8) | quint8(c->in[3]);
            idx = 4;
        } else if (len == 127) {
            if (c->in.size() < 10) return;
            // RFC 6455 reserves the high bit; rejecting it before shifting also
            // prevents signed overflow and negative lengths in the old parser.
            if (quint8(c->in[2]) & 0x80) { c->tls->abort(); return; }
            len = 0;
            for (int i = 0; i < 8; ++i) len = (len << 8) | quint8(c->in[2 + i]);
            idx = 10;
        }
        if (!masked || len > quint64(kMaxFrame)) {
            c->tls->abort(); // clients must mask; oversized frames are an attack or a bug
            return;
        }
        const quint64 frameSize = quint64(idx) + 4 + len;
        if (quint64(c->in.size()) < frameSize) return;
        const QByteArray mask = c->in.mid(idx, 4);
        QByteArray payload = c->in.mid(idx + 4, int(len));
        for (int i = 0; i < payload.size(); ++i) payload[i] = payload[i] ^ mask[i & 3];
        c->in.remove(0, int(frameSize));

        if (op == 0x8) { sendFrame(c, 0x8, QByteArray()); c->tls->disconnectFromHost(); return; }
        if (op == 0x9) { sendFrame(c, 0xA, payload); continue; }
        if (op == 0xA) continue;
        if (op == 0x0 || op == 0x1 || op == 0x2) {
            c->message += payload;
            if (c->message.size() > kMaxFrame) { c->tls->abort(); return; }
            if (fin) {
                if (c->vnc && c->vnc->state() != QAbstractSocket::UnconnectedState) c->vnc->write(c->message);
                c->message.clear();
            }
        }
    }
}

// Move VNC bytes to the phone, but stop reading while the phone's connection is backed up.
void RemoteDesktop::pump(Client *c)
{
    if (!m_clients.contains(c->tls) || !c->vnc) return;
    // Encrypted bytes waiting for the network count too; most of a backlog sits there.
    while (c->tls->bytesToWrite() + c->tls->encryptedBytesToWrite() < (1 << 20) && c->vnc->bytesAvailable() > 0)
        sendFrame(c, 0x2, c->vnc->read(65536));
}
