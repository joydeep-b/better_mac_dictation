#include "settings.h"
#include <QSettings>
#include <QRegularExpression>

QStringList Settings::efforts(const QString &model) {
    QStringList values{"low", "medium", "high"};
    if (model.startsWith("gpt-5.6") || model.startsWith("gpt-5.5")) {
        values.prepend("none");
        values.append("xhigh");
        if (model.startsWith("gpt-5.6"))
            values.append("max");
    }
    return values;
}

Settings Settings::load(QSettings &store) {
    Settings s;
    auto read = [&](const QString &name, QString &value) {
        auto saved = store.value(name).toString().trimmed();
        if (!saved.isEmpty())
            value = saved;
    };
    read("transcription", s.transcription);
    read("language", s.language);
    read("delay", s.delay);
    read("cleanup", s.cleanup);
    read("effort", s.effort);
    read("tier", s.tier);
    if (!efforts(s.cleanup).contains(s.effort))
        s.effort = "low";
    if (!QStringList{"default", "priority", "flex"}.contains(s.tier))
        s.tier = "priority";
    if (!QStringList{"low", "medium", "high"}.contains(s.delay))
        s.delay = "low";
    s.outputTokens = qMax(0, store.value("outputTokens").toInt());
    s.saveFailures = store.value("saveFailures", false).toBool();
    return s;
}

void Settings::save(QSettings &store) const {
    store.setValue("transcription", transcription);
    store.setValue("language", language);
    store.setValue("delay", delay);
    store.setValue("cleanup", cleanup);
    store.setValue("effort", effort);
    store.setValue("tier", tier);
    store.setValue("outputTokens", outputTokens);
    store.setValue("saveFailures", saveFailures);
}

Binding pasteBinding(QString windowClass, const QString &overrideValue) {
    windowClass = windowClass.toLower();
    if (overrideValue == "ctrl+v") return Binding::Paste;
    if (overrideValue == "ctrl+shift+v") return Binding::Terminal;
    if (!overrideValue.isEmpty() || windowClass.isEmpty()) return Binding::Copy;
    if (QStringList{"konsole", "gnome-terminal", "gnome-terminal-server",
                    "xfce4-terminal", "alacritty", "kitty", "tilix"}.contains(windowClass))
        return Binding::Terminal;
    static const QRegularExpression terminal("term|urxvt|wezterm|guake|yakuake|sakura|ghostty|st-256color|^st$");
    return windowClass.contains(terminal) ? Binding::Copy : Binding::Paste;
}

bool mayAutoAccept(Binding binding, const QString &draft) {
    if (binding == Binding::Copy || draft.trimmed().isEmpty()) return false;
    if (binding == Binding::Terminal)
        for (auto ch : draft)
            if ((ch.isSpace() && ch != ' ') || ch.category() == QChar::Other_Control)
                return false;
    return true;
}

QString combine(const QString &prefix, const QString &segment) {
    auto left = prefix.trimmed(), right = segment.trimmed();
    if (left.isEmpty()) return right;
    if (right.isEmpty()) return left;
    return left + " " + right;
}
