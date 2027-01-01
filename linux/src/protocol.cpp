#include "protocol.h"
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QTextBoundaryFinder>

QJsonObject sessionUpdate(const Settings &s) {
    QJsonObject transcription{{"model", s.transcription}};
    if (s.transcription == "gpt-live-transcribe" || s.transcription == "gpt-transcribe")
        transcription["languages"] = QJsonArray{s.language};
    else
        transcription["language"] = s.language;
    if (s.transcription == "gpt-live-transcribe" || s.transcription == "gpt-realtime-whisper")
        transcription["delay"] = s.delay;
    QJsonObject input{
        {"format", QJsonObject{{"type", "audio/pcm"}, {"rate", Turn::sampleRate}}},
        {"transcription", transcription}, {"turn_detection", QJsonValue::Null}};
    QJsonObject session{{"type", "transcription"}, {"audio", QJsonObject{{"input", input}}}};
    return {{"type", "session.update"}, {"session", session}};
}

bool Turn::append(const QByteArray &audio) {
    if (ended || committed || audio.size() % 2 || buffer.size() + audio.size() > maxBuffered)
        return false;
    buffer.append(audio);
    return true;
}

QList<QJsonObject> Turn::flush(bool released) {
    QList<QJsonObject> events;
    if (!configured || ended || committed) return events;
    for (qsizetype i = 0; i < buffer.size(); i += 4800) {
        events.append(QJsonObject{{"type", "input_audio_buffer.append"},
                     {"audio", QString::fromLatin1(buffer.mid(i, 4800).toBase64())}});
        sent = true;
    }
    buffer.clear();
    if (released && sent) {
        events.append(QJsonObject{{"type", "input_audio_buffer.commit"}});
        committed = true;
    }
    return events;
}

Turn::Result Turn::receive(const QJsonObject &event) {
    if (ended) return Waiting;
    const auto type = event["type"].toString();
    const auto id = event["item_id"].toString();
    if (type == "error") {
        ended = true;
        return Failed;
    }
    if (type == "session.updated") configured = true;
    if (id.isEmpty() || (!item.isEmpty() && item != id)) return Waiting;
    if (type == "input_audio_buffer.committed" && committed) {
        item = id;
    } else if (type == "conversation.item.input_audio_transcription.delta") {
        last = id;
        deltas[id] += event["delta"].toString();
        return Partial;
    } else if (type == "conversation.item.input_audio_transcription.completed") {
        completed[id] = event["transcript"].toString();
    } else if (type == "conversation.item.input_audio_transcription.failed") {
        failed.insert(id);
    }
    if (!item.isEmpty() && (completed.contains(item) || failed.contains(item))) {
        ended = true;
        return failed.contains(item) ? Failed : Complete;
    }
    return Waiting;
}

QString Turn::draft() const {
    if (!item.isEmpty() && completed.contains(item)) return completed.value(item);
    return deltas.value(item.isEmpty() ? last : item);
}

QJsonObject cleanupPayload(const Settings &s, const QString &raw) {
    const auto text = raw.trimmed();
    QTextBoundaryFinder finder(QTextBoundaryFinder::Grapheme, text);
    int count = 0;
    while (finder.toNextBoundary() >= 0) ++count;
    const char *prompt = R"(Clean up the following result of speech to text transcription. Make appropriate edits to remove disfluencies, awkward spoken flaws, replace dictated punctuation with the appropriate keyboard punctuation, etc. The result should preserve the original intent and wording as much as possible while formatting it as if it were typed on the keyboard.

Return only the cleaned text, with no explanation, no markdown, and no surrounding quotes.)";
    return {{"model", s.cleanup}, {"instructions", prompt}, {"input", text},
            {"reasoning", QJsonObject{{"effort", s.effort}}}, {"store", false},
            {"max_output_tokens", s.outputTokens > 0 ? s.outputTokens : 1024 + 2 * (count / 3)},
            {"service_tier", s.tier}};
}

QString cleanupText(const QJsonObject &response) {
    if (response["status"] != "completed" || response["error"].isObject() ||
        response["incomplete_details"].isObject()) return {};
    QString text = response["output_text"].toString().trimmed();
    if (!text.isEmpty()) return text;
    for (const auto &value : response["output"].toArray()) {
        auto item = value.toObject();
        if (item["type"] != "message" || item["phase"] == "commentary") continue;
        if (item.contains("status") && item["status"] != "completed") return {};
        for (const auto &content : item["content"].toArray()) {
            auto part = content.toObject();
            if (part["type"] == "refusal") return {};
            if (part["type"] == "output_text") text += part["text"].toString();
        }
    }
    return text.trimmed();
}

bool retryable(int status, QNetworkReply::NetworkError error, bool timeout) {
    if (status >= 400 && status < 500) return false;
    if (timeout) return true;
    if (error == QNetworkReply::OperationCanceledError) return false;
    return (status >= 500 && status < 600) || error == QNetworkReply::TimeoutError ||
           error == QNetworkReply::RemoteHostClosedError || error == QNetworkReply::ConnectionRefusedError;
}

QString redact(QString text, const QString &secret) {
    if (!secret.isEmpty()) text.replace(secret, "[REDACTED]");
    return text;
}

QString reportDirectory() {
    auto base = qEnvironmentVariable("XDG_STATE_HOME");
    if (!QDir::isAbsolutePath(base)) base = QDir::homePath() + "/.local/state";
    return base + "/better-dictation/cleanup";
}

bool saveReport(const QString &path, const QString &report) {
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly,
                   QFileDevice::ReadOwner | QFileDevice::WriteOwner)) return false;
    auto data = report.toUtf8();
    return file.write(data) == data.size() && file.flush();
}
