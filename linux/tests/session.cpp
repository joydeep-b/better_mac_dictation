#include "session.h"
#include <QCoreApplication>
#include <QJsonDocument>
#include <QTcpServer>
#include <QTcpSocket>
#include <QWebSocketServer>

// An isolated server exercises Qt's actual WebSocket framing, HTTP handling
// and cancellation. No user configuration, keyring or audio device is read.
#define CHECK(e) do { if (!(e)) qFatal("Failed at line %d: %s", __LINE__, #e); } while (0)

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QWebSocketServer ws("test", QWebSocketServer::NonSecureMode);
    QTcpServer http;
    CHECK(ws.listen(QHostAddress::LocalHost));
    CHECK(http.listen(QHostAddress::LocalHost));
    int connections = 0, commits = 0, requests = 0, finals = 0;
    bool released = false, acknowledged = false, partial = false;
    QByteArray captured(9600, 'a'), received;

    Session::Backend backend;
    backend.realtime = QUrl(QString("ws://127.0.0.1:%1").arg(ws.serverPort()));
    backend.responses = QUrl(QString("http://127.0.0.1:%1").arg(http.serverPort()));
    backend.capture = [&](bool stop, bool &) {
        released = stop;
        return std::exchange(captured, {});
    };
    auto *session = new Session(&app, {}, "synthetic-token", backend);
    QObject::connect(&ws, &QWebSocketServer::newConnection, &app, [&] {
        ++connections;
        auto *client = ws.nextPendingConnection();
        client->setParent(&ws);
        QObject::connect(client, &QWebSocket::textMessageReceived, &app, [&, client](const QString &message) {
            auto event = QJsonDocument::fromJson(message.toUtf8()).object();
            if (event["type"] == "session.update") {
                CHECK(event == sessionUpdate({}));
                QTimer::singleShot(150, client, [&, client] {
                    acknowledged = true;
                    client->sendTextMessage(R"({"type":"session.updated"})");
                });
            } else if (event["type"] == "input_audio_buffer.append") {
                CHECK(acknowledged);
                received += QByteArray::fromBase64(event["audio"].toString().toLatin1());
            } else if (event["type"] == "input_audio_buffer.commit") {
                CHECK(released);
                CHECK(received == QByteArray(9600, 'a'));
                ++commits;
                client->sendTextMessage(R"({"type":"input_audio_buffer.committed","item_id":"1"})");
                client->sendTextMessage(R"({"type":"conversation.item.input_audio_transcription.delta","item_id":"1","delta":"part"})");
                QTimer::singleShot(1000, client, [client] {
                    client->sendTextMessage(R"({"type":"conversation.item.input_audio_transcription.completed","item_id":"1","transcript":"final"})");
                });
            } else qFatal("Unexpected event");
        });
    });
    QObject::connect(&http, &QTcpServer::newConnection, &app, [&] {
        auto *client = http.nextPendingConnection();
        QObject::connect(client, &QTcpSocket::readyRead, client, [&, client, data = QByteArray{}]() mutable {
            data += client->readAll();
            int end = data.indexOf("\r\n\r\n");
            if (end < 0) return;
            int size = 0;
            for (auto line : data.first(end).split('\n'))
                if (line.toLower().startsWith("content-length:")) size = line.mid(15).trimmed().toInt();
            if (data.size() < end + 4 + size) return;
            auto body = QJsonDocument::fromJson(data.mid(end + 4)).object();
            CHECK(body == cleanupPayload({}, "final"));
            ++requests;
            if (requests == 1) {
                client->write("HTTP/1.1 503 Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            } else {
                QByteArray result = R"({"status":"completed","output_text":"Final.","echo":"synthetic-token","service_tier":"default"})";
                client->write("HTTP/1.1 200 OK\r\nContent-Length: " + QByteArray::number(result.size()) +
                              "\r\nConnection: close\r\n\r\n" + result);
            }
            client->disconnectFromHost();
        });
    });
    session->failure = [](QString, QString) { qFatal("Unexpected transcription failure"); };
    session->partial = [&](QString text) { partial = text == "part"; };
    session->final = [&](QString text) {
        ++finals;
        CHECK(text == "final");
        session->cleanup(text);
    };
    session->cleaned = [&](QString text, QString record) {
        CHECK(text == "Final.");
        CHECK(!record.contains("synthetic-token"));
        CHECK(QJsonDocument::fromJson(record.toUtf8()).object()["returned_tier"] == "default");
        session->cancel();
        auto *canceled = new Session(&app, {}, "synthetic-token", backend);
        canceled->start();
        canceled->cancel();
        QTimer::singleShot(350, &app, &QCoreApplication::quit);
    };
    session->start();
    QTimer::singleShot(220, session, &Session::release);
    app.exec();
    CHECK(connections == 1 && commits == 1 && finals == 1 && requests == 2 && partial);
}
