#pragma once
#include "settings.h"
#include <QJsonObject>
#include <QMap>
#include <QNetworkReply>
#include <QSet>

QJsonObject sessionUpdate(const Settings &s);
QJsonObject cleanupPayload(const Settings &s, const QString &raw);
QString cleanupText(const QJsonObject &response);
bool retryable(int status, QNetworkReply::NetworkError error, bool timeout);
QString redact(QString text, const QString &secret);
bool saveReport(const QString &path, const QString &report);
QString reportDirectory();

class Turn {
public:
    static constexpr int sampleRate = 24000;
    static constexpr int bytesPerSecond = sampleRate * 2;
    static constexpr int maxBuffered = bytesPerSecond * 15;
    enum Result { Waiting, Partial, Complete, Failed };
    Result receive(const QJsonObject &event);
    bool append(const QByteArray &audio);
    QList<QJsonObject> flush(bool released);
    QString draft() const;
    bool empty() const { return !sent && buffer.isEmpty(); }
    bool ready() const { return configured; }
private:
    bool configured = false, sent = false, committed = false, ended = false;
    QByteArray buffer;
    QString item, last;
    QMap<QString, QString> deltas;
    QMap<QString, QString> completed;
    QSet<QString> failed;
};
