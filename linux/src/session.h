#pragma once
#include "audio.h"
#include "protocol.h"
#include <QNetworkAccessManager>
#include <QPointer>
#include <QTimer>
#include <QWebSocket>
#include <functional>

class Session : public QObject {
public:
    struct Backend {
        QUrl realtime{"wss://api.openai.com/v1/realtime?intent=transcription"};
        QUrl responses{"https://api.openai.com/v1/responses"};
        std::function<QByteArray(bool, bool &)> capture;
    };
    Session(QObject *parent, Settings settings, QString key);
    Session(QObject *parent, Settings settings, QString key, Backend services);
    void start();
    void release();
    void cancel();
    void cleanup(const QString &raw);
    std::function<void(QString)> partial, final;
    std::function<void(QString, QString)> failure;
    std::function<void(QString, QString)> cleaned;

private:
    Backend services;
    Settings settings;
    QString key;
    QWebSocket socket;
    QNetworkAccessManager network;
    QPointer<QNetworkReply> reply;
    QTimer pump, deadline;
    std::unique_ptr<Audio> audio;
    Turn turn;
    bool released = false, stopped = false, canceled = false;
    QJsonObject payload;
    void send(const QJsonObject &event);
    void flush();
    void complete(const QString &error = {});
    void request(int attempt);
};
