#include "desktop.h"
#include <QAbstractNativeEventFilter>
#include <QApplication>
#include <QClipboard>
#include <QCursor>
#include <QElapsedTimer>
#include <QMimeData>
#include <QProcess>
#include <QSettings>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <QTimer>
#include <xcb/xcb.h>
#include <X11/XKBlib.h>
#include <X11/Xatom.h>
#include <X11/Xutil.h>
#include <X11/extensions/XInput2.h>
#include <X11/extensions/XTest.h>

namespace {
int ignoreGoneWindow(Display *, XErrorEvent *) {
    // XIDs can disappear between a focus event and a query. Failed queries
    // return empty identities and cannot authorize a paste.
    return 0;
}

std::set<int> downKeys(Display *display) {
    char keys[32]{};
    XQueryKeymap(display, keys);
    std::set<int> result;
    for (int i = 8; i < 256; ++i)
        if (keys[i / 8] & (1 << (i % 8))) result.insert(i);
    return result;
}

QString className(Display *display, Window window) {
    XClassHint hint{};
    if (!window || !XGetClassHint(display, window, &hint)) return {};
    auto name = QString::fromLocal8Bit(hint.res_class).toLower();
    XFree(hint.res_name);
    XFree(hint.res_class);
    return name;
}

std::unique_ptr<QMimeData> snapshot() {
    auto *clipboard = QApplication::clipboard();
    const auto *data = clipboard->mimeData(QClipboard::Clipboard);
    auto copy = std::make_unique<QMimeData>();
    if (!data) return copy;
    qsizetype budget = 8 * 1024 * 1024;
    for (const auto &type : data->formats()) {
        if (!type.startsWith("text/") && !type.startsWith("image/")) continue;
        auto bytes = data->data(type);
        budget -= bytes.size();
        if (budget < 0) return {};
        copy->setData(type, bytes);
    }
    if (copy->formats().isEmpty() && !data->formats().isEmpty()) return {};
    return copy;
}
}

struct Desktop::Impl : QAbstractNativeEventFilter {
    Display *display = nullptr;
    Window root = 0;
    Atom active, desktop, pid, saver, lockedAtom, blankAtom, clipboard;
    std::set<Atom> textAtoms;
    int xi = 0, xkb = 0;
    int left = 0;
    bool hasTest = false, locked = false, draining = false;
    Gesture input;
    QProcess watch;
    QTimer poll, pasteTimer, restoreTimer;
    QElapsedTimer waiting;
    Target destination;
    QString text;
    std::function<void(bool)> done;
    std::unique_ptr<QMimeData> previous;
    const QMimeData *temporary = nullptr;
    Window selectionOwner = 0;
    bool sent = false;

    unsigned long property(Window window, Atom name) const {
        Atom type;
        int format;
        unsigned long count, remaining;
        unsigned char *data = nullptr;
        unsigned long result = 0;
        if (window && XGetWindowProperty(display, window, name, 0, 1, False,
                AnyPropertyType, &type, &format, &count, &remaining, &data) == Success &&
                format == 32 && count && data)
            result = *reinterpret_cast<unsigned long *>(data);
        if (data) XFree(data);
        return result;
    }
    bool screenLocked() const {
        auto status = property(root, saver);
        return status == lockedAtom || status == blankAtom;
    }
    Window focus() const {
        Window window;
        int revert;
        XGetInputFocus(display, &window, &revert);
        return window == PointerRoot ? None : window;
    }
    bool ownsTemporary() const {
        auto *cb = QApplication::clipboard();
        return temporary && selectionOwner && cb->ownsClipboard() &&
               cb->mimeData() == temporary &&
               XGetSelectionOwner(display, clipboard) == selectionOwner;
    }
    void restore() {
        restoreTimer.stop();
        if (previous && ownsTemporary()) {
            if (previous->formats().isEmpty()) QApplication::clipboard()->clear();
            else QApplication::clipboard()->setMimeData(previous.release());
        }
        previous.reset();
        temporary = nullptr;
        sent = false;
    }
    bool nativeEventFilter(const QByteArray &type, void *data, qintptr *) override {
        if (sent && type == "xcb_generic_event_t") {
            auto *event = static_cast<xcb_selection_request_event_t *>(data);
            if ((event->response_type & 0x7f) == XCB_SELECTION_REQUEST &&
                event->selection == clipboard && event->owner == selectionOwner &&
                textAtoms.count(event->target)) {
                // Give Qt time to serve the text. A TARGETS probe alone is
                // insufficient, and a clipboard manager may also read it.
                restoreTimer.start(400);
            }
        }
        return false;
    }
};

Desktop::Desktop() : d(std::make_unique<Impl>()) {}
Desktop::~Desktop() {
    cancelPaste();
    qApp->removeNativeEventFilter(d.get());
    d->watch.disconnect(this);
    if (d->watch.state() != QProcess::NotRunning) {
        d->watch.kill();
        d->watch.waitForFinished(500);
    }
    if (d->display) XCloseDisplay(d->display);
}

bool Desktop::start() {
    auto *display = d->display = XOpenDisplay(nullptr);
    if (!display) return false;
    XSetErrorHandler(ignoreGoneWindow);
    d->root = DefaultRootWindow(display);
    auto atom = [display](const char *name) { return XInternAtom(display, name, False); };
    d->active = atom("_NET_ACTIVE_WINDOW");
    d->desktop = atom("_NET_CURRENT_DESKTOP");
    d->pid = atom("_NET_WM_PID");
    d->saver = atom("_SCREENSAVER_STATUS");
    d->lockedAtom = atom("LOCK");
    d->blankAtom = atom("BLANK");
    d->clipboard = atom("CLIPBOARD");
    for (auto name : {"UTF8_STRING", "TEXT", "STRING", "text/plain", "text/plain;charset=utf-8"})
        d->textAtoms.insert(atom(name));

    int event, error, major = 2, minor = 1;
    if (!XQueryExtension(display, "XInputExtension", &d->xi, &event, &error) ||
        XIQueryVersion(display, &major, &minor) != Success || major < 2 || (major == 2 && minor < 1))
        return false;
    d->hasTest = XTestQueryExtension(display, &event, &error, &major, &minor);
    unsigned char keys[XIMaskLen(XI_LASTEVENT)]{}, devices[XIMaskLen(XI_LASTEVENT)]{};
    XISetMask(keys, XI_RawKeyPress);
    XISetMask(keys, XI_RawKeyRelease);
    XISetMask(keys, XI_RawButtonPress);
    XISetMask(devices, XI_HierarchyChanged);
    XIEventMask masks[]{{XIAllMasterDevices, sizeof(keys), keys}, {XIAllDevices, sizeof(devices), devices}};
    XISelectEvents(display, d->root, masks, 2);
    XSelectInput(display, d->root, PropertyChangeMask);
    major = XkbMajorVersion;
    minor = XkbMinorVersion;
    int op;
    if (!XkbQueryExtension(display, &op, &d->xkb, &error, &major, &minor)) return false;
    unsigned events = XkbNewKeyboardNotifyMask | XkbMapNotifyMask;
    XkbSelectEvents(display, XkbUseCoreKbd, events, events);
    resetInput();
    if (!d->left) return false;
    auto *socket = new QSocketNotifier(ConnectionNumber(display), QSocketNotifier::Read, this);
    connect(socket, &QSocketNotifier::activated, this, [this] { drain(); });
    connect(&d->poll, &QTimer::timeout, this, [this] {
        // Synchronous Xlib queries can buffer events without waking the fd.
        drain();
        if (d->input.active() && !downKeys(d->display).count(d->left)) {
            drain();
            if (d->input.active()) {
                resetInput();
                interrupted();
            }
        }
    });
    d->poll.start(75);
    d->locked = d->screenLocked();
    connect(&d->watch, &QProcess::readyReadStandardOutput, this, [this] {
        while (d->watch.canReadLine()) {
            auto line = d->watch.readLine().trimmed();
            if (line.startsWith("LOCK") || line.startsWith("BLANK")) updateLock(true);
            if (line.startsWith("UNBLANK")) updateLock(false);
        }
    });
    if (!QStandardPaths::findExecutable("xscreensaver-command").isEmpty())
        d->watch.start("xscreensaver-command", {"--watch"});
    connect(&d->pasteTimer, &QTimer::timeout, this, &Desktop::attemptPaste);
    d->restoreTimer.setSingleShot(true);
    connect(&d->restoreTimer, &QTimer::timeout, this, [this] { d->restore(); });
    qApp->installNativeEventFilter(d.get());
    return true;
}

void Desktop::resetInput() {
    d->left = XKeysymToKeycode(d->display, XK_Control_L);
    d->input.reset(downKeys(d->display));
}

bool Desktop::locked() const { return d->locked; }
bool Desktop::pasteAvailable() const { return d->hasTest; }
bool Desktop::lockMonitorAvailable() const {
    return d->watch.state() == QProcess::Running || d->property(d->root, d->saver);
}

void Desktop::updateLock(bool locked) {
    if (locked == d->locked) return;
    d->locked = locked;
    resetInput();
    if (locked) interrupted();
}

void Desktop::drain() {
    if (d->draining) return;
    d->draining = true;
    auto *display = d->display;
    while (XPending(display)) {
        XEvent event;
        XNextEvent(display, &event);
        if (event.type == PropertyNotify) {
            auto atom = event.xproperty.atom;
            if (atom == d->saver) updateLock(d->screenLocked());
            if (atom == d->active || atom == d->desktop) {
                if (d->input.tracking() && !d->input.active()) resetInput();
                focusChanged();
            }
        } else if (event.type == d->xkb) {
            auto *kb = reinterpret_cast<XkbEvent *>(&event);
            if (kb->any.xkb_type == XkbMapNotify) XkbRefreshKeyboardMapping(&kb->map);
            // Xorg also announces a keyboard switch immediately before the
            // first key from that keyboard. Don't swallow that queued press.
            if (d->left != XKeysymToKeycode(display, XK_Control_L)) {
                if (d->input.active()) interrupted();
                resetInput();
            }
        } else if (event.type == GenericEvent && event.xcookie.extension == d->xi &&
                   XGetEventData(display, &event.xcookie)) {
            auto kind = event.xcookie.evtype;
            if (kind == XI_HierarchyChanged) {
                if (d->input.active()) interrupted();
                resetInput();
            } else if (!d->locked && kind == XI_RawButtonPress) {
                if (d->input.tracking()) {
                    if (d->input.active()) interrupted();
                    resetInput();
                }
                activity();
            } else if (!d->locked && (kind == XI_RawKeyPress || kind == XI_RawKeyRelease)) {
                auto *raw = static_cast<XIRawEvent *>(event.xcookie.data);
                if (!(raw->flags & XIKeyRepeat)) {
                    if (kind == XI_RawKeyPress) activity();
                    auto action = d->input.key(raw->detail, raw->detail == d->left,
                                               kind == XI_RawKeyPress, raw->time);
                    if (action != Gesture::Ignore) gesture(action);
                }
            }
            XFreeEventData(display, &event.xcookie);
        }
    }
    d->draining = false;
}

Target Desktop::capture() const {
    Target t;
    t.window = d->property(d->root, d->active);
    t.pid = d->property(t.window, d->pid);
    t.focus = d->focus();
    // Reject a stale _NET_ACTIVE_WINDOW if the actual focus is elsewhere.
    Window child = t.focus;
    for (int i = 0; child && child != t.window && i < 32; ++i) {
        Window root, parent, *children = nullptr;
        unsigned count;
        if (!XQueryTree(d->display, child, &root, &parent, &children, &count)) {
            child = None;
            break;
        }
        if (children) XFree(children);
        child = parent;
    }
    if (child != t.window) t.focus = None;
    XWindowAttributes attr{};
    int x, y;
    Window unused;
    if (t.window && XGetWindowAttributes(d->display, t.window, &attr) &&
        XTranslateCoordinates(d->display, t.window, d->root, 0, 0, &x, &y, &unused))
        t.bounds = QRect(x, y, attr.width, attr.height);
    t.windowClass = className(d->display, t.window);
    t.pointer = QCursor::pos();
    t.desktop = d->property(d->root, d->desktop);
    t.binding = pasteBinding(t.windowClass, QSettings().value("paste/" + t.windowClass).toString());
    if (!d->hasTest || !t.window || !t.focus || t.pid == static_cast<unsigned long>(qApp->applicationPid()))
        t.binding = Binding::Copy;
    return t;
}

bool Desktop::onDesktop(const Target &t) const {
    return !d->locked && d->property(d->root, d->desktop) == t.desktop;
}

bool Desktop::atWindow(unsigned long window) const {
    return window && d->property(d->root, d->active) == window;
}

bool Desktop::otherClient(const Target &target, unsigned long bubble) const {
    auto active = d->property(d->root, d->active);
    return active && active != target.window && active != bubble;
}

void Desktop::skipTaskbar(unsigned long window) {
    XEvent event{};
    event.xclient.type = ClientMessage;
    event.xclient.window = window;
    event.xclient.message_type = XInternAtom(d->display, "_NET_WM_STATE", False);
    event.xclient.format = 32;
    event.xclient.data.l[0] = 1;
    event.xclient.data.l[1] = XInternAtom(d->display, "_NET_WM_STATE_SKIP_TASKBAR", False);
    XSendEvent(d->display, d->root, False, SubstructureRedirectMask | SubstructureNotifyMask, &event);
    XFlush(d->display);
}

bool Desktop::current(const Target &t) const {
    return onDesktop(t) && atWindow(t.window) && t.focus && d->focus() == t.focus &&
           d->property(t.window, d->pid) == t.pid && className(d->display, t.window) == t.windowClass;
}

void Desktop::activate(unsigned long window) {
    if (!window || d->locked || atWindow(window)) return;
    XEvent event{};
    event.xclient.type = ClientMessage;
    event.xclient.window = window;
    event.xclient.message_type = d->active;
    event.xclient.format = 32;
    event.xclient.data.l[0] = 1;
    event.xclient.data.l[1] = CurrentTime;
    XSendEvent(d->display, d->root, False, SubstructureRedirectMask | SubstructureNotifyMask, &event);
    XFlush(d->display);
}

void Desktop::cancelPaste() {
    d->pasteTimer.stop();
    d->done = {};
    d->text.clear();
    d->restore();
}

void Desktop::paste(const Target &target, const QString &text, std::function<void(bool)> done) {
    cancelPaste();
    d->destination = target;
    d->text = text;
    d->done = std::move(done);
    d->waiting.start();
    activate(target.window);
    d->pasteTimer.start(25);
}

void Desktop::attemptPaste() {
    auto &t = d->destination;
    auto finish = [this](bool success) {
        d->pasteTimer.stop();
        if (!success) d->restore();
        d->text.clear();
        auto done = std::move(d->done);
        if (done) done(success);
    };
    auto active = d->property(d->root, d->active);
    if (d->waiting.elapsed() > 1200 || !onDesktop(t) || (active && active != t.window) ||
        t.binding == Binding::Copy) return finish(false);
    if (!current(t) || !downKeys(d->display).empty()) return;
    if (!d->temporary) {
        auto before = XGetSelectionOwner(d->display, d->clipboard);
        d->previous = snapshot();
        if (!d->previous || !current(t) || before != XGetSelectionOwner(d->display, d->clipboard))
            return finish(false);
        auto *cb = QApplication::clipboard();
        cb->setText(d->text, QClipboard::Clipboard);
        d->temporary = cb->mimeData();
        d->selectionOwner = XGetSelectionOwner(d->display, d->clipboard);
        return;
    }
    auto *display = d->display;
    auto ctrl = XKeysymToKeycode(display, XK_Control_L);
    auto shift = XKeysymToKeycode(display, XK_Shift_L);
    auto v = XKeysymToKeycode(display, XK_v);
    bool terminal = t.binding == Binding::Terminal;
    if (!ctrl || !v || (terminal && !shift) || !d->ownsTemporary() || d->screenLocked() || !current(t))
        return finish(false);
    d->sent = true;
    XTestFakeKeyEvent(display, ctrl, True, 0);
    if (terminal) XTestFakeKeyEvent(display, shift, True, 0);
    XTestFakeKeyEvent(display, v, True, 0);
    XTestFakeKeyEvent(display, v, False, 0);
    if (terminal) XTestFakeKeyEvent(display, shift, False, 0);
    XTestFakeKeyEvent(display, ctrl, False, 0);
    XSync(display, False);
    resetInput();
    finish(true);
}
