#pragma once

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

// The Essential Space assistant. It talks to one provider the person chose:
// a local Ollama server, any OpenAI-compatible endpoint (OpenAI, Groq,
// OpenRouter, LM Studio ...) or Anthropic. Nothing is sent until a question
// is asked. Settings, including the key, live in one file readable only by
// the person (mode 0600) under ~/.local/share/mrx; the key is never logged
// and never handed back to QML once saved.
class AiClient final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool configured READ configured NOTIFY settingsChanged)
    Q_PROPERTY(QVariantList history READ history NOTIFY historyChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QString provider READ provider NOTIFY settingsChanged)
    Q_PROPERTY(QString model READ model NOTIFY settingsChanged)
    Q_PROPERTY(QString baseUrl READ baseUrl NOTIFY settingsChanged)
    Q_PROPERTY(bool hasKey READ hasKey NOTIFY settingsChanged)
    Q_PROPERTY(QStringList localModels READ localModels NOTIFY localModelsChanged)

public:
    explicit AiClient(QObject *parent = nullptr) : QObject(parent) { load(); }

    bool busy() const { return reply_ != nullptr; }
    bool configured() const {
        if (model_.isEmpty())
            return false;
        return provider_ == QLatin1String("ollama") || !key_.isEmpty();
    }
    QVariantList history() const { return history_; }
    QString error() const { return error_; }
    QString provider() const { return provider_; }
    QString model() const { return model_; }
    QString baseUrl() const { return baseUrl_; }
    bool hasKey() const { return !key_.isEmpty(); }
    QStringList localModels() const { return localModels_; }

    // An empty key keeps the one already saved.
    Q_INVOKABLE void save(const QString &provider, const QString &model, const QString &baseUrl, const QString &key) {
        static const QStringList known{QStringLiteral("ollama"), QStringLiteral("openai"), QStringLiteral("anthropic")};
        if (!known.contains(provider))
            return;
        if (provider != provider_)
            key_.clear();
        provider_ = provider;
        model_ = model.trimmed().left(120);
        baseUrl_ = baseUrl.trimmed().left(300);
        if (!key.trimmed().isEmpty())
            key_ = key.trimmed().left(300);
        store();
        setError(QString());
        emit settingsChanged();
    }
    Q_INVOKABLE QString defaultBase(const QString &provider) const {
        if (provider == QLatin1String("ollama"))
            return QStringLiteral("http://127.0.0.1:11434");
        if (provider == QLatin1String("anthropic"))
            return QStringLiteral("https://api.anthropic.com");
        return QStringLiteral("https://api.openai.com/v1");
    }
    Q_INVOKABLE void forgetKey() {
        key_.clear();
        store();
        emit settingsChanged();
    }
    Q_INVOKABLE void clear() {
        history_.clear();
        setError(QString());
        emit historyChanged();
    }
    Q_INVOKABLE void cancel() {
        if (reply_)
            reply_->abort();
    }

    // Models a local Ollama server has pulled.
    Q_INVOKABLE void refreshLocalModels() {
        QNetworkRequest req(QUrl(endpointBase(QStringLiteral("ollama")) + QStringLiteral("/api/tags")));
        req.setTransferTimeout(4000);
        QNetworkReply *r = nam_.get(req);
        connect(r, &QNetworkReply::finished, this, [this, r] {
            QStringList names;
            if (r->error() == QNetworkReply::NoError) {
                const QJsonArray arr = QJsonDocument::fromJson(r->read(1 << 20)).object().value(QStringLiteral("models")).toArray();
                for (const QJsonValue &v : arr)
                    names << v.toObject().value(QStringLiteral("name")).toString();
            }
            localModels_ = names;
            emit localModelsChanged();
            r->deleteLater();
        });
    }

    // Used by the Build tab: a one-shot question whose answer is returned by
    // signal instead of being added to the chat.
    Q_INVOKABLE void ask(const QString &prompt) { send(prompt.trimmed().left(4000), true); }
    Q_INVOKABLE void suggest(const QString &prompt) { send(prompt.trimmed().left(1000), false); }

signals:
    void busyChanged();
    void settingsChanged();
    void historyChanged();
    void errorChanged();
    void localModelsChanged();
    void suggestion(const QString &text);

private:
    QString endpointBase(const QString &provider) const {
        QString base = (provider == provider_ && !baseUrl_.isEmpty()) ? baseUrl_ : defaultBase(provider);
        while (base.endsWith(QLatin1Char('/')))
            base.chop(1);
        return base;
    }
    void setError(const QString &text) {
        if (error_ != text) {
            error_ = text;
            emit errorChanged();
        }
    }

    void send(const QString &prompt, bool chat) {
        if (prompt.isEmpty() || reply_)
            return;
        if (!configured()) {
            setError(QStringLiteral("Pick a provider and model in the AI settings first."));
            return;
        }
        setError(QString());
        QJsonArray messages;
        if (chat) {
            history_.append(QVariantMap{{QStringLiteral("role"), QStringLiteral("user")}, {QStringLiteral("text"), prompt}});
            emit historyChanged();
            // The last few turns are enough context.
            const int from = qMax(0, int(history_.size()) - 12);
            for (int i = from; i < history_.size(); ++i) {
                const QVariantMap m = history_.at(i).toMap();
                messages.append(QJsonObject{{QStringLiteral("role"), m.value(QStringLiteral("role")).toString()},
                                            {QStringLiteral("content"), m.value(QStringLiteral("text")).toString()}});
            }
        } else {
            messages.append(QJsonObject{{QStringLiteral("role"), QStringLiteral("user")}, {QStringLiteral("content"), prompt}});
        }

        QNetworkRequest req;
        QJsonObject body;
        const QString base = endpointBase(provider_);
        if (provider_ == QLatin1String("ollama")) {
            req.setUrl(QUrl(base + QStringLiteral("/api/chat")));
            body = {{QStringLiteral("model"), model_}, {QStringLiteral("messages"), messages}, {QStringLiteral("stream"), false}};
        } else if (provider_ == QLatin1String("anthropic")) {
            req.setUrl(QUrl(base + QStringLiteral("/v1/messages")));
            req.setRawHeader("x-api-key", key_.toUtf8());
            req.setRawHeader("anthropic-version", "2023-06-01");
            body = {{QStringLiteral("model"), model_}, {QStringLiteral("max_tokens"), 1024}, {QStringLiteral("messages"), messages}};
        } else {
            req.setUrl(QUrl(base + QStringLiteral("/chat/completions")));
            req.setRawHeader("Authorization", "Bearer " + key_.toUtf8());
            body = {{QStringLiteral("model"), model_}, {QStringLiteral("messages"), messages}};
        }
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        req.setTransferTimeout(provider_ == QLatin1String("ollama") ? 180000 : 60000);
        reply_ = nam_.post(req, QJsonDocument(body).toJson(QJsonDocument::Compact));
        emit busyChanged();
        connect(reply_, &QNetworkReply::finished, this, [this, chat] {
            QNetworkReply *r = reply_;
            reply_ = nullptr;
            const QByteArray raw = r->read(4 << 20);
            const QJsonObject obj = QJsonDocument::fromJson(raw).object();
            QString text;
            if (provider_ == QLatin1String("ollama"))
                text = obj.value(QStringLiteral("message")).toObject().value(QStringLiteral("content")).toString();
            else if (provider_ == QLatin1String("anthropic"))
                text = obj.value(QStringLiteral("content")).toArray().first().toObject().value(QStringLiteral("text")).toString();
            else
                text = obj.value(QStringLiteral("choices")).toArray().first().toObject()
                           .value(QStringLiteral("message")).toObject().value(QStringLiteral("content")).toString();
            if (r->error() != QNetworkReply::NoError || text.isEmpty()) {
                QString why = obj.value(QStringLiteral("error")).isObject()
                                  ? obj.value(QStringLiteral("error")).toObject().value(QStringLiteral("message")).toString()
                                  : obj.value(QStringLiteral("error")).toString();
                if (why.isEmpty())
                    why = r->error() == QNetworkReply::OperationCanceledError ? QStringLiteral("Cancelled.")
                          : r->error() == QNetworkReply::NoError ? QStringLiteral("The model sent an empty answer.")
                                                                  : r->errorString();
                setError(why.left(300));
            } else if (chat) {
                history_.append(QVariantMap{{QStringLiteral("role"), QStringLiteral("assistant")}, {QStringLiteral("text"), text.trimmed()}});
                emit historyChanged();
            } else {
                emit suggestion(text.trimmed());
            }
            emit busyChanged();
            r->deleteLater();
        });
    }

    static QString filePath() {
        QString home = qEnvironmentVariable("XDG_DATA_HOME");
        if (home.isEmpty())
            home = QDir::homePath() + QStringLiteral("/.local/share");
        return home + QStringLiteral("/mrx/ai.json");
    }
    void load() {
        QFile f(filePath());
        if (!f.open(QIODevice::ReadOnly))
            return;
        const QJsonObject o = QJsonDocument::fromJson(f.read(64 * 1024)).object();
        provider_ = o.value(QStringLiteral("provider")).toString(QStringLiteral("ollama"));
        model_ = o.value(QStringLiteral("model")).toString();
        baseUrl_ = o.value(QStringLiteral("baseUrl")).toString();
        key_ = o.value(QStringLiteral("key")).toString();
    }
    void store() const {
        QDir().mkpath(QFileInfo(filePath()).absolutePath());
        QSaveFile f(filePath());
        f.setDirectWriteFallback(false);
        if (!f.open(QIODevice::WriteOnly))
            return;
        f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        f.write(QJsonDocument(QJsonObject{{QStringLiteral("provider"), provider_}, {QStringLiteral("model"), model_},
                                          {QStringLiteral("baseUrl"), baseUrl_}, {QStringLiteral("key"), key_}})
                    .toJson(QJsonDocument::Compact));
        f.commit();
    }

    QNetworkAccessManager nam_;
    QNetworkReply *reply_ = nullptr;
    QString provider_ = QStringLiteral("ollama");
    QString model_;
    QString baseUrl_;
    QString key_;
    QString error_;
    QVariantList history_;
    QStringList localModels_;
};
