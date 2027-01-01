#pragma once
#include "gesture.h"
#include "settings.h"
#include <QObject>
#include <QPoint>
#include <QRect>
#include <functional>
#include <memory>

struct Target {
    unsigned long window = 0, focus = 0, pid = 0, desktop = 0;
    QString windowClass;
    QPoint pointer;
    QRect bounds;
    Binding binding = Binding::Copy;
};

class Desktop : public QObject {
public:
    Desktop();
    ~Desktop();
    bool start();
    bool locked() const;
    bool pasteAvailable() const;
    bool lockMonitorAvailable() const;
    Target capture() const;
    bool current(const Target &target) const;
    bool atWindow(unsigned long window) const;
    bool onDesktop(const Target &target) const;
    void activate(unsigned long window);
    void skipTaskbar(unsigned long window);
    bool otherClient(const Target &target, unsigned long bubble) const;
    void paste(const Target &target, const QString &text, std::function<void(bool)> done);
    void cancelPaste();

    std::function<void(Gesture::Action)> gesture;
    std::function<void()> interrupted;
    std::function<void()> activity;
    std::function<void()> focusChanged;

private:
    struct Impl;
    std::unique_ptr<Impl> d;
    void drain();
    void updateLock(bool locked);
    void resetInput();
    void attemptPaste();
};
