#pragma once
#include <QString>
#include <QStringList>
class QSettings;

struct Settings {
    QString transcription = "gpt-live-transcribe";
    QString language = "en";
    QString delay = "low";
    QString cleanup = "gpt-5.6-sol";
    QString effort = "low";
    QString tier = "priority";
    int outputTokens = 0;
    bool saveFailures = false;

    static QStringList efforts(const QString &model);
    static Settings load(QSettings &store);
    void save(QSettings &store) const;
};

enum class Binding { Paste, Terminal, Copy };
Binding pasteBinding(QString windowClass, const QString &overrideValue = {});
bool mayAutoAccept(Binding binding, const QString &draft);
QString combine(const QString &prefix, const QString &segment);
