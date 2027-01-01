#include "gesture.h"
#include "settings.h"
#include <QSettings>
#include <QTemporaryDir>
#include <iostream>

#define CHECK(e) do { if (!(e)) { std::cerr << "Failure at line " << __LINE__ << ": " #e "\n"; return 1; } } while (0)

int main() {
    Gesture g;
    auto ctrl = [&](bool down, uint32_t t) { return g.key(37, true, down, t); };
    auto tap = [&] { ctrl(true, 0); ctrl(false, 10); };
    tap();
    CHECK(ctrl(true, 360) == Gesture::Start);
    CHECK(ctrl(true, 370) == Gesture::Ignore);
    CHECK(ctrl(false, 560) == Gesture::Finish);
    tap();
    CHECK(ctrl(true, 361) == Gesture::Ignore);
    g.reset();
    tap();
    CHECK(g.key(105, false, true, 30) == Gesture::Ignore);
    g.key(105, false, false, 42);
    CHECK(ctrl(true, 52) == Gesture::Ignore);
    g.reset();
    tap();
    CHECK(ctrl(true, 110) == Gesture::Start);
    CHECK(ctrl(false, 309) == Gesture::Cancel);
    tap();
    ctrl(true, 112);
    CHECK(g.key(54, false, true, 128) == Gesture::Cancel);
    g.reset({54});
    CHECK(ctrl(true, 144) == Gesture::Ignore);
    g.reset();
    ctrl(true, 0);
    g.key(54, false, true, 13);
    g.key(54, false, false, 15);
    ctrl(false, 18);
    CHECK(ctrl(true, 30) == Gesture::Ignore);
    g.reset();
    ctrl(true, UINT32_MAX - 20);
    ctrl(false, UINT32_MAX - 10);
    CHECK(ctrl(true, 50) == Gesture::Start);
    g.reset();
    CHECK(ctrl(false, 500) == Gesture::Ignore);
    CHECK(combine("  Edited. ", " New. ") == "Edited. New.");
    CHECK(combine("Edited.", "") == "Edited.");
    CHECK(pasteBinding("Konsole") == Binding::Terminal);
    CHECK(pasteBinding("XTerm") == Binding::Copy);
    CHECK(pasteBinding("XTerm", "ctrl+shift+v") == Binding::Terminal);
    CHECK(!mayAutoAccept(Binding::Terminal, "first\nsecond"));
    CHECK(mayAutoAccept(Binding::Paste, "first\nsecond"));
    CHECK(!mayAutoAccept(Binding::Copy, "draft"));

    QTemporaryDir temp;
    CHECK(temp.isValid());
    QSettings store(temp.filePath("prefs.ini"), QSettings::IniFormat);
    auto settings = Settings::load(store);
    CHECK(settings.transcription == "gpt-live-transcribe" && settings.language == "en");
    CHECK(settings.cleanup == "gpt-5.6-sol" && settings.effort == "low" && settings.tier == "priority");
    CHECK(!Settings::efforts(settings.cleanup).contains("minimal"));
    settings.tier = "flex";
    settings.save(store);
    CHECK(Settings::load(store).tier == "flex");
    Settings().save(store);
    CHECK(Settings::load(store).tier == "priority");
    return 0;
}
