#include "controller.h"
#include "caret.h"
#include <QApplication>
#include <QCommandLineParser>
#include <QDir>
#include <QLockFile>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>

int main(int argc, char **argv) {
    if (argc == 3 && QByteArray(argv[1]) == "--locate-caret")
        return caretHelper(QByteArray(argv[2]).toUInt());
    auto display = qEnvironmentVariable("DISPLAY");
    if (display.isEmpty() || qEnvironmentVariable("XDG_SESSION_TYPE") == "wayland") {
        qCritical("Better Dictation requires an X11 desktop. Log in to an Xorg session.");
        return 1;
    }
    qputenv("QT_QPA_PLATFORM", "xcb");
    QApplication app(argc, argv);
    app.setApplicationName("better-dictation");
    app.setOrganizationName("better-dictation");
    app.setQuitOnLastWindowClosed(false);
    QCommandLineParser parser;
    parser.addHelpOption();
    parser.addOption({"demo", "Use simulated text without a microphone, key or network."});
    parser.addOption({"autostart", "Start only when Start at Login is enabled."});
    parser.process(app);
    if (parser.isSet("autostart") && !QSettings().value("autostart", false).toBool()) return 0;

    display.remove(QRegularExpression("\\.\\d+$"));
    display.replace('/', '_');
    auto runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    if (runtime.isEmpty()) return 1;
    QLockFile lock(runtime + "/better-dictation-" + display + ".lock");
    if (!lock.tryLock()) {
        if (lock.error() == QLockFile::LockFailedError) return 0;
        qCritical("Cannot lock the XDG runtime directory.");
        return 1;
    }
    Controller controller(parser.isSet("demo"));
    if (!controller.start()) {
        qCritical("Could not initialize X11. Check XInput 2.1, XKB and Left Ctrl.");
        return 1;
    }
    return app.exec();
}
