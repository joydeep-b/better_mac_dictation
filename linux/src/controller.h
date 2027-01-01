#pragma once
#include "bubble.h"
#include "desktop.h"
#include <QMenu>
#include <QSystemTrayIcon>
#include <QTimer>
class Session;

class Controller : public QObject {
public:
    explicit Controller(bool demo);
    ~Controller();
    bool start();

private:
    enum Phase { Ready, Listening, Transcribing, Cleaning, Review, Inserting };
    Phase phase = Ready;
    bool demo;
    Desktop desktop;
    Bubble preview{true}, editor{false};
    QMenu menu;
    QSystemTrayIcon tray;
    QMenu *history;
    QAction *recover;
    QStringList recent;
    Target target;
    QString prefix, segment, lastError, apiKey, report;
    unsigned keyVersion = 0;
    Session *session = nullptr;
    QAction *reviewReport = nullptr;
    QTimer countdown;
    int seconds = 0;
    bool unsafe = false, editorFocused = false;
    unsigned generation = 0;

    void gesture(Gesture::Action action);
    void listen();
    void finish();
    void clean(const QString &raw);
    void review(const QString &text, const QString &warning = {});
    void accept();
    void cancel(bool remember, bool restoreFocus);
    void remember(const QString &text);
    void stopCountdown();
    void checkFocus();
    void invalidate();
    void status(const QString &title, const QString &icon, Bubble *bubble = nullptr);
    void after(int ms, Phase expected, std::function<void()> work);
    void configureMenu();
    void stopSession();
    void setKey(bool ok, const QString &key);
    void idleStatus();
    void fail(const QString &message, const QString &partial);
};
