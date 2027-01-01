#include "protocol.h"
#include <QFile>
#include <QJsonArray>
#include <QTemporaryDir>
#include <iostream>
#include <sys/stat.h>

#define CHECK(e) do { if (!(e)) { std::cerr << "Failure at line " << __LINE__ << ": " #e "\n"; return 1; } } while (0)

int main() {
    Settings defaults;
    auto input = sessionUpdate(defaults)["session"].toObject()["audio"].toObject()["input"].toObject();
    CHECK(input["turn_detection"].isNull());
    CHECK(input["format"].toObject()["rate"] == 24000);
    auto config = input["transcription"].toObject();
    CHECK(config["model"] == "gpt-live-transcribe");
    CHECK(!config.contains("language") && config["languages"].toArray() == QJsonArray{"en"});
    CHECK(config["delay"] == "low");
    Turn t;
    CHECK(t.append(QByteArray("abcdef")));
    CHECK(t.flush(true).isEmpty());
    t.receive({{"type", "session.updated"}});
    CHECK(t.append("gh"));
    auto events = t.flush(true);
    CHECK(events.size() == 2);
    CHECK(QByteArray::fromBase64(
        events.first()["audio"].toString().toLatin1()) == "abcdefgh");
    CHECK(events.last()["type"] == "input_audio_buffer.commit");
    CHECK(t.flush(true).isEmpty());
    CHECK(!t.append("ij"));
    const QString prefix = "conversation.item.input_audio_transcription.";
    QJsonObject ack{{"type", "input_audio_buffer.committed"}, {"item_id", "a"}};
    QJsonObject done{{"type", prefix + "completed"}, {"item_id", "a"}, {"transcript", "final"}};
    CHECK(t.receive({{"type", prefix + "delta"}, {"item_id", "a"}, {"delta", "partial"}}) == Turn::Partial);
    CHECK(t.draft() == "partial");
    CHECK(t.receive(done) == Turn::Waiting);
    CHECK(t.receive(ack) == Turn::Complete);
    CHECK(t.draft() == "final");
    CHECK(t.receive(done) == Turn::Waiting);
    Turn second;
    second.receive({{"type", "session.updated"}});
    CHECK(second.flush(true).isEmpty());
    CHECK(!second.append("a"));
    CHECK(!second.append(QByteArray(Turn::maxBuffered + 2, 0)));
    CHECK(second.append("ab"));
    CHECK(second.flush(false).size() == 1);
    CHECK(second.flush(true).size() == 1);
    CHECK(second.receive(ack) == Turn::Waiting);
    CHECK(second.receive({{"type", prefix + "completed"}, {"item_id", "b"}, {"transcript", "wrong"}}) == Turn::Waiting);
    CHECK(second.receive(done) == Turn::Complete);
    CHECK(second.draft() == "final");
    auto payload = cleanupPayload(defaults, "  a🌍b  ");
    CHECK(payload["input"] == "a🌍b");
    CHECK(payload["max_output_tokens"] == 1026);
    CHECK(payload["model"] == "gpt-5.6-sol");
    CHECK(payload["reasoning"].toObject()["effort"] == "low");
    CHECK(payload["service_tier"] == "priority");
    QFile swift("Sources/BetterMacDictation/TranscriptCleaner.swift");
    CHECK(swift.open(QIODevice::ReadOnly));
    QString normalized;
    for (auto line : QString::fromUtf8(swift.readAll()).split('\n'))
        normalized += line.trimmed() + "\n";
    CHECK(normalized.contains(payload["instructions"].toString()));
    CHECK(cleanupText({{"status", "incomplete"}, {"output_text", "truncated"}}).isEmpty());
    CHECK(cleanupText({{"status", "completed"}, {"output_text", " OK "}}) == "OK");
    QJsonObject part{{"type", "output_text"}, {"text", "clean"}};
    QJsonObject message{{"type", "message"}, {"content", QJsonArray{part}}};
    CHECK(cleanupText({{"status", "completed"}, {"output", QJsonArray{message}}}) == "clean");
    CHECK(!retryable(429, QNetworkReply::UnknownContentError, false));
    CHECK(!retryable(0, QNetworkReply::OperationCanceledError, false));
    CHECK(retryable(503, QNetworkReply::ServiceUnavailableError, false));
    CHECK(retryable(0, QNetworkReply::TimeoutError, false));
    CHECK(retryable(0, QNetworkReply::RemoteHostClosedError, false));
    CHECK(redact("echo secret", "secret") == "echo [REDACTED]");
    QTemporaryDir tmp;
    auto path = tmp.filePath("report.json");
    CHECK(saveReport(path, "{}"));
    CHECK(!saveReport(path, "{}"));
    struct stat file{};
    CHECK(stat(path.toLocal8Bit(), &file) == 0 && (file.st_mode & 0777) == 0600);
}
