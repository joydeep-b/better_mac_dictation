#include "controller.h"
#include "preferences.h"
#include "session.h"
#include "caret.h"
#include <QApplication>
#include <QFileInfo>
#include <QClipboard>
#include <QCursor>
#include <QMessageBox>
#include <QSettings>
#include <QStandardPaths>

namespace {
const QString editHint = "Enter inserts   ·   Shift+Enter adds a line   ·   Esc cancels";
const QString copyHint = "Destination unavailable. Copy your text or press Esc to dismiss.";
}

Controller::Controller(bool demo) : demo(demo) {
    desktop.gesture = [this](auto action) { gesture(action); };
    desktop.interrupted = [this] { cancel(false, false); };
    desktop.activity = editor.interaction = [this] { stopCountdown(); };
    desktop.focusChanged = [this] { checkFocus(); };
    editor.accept = [this] { accept(); };
    editor.cancel = [this] { cancel(true, true); };
    editor.copy = [this] {
        auto text = editor.draft().trimmed();
        if (!text.isEmpty()) QApplication::clipboard()->setText(text);
        cancel(true, true);
    };
    preview.cancel = [this] { cancel(false, false); };
    countdown.setInterval(1000);
    countdown.setTimerType(Qt::PreciseTimer);
    connect(&countdown, &QTimer::timeout, this, [this] {
        checkFocus();
        if (!countdown.isActive()) return;
        if (--seconds == 0) {
            countdown.stop();
            accept();
        } else {
            editor.hint(QString("Inserting in %1 s   ·   Type to pause   ·   Esc cancels").arg(seconds));
        }
    });
}

Controller::~Controller() { stopSession(); }

void Controller::stopSession() {
    if (session) session->cancel();
    session = nullptr;
}

void Controller::idleStatus() {
    if (!demo && apiKey.isEmpty()) status("Set OpenAI API Key", "error");
    else status("Ready", "mic");
}

void Controller::setKey(bool ok, const QString &key) {
    if (ok || !key.isEmpty()) apiKey = key;
    if (!ok) {
        lastError = "Unlock or configure Secret Service. You can also use a session-only key.";
        if (!key.isEmpty()) lastError += " The entered key is in memory only.";
        if (keyVersion) QMessageBox::warning(nullptr, "Keyring unavailable", lastError);
        status("Check keyring", "error");
    } else if (phase == Ready) idleStatus();
}

bool Controller::start() {
    if (!desktop.start()) return false;
    configureMenu();
    idleStatus();
    if (!demo) credential(this, KeyOp::Read, {}, [this](bool ok, QString key) {
        if (keyVersion == 0) setKey(ok, key);
    });
    tray.show();
    if (!QSystemTrayIcon::isSystemTrayAvailable())
        qWarning("Waiting for an XEmbed tray. Add wibox.widget.systray() to the Awesome bar.");
    return true;
}

void Controller::configureMenu() {
    if (demo) menu.addAction("Demo  ·  Simulated speech")->setEnabled(false);
    else menu.addAction("Set OpenAI API Key…", this, [this] {
        keyDialog(this, [this](bool ok, const QString &key) {
            ++keyVersion;
            setKey(ok, key);
        });
    });
    menu.addAction("Settings…", this, [] { preferences(); });
    recover = menu.addAction("Recover Draft", this, [this] {
        if (phase == Review && !desktop.locked()) {
            editor.showAt(QCursor::pos());
            desktop.skipTaskbar(editor.winId());
            desktop.activate(editor.winId());
        }
    });
    recover->setVisible(false);
    menu.addAction("Check Setup", this, [this] {
        QString info = "X11 and XInput2 ready.\n";
        info += QSystemTrayIcon::isSystemTrayAvailable() ? "Tray available.\n" : "Tray unavailable.\n";
        info += QFileInfo::exists(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) +
                                  "/at-spi/bus") ? "AT-SPI bus present.\n" :
                "AT-SPI is optional. Placement falls back to the window or pointer.\n";
        info += desktop.pasteAvailable() ? "XTest available.\n" : "XTest unavailable. Use Copy.\n";
        info += desktop.lockMonitorAvailable() ? "XScreenSaver monitor running.\n" :
                "Start XScreenSaver for lock protection.\n";
        if (demo) info += "Demo uses synthetic text. Microphone and network are off.";
        else {
            info += apiKey.isEmpty() ? "No key loaded. Set a key or unlock the keyring.\n" : "API key loaded.\n";
            auto runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
            info += QFileInfo::exists(runtime + "/pulse/native") ? "PulseAudio socket present.\n" :
                    "Check PulseAudio or PipeWire Pulse.\n";
            info += "The microphone opens only during a recording.";
        }
        QMessageBox::information(nullptr, "Better Dictation", info);
    });
    auto *login = menu.addAction("Start at Login");
    login->setCheckable(true);
    login->setChecked(QSettings().value("autostart", false).toBool());
    login->setToolTip("Requires the startup hook in Awesome’s rc.lua");
    connect(login, &QAction::toggled, this, [](bool on) { QSettings().setValue("autostart", on); });
    history = menu.addMenu("Recent Transcriptions");
    history->setEnabled(false);
    menu.addAction("Show Last Error", this, [this] {
        QMessageBox::information(nullptr, "Last Error", lastError.isEmpty() ? "No errors" : lastError);
    });
    menu.addAction("Copy Last Error", this, [this] {
        if (!lastError.isEmpty()) QApplication::clipboard()->setText(lastError);
    });
    reviewReport = menu.addAction("Review Last Cleanup…", this, [this] { showReport(report); });
    reviewReport->setEnabled(false);
    menu.addSeparator();
    menu.addAction("Quit", qApp, &QApplication::quit);
    tray.setContextMenu(&menu);
    connect(&tray, &QSystemTrayIcon::activated, this, [this](auto reason) {
        if (reason == QSystemTrayIcon::Trigger) menu.popup(QCursor::pos());
    });
}

void Controller::status(const QString &title, const QString &icon, Bubble *bubble) {
    auto message = (demo ? QString("Demo  ·  ") : QString()) + title;
    tray.setIcon(symbol(icon));
    tray.setToolTip("Better Dictation — " + message);
    if (bubble) bubble->status(message, icon, icon == "error");
}

void Controller::after(int ms, Phase expected, std::function<void()> work) {
    QTimer::singleShot(ms, this, [this, expected, id = generation, work = std::move(work)] {
        if (generation == id && phase == expected) work();
    });
}

void Controller::gesture(Gesture::Action action) {
    if (action == Gesture::Start && (phase == Ready || (phase == Review && editor.isActiveWindow())))
        listen();
    else if (phase == Listening && action == Gesture::Finish)
        finish();
    else if (phase == Listening && action == Gesture::Cancel) {
        if (!prefix.isEmpty()) review(prefix, "Recording canceled");
        else cancel(false, true);
    }
}

void Controller::listen() {
    if (QApplication::activeModalWidget() || menu.isVisible()) return;
    if (!demo && apiKey.isEmpty()) {
        lastError = "Use Set OpenAI API Key in the tray before dictating.";
        idleStatus();
        return;
    }
    ++generation;
    countdown.stop();
    bool continuing = phase == Review;
    phase = Listening;
    if (continuing) {
        recover->setVisible(false);
        prefix = editor.draft().trimmed();
        editor.hide();
        if (!unsafe) desktop.activate(target.window);
    } else {
        target = desktop.capture();
        prefix.clear();
        unsafe = false;
    }
    segment.clear();
    preview.draft(prefix, false);
    preview.hint("Release Left Ctrl to finish");
    status("Listening", "wave", &preview);
    preview.showAt(target.pointer);
    if (demo) {
        segment = continuing ? "here is another thought" : "this is a dictation demo";
        after(Gesture::holdGuard, Listening, [this] {
            preview.draft(combine(prefix, segment.section(' ', 0, 1)), false);
        });
        after(550, Listening, [this] { preview.draft(combine(prefix, segment), false); });
    } else {
        QSettings store;
        if (!continuing && target.pid) {
            locateCaret(this, target.pid, target.bounds, [this, id = generation](QPoint anchor) {
                if (generation != id || phase != Listening || unsafe) return;
                target.pointer = anchor;
                preview.showAt(anchor);
            });
        }
        session = new Session(this, Settings::load(store), apiKey);
        auto id = generation;
        session->partial = [this, id](const QString &draft) {
            if (id == generation) preview.draft(combine(prefix, draft), false);
        };
        session->final = [this, id](const QString &text) {
            if (id != generation) return;
            if (text.isEmpty()) fail("No speech detected", {});
            else clean(text);
        };
        session->failure = [this, id](const QString &message, const QString &partial) {
            if (id == generation) fail(message, partial);
        };
        session->cleaned = [this, id](const QString &text, const QString &record) {
            if (id != generation || phase != Cleaning) return;
            report = record;
            reviewReport->setEnabled(true);
            reviewReport->setText(text.isEmpty() ? "Review Last Cleanup (failed)…" : "Review Last Cleanup…");
            if (text.isEmpty()) {
                lastError = "Cleanup failed. Inspect Review Last Cleanup.";
                if (QSettings().value("saveFailures", false).toBool() && !storeFailedReport(report))
                    lastError += " Could not save the report.";
                review(combine(prefix, segment), "Cleanup failed · Raw draft");
            } else review(combine(prefix, text));
        };
        session->start();
    }
}

void Controller::fail(const QString &message, const QString &partial) {
    lastError = message;
    auto draft = combine(prefix, partial);
    if (!draft.isEmpty()) review(draft, message);
    else {
        cancel(false, false);
        status(message, "error");
    }
}

void Controller::finish() {
    phase = Transcribing;
    status("Transcribing", "review", &preview);
    preview.hint("Waiting for the final transcript…");
    if (demo) after(150, Transcribing, [this] { clean(segment); });
    else session->release();
}

void Controller::clean(const QString &raw) {
    segment = raw;
    phase = Cleaning;
    preview.hide();
    if (!desktop.current(target) || target.binding == Binding::Copy) unsafe = true;
    editorFocused = false;
    editor.draft(combine(prefix, raw), false);
    status("Cleaning", "review", &editor);
    editor.hint(unsafe ? copyHint : "Enter inserts the raw draft   ·   Esc cancels", !unsafe);
    if (!unsafe || desktop.current(target)) {
        editor.showAt(target.pointer);
        desktop.skipTaskbar(editor.winId());
        desktop.activate(editor.winId());
    }
    if (demo) after(850, Cleaning, [this] {
        QString cleaned = segment;
        cleaned[0] = cleaned[0].toUpper();
        review(combine(prefix, cleaned + "."));
    });
    else session->cleanup(raw);
}

void Controller::review(const QString &text, const QString &warning) {
    stopSession();
    phase = Review;
    preview.hide();
    editor.draft(text, true);
    if (!editor.isVisible()) {
        if (unsafe || !desktop.current(target)) return invalidate();
        editor.showAt(target.pointer);
        desktop.skipTaskbar(editor.winId());
    }
    status(warning.isEmpty() ? "Review" : warning, warning.isEmpty() ? "review" : "error", &editor);
    if (unsafe) return invalidate();
    editor.hint(editHint);
    if (warning.isEmpty() && mayAutoAccept(target.binding, text) && desktop.atWindow(editor.winId())) {
        editorFocused = true;
        seconds = 5;
        editor.hint("Inserting in 5 s   ·   Type to pause   ·   Esc cancels");
        countdown.start();
    }
}

void Controller::stopCountdown() {
    if (!countdown.isActive()) return;
    countdown.stop();
    editor.hint(editHint);
}

void Controller::checkFocus() {
    if (phase == Ready || phase == Inserting || unsafe) return;
    if (!desktop.onDesktop(target)) return invalidate();
    if (phase == Listening || phase == Transcribing) {
        // Awesome briefly clears the active client when hiding the editor.
        // Ignore only that transition. clean() requires an exact focus match.
        if (desktop.otherClient(target, editor.effectiveWinId())) invalidate();
    } else if (editor.isVisible() && desktop.atWindow(editor.winId())) {
        editorFocused = true;
    } else if (editorFocused || desktop.otherClient(target, editor.effectiveWinId())) {
        invalidate();
    }
}

void Controller::invalidate() {
    unsafe = true;
    countdown.stop();
    if (phase == Review || phase == Cleaning) {
        recover->setVisible(phase == Review);
        editor.hint(copyHint, false);
        status("Copy to recover", "error", &editor);
    }
}

void Controller::accept() {
    if ((phase != Review && phase != Cleaning) || unsafe) return;
    if (!desktop.atWindow(editor.winId()) || !desktop.onDesktop(target)) return invalidate();
    auto text = editor.draft().trimmed();
    if (text.isEmpty()) return cancel(false, true);
    ++generation;
    countdown.stop();
    phase = Inserting;
    stopSession();
    editor.hide();
    remember(text);
    desktop.paste(target, text + " ", [this, text, id = generation](bool ok) {
        if (generation != id) return;
        if (!ok) {
            lastError = "Paste canceled. Check the target and clipboard, then use Recover Draft.";
            unsafe = true;
            review(text);
            return;
        }
        phase = Ready;
        idleStatus();
    });
}

void Controller::cancel(bool save, bool restoreFocus) {
    ++generation;
    stopSession();
    recover->setVisible(false);
    countdown.stop();
    if (save) remember(editor.draft());
    bool restore = restoreFocus && !unsafe && editor.isVisible() &&
                   desktop.atWindow(editor.winId()) && desktop.onDesktop(target);
    phase = Ready;
    desktop.cancelPaste();
    editor.hide();
    preview.hide();
    if (restore) desktop.activate(target.window);
    prefix.clear();
    segment.clear();
    idleStatus();
}

void Controller::remember(const QString &text) {
    auto trimmed = text.trimmed();
    if (trimmed.isEmpty() || (!recent.isEmpty() && recent.first() == trimmed)) return;
    recent.prepend(trimmed);
    if (recent.size() > 10) recent.removeLast();
    history->setEnabled(true);
    history->clear();
    for (auto item : recent) {
        auto label = item.simplified().left(60).replace("&", "&&");
        history->addAction(label, this, [item] { QApplication::clipboard()->setText(item); });
    }
}
