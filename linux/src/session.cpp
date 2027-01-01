#include "session.h"
#include "gesture.h"
#include <QJsonDocument>
#include <QNetworkRequest>

Session::Session(QObject *parent, Settings settings, QString key)
    : Session(parent, std::move(settings), std::move(key), Backend{}) {}

Session::Session(QObject *parent, Settings settings, QString key, Backend services)
    : QObject(parent), services(std::move(services)), settings(std::move(settings)), key(std::move(key)) {}

void Session::start() {
    if (!services.capture) {
        audio = std::make_unique<Audio>();
        services.capture = [this](bool stop, bool &failed) { return audio->take(stop, failed); };
    }
    connect(&socket, &QWebSocket::connected, this, [this] { send(sessionUpdate(settings)); });
    connect(&socket, &QWebSocket::textMessageReceived, this, [this](const QString &message) {
        if (stopped) return;
        auto event = QJsonDocument::fromJson(message.toUtf8()).object();
        switch (turn.receive(event)) {
        case Turn::Partial: partial(turn.draft()); break;
        case Turn::Complete: complete(); break;
        case Turn::Failed: complete("Transcription failed. Check your key and settings."); break;
        case Turn::Waiting:
            if (event["type"] == "session.updated") {
                if (!released) deadline.stop();
                flush();
            }
            break;
        }
    });
    connect(&socket, &QWebSocket::disconnected, this, [this] { complete("Connection lost"); });
    connect(&socket, qOverload<QAbstractSocket::SocketError>(&QWebSocket::error),
            this, [this] { complete("Could not connect to transcription"); });
    connect(&pump, &QTimer::timeout, this, [this] { flush(); });
    deadline.setSingleShot(true);
    connect(&deadline, &QTimer::timeout, this, [this] { complete("Transcription timed out"); });
    deadline.start(10000);
    // Capture immediately, but don't open a connection for an accidental chord.
    QTimer::singleShot(Gesture::holdGuard, Qt::PreciseTimer, this, [this] {
        if (stopped) return;
        QNetworkRequest request(services.realtime);
        request.setRawHeader("Authorization", "Bearer " + key.toUtf8());
        socket.open(request);
        if (!released) pump.start(40);
        flush();
    });
}

void Session::send(const QJsonObject &event) {
    if (!stopped)
        socket.sendTextMessage(QString::fromUtf8(QJsonDocument(event).toJson(QJsonDocument::Compact)));
}

void Session::flush() {
    if (stopped) return;
    if (services.capture) {
        bool failed = false;
        auto bytes = services.capture(released, failed);
        if (released) services.capture = {};
        if (failed) return complete("Microphone unavailable or disconnected");
        if (!turn.append(bytes) || socket.bytesToWrite() > Turn::maxBuffered * 2)
            return complete("Audio queue full");
    }
    if (released && turn.empty()) return complete("No microphone audio captured");
    for (const auto &event : turn.flush(released)) send(event);
}

void Session::release() {
    if (released || stopped) return;
    released = true;
    pump.stop();
    deadline.start(10000);
    flush();
    audio.reset();
}

void Session::complete(const QString &error) {
    if (stopped) return;
    stopped = true;
    deadline.stop();
    pump.stop();
    audio.reset();
    socket.abort();
    if (error.isEmpty()) final(turn.draft().trimmed());
    else failure(error, turn.draft().trimmed());
}

void Session::cancel() {
    stopped = canceled = true;
    audio.reset();
    pump.stop();
    deadline.stop();
    socket.abort();
    if (reply) reply->abort();
    deleteLater();
}

void Session::cleanup(const QString &raw) {
    payload = cleanupPayload(settings, raw);
    request(1);
}

void Session::request(int attempt) {
    QNetworkRequest req(services.responses);
    req.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
    req.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    req.setTransferTimeout(30000);
    auto *pending = network.post(req, QJsonDocument(payload).toJson(QJsonDocument::Compact));
    reply = pending;
    QTimer::singleShot(settings.tier == "flex" ? 120000 : 60000, pending, [pending] {
        if (!pending->isFinished()) {
            pending->setProperty("timedOut", true);
            pending->abort();
        }
    });
    connect(pending, &QNetworkReply::finished, this, [this, pending, attempt] {
        pending->deleteLater();
        if (canceled) return;
        int status = pending->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        auto error = pending->error();
        // Qt 6.4 reports transfer inactivity as OperationCanceledError.
        // Explicit cancellation already returned above.
        bool timeout = pending->property("timedOut").toBool() ||
                       error == QNetworkReply::OperationCanceledError ||
                       error == QNetworkReply::TimeoutError;
        if (attempt == 1 && retryable(status, error, timeout)) return request(2);
        auto bytes = pending->isOpen() ? pending->readAll() : QByteArray{};
        auto result = QJsonDocument::fromJson(bytes).object();
        QString text;
        if (status >= 200 && status < 300 && error == QNetworkReply::NoError)
            text = cleanupText(result);
        QJsonObject record{{"status", status}, {"attempts", attempt}, {"request", payload},
            {"requested_tier", settings.tier}, {"returned_tier", result.value("service_tier")},
            {"response", result.isEmpty() ? QJsonValue(QString::fromUtf8(bytes)) : QJsonValue(result)},
            {"parsed_output", text}, {"raw_fallback", text.isEmpty()},
            {"network_error", int(error)}, {"timed_out", timeout}};
        cleaned(text, redact(QString::fromUtf8(QJsonDocument(record).toJson()), key));
    });
}
