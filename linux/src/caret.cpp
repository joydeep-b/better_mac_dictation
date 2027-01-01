#include "caret.h"
#include <QGuiApplication>
#include <QProcess>
#include <QScreen>
#include <QTimer>
#include <atspi/atspi.h>
#include <cstdio>
#include <memory>

namespace {
template<class T>
auto owned(T *object) {
    return std::unique_ptr<T, decltype(&g_object_unref)>(object, g_object_unref);
}
QRect box(AtspiRect *rect) {
    if (!rect) return {};
    QRect result(rect->x, rect->y, rect->width, rect->height);
    g_free(rect);
    return result;
}
QRect focused(AtspiAccessible *node, int depth) {
    if (!node || depth > 30) return {};
    auto states = owned(atspi_accessible_get_state_set(node));
    if (states && atspi_state_set_contains(states.get(), ATSPI_STATE_FOCUSED)) {
        if (auto text = owned(atspi_accessible_get_text_iface(node))) {
            int offset = atspi_text_get_caret_offset(text.get(), nullptr);
            for (int i = offset; i >= 0 && i >= offset - 1; --i) {
                auto rect = box(atspi_text_get_character_extents(text.get(), i, ATSPI_COORD_TYPE_SCREEN, nullptr));
                if (rect.isValid()) {
                    if (i < offset) rect.translate(rect.width(), 0);
                    return rect;
                }
            }
        }
        if (auto component = owned(atspi_accessible_get_component_iface(node)))
            return box(atspi_component_get_extents(component.get(), ATSPI_COORD_TYPE_SCREEN, nullptr));
    }
    int count = atspi_accessible_get_child_count(node, nullptr);
    for (int i = 0; i < count; ++i) {
        auto child = owned(atspi_accessible_get_child_at_index(node, i, nullptr));
        auto rect = focused(child.get(), depth + 1);
        if (rect.isValid()) return rect;
    }
    return {};
}
}

// A separate process bounds even unresponsive accessibility providers. Only
// geometry crosses the pipe. No document text or application name is read.
int caretHelper(unsigned pid) {
    if (!pid || atspi_init() != 0) return 1;
    atspi_set_timeout(70, 70);
    auto desktop = owned(atspi_get_desktop(0));
    if (!desktop) return 1;
    int count = atspi_accessible_get_child_count(desktop.get(), nullptr);
    for (int i = 0; i < count; ++i) {
        auto app = owned(atspi_accessible_get_child_at_index(desktop.get(), i, nullptr));
        if (!app || atspi_accessible_get_process_id(app.get(), nullptr) != pid) continue;
        auto rect = focused(app.get(), 0);
        if (rect.isValid()) {
            auto anchor = rect.height() > 80 ? rect.center() : rect.bottomLeft();
            std::printf("%d %d\n", anchor.x(), anchor.y());
            return 0;
        }
    }
    return 1;
}

void locateCaret(QObject *owner, unsigned pid, QRect bounds, std::function<void(QPoint)> callback) {
    auto *helper = new QProcess(owner);
    QObject::connect(helper, &QProcess::finished, owner, [helper, callback, bounds] {
        helper->deleteLater();
        auto fields = helper->readAllStandardOutput().trimmed().split(' ');
        QPoint point = bounds.center();
        if (fields.size() == 2) {
            QPoint caret(fields[0].toInt(), fields[1].toInt());
            if (bounds.contains(caret)) point = caret;
        }
        if (!bounds.isValid()) return;
        for (auto *screen : QGuiApplication::screens()) {
            auto origin = screen->geometry().topLeft();
            auto logical = origin + (point - origin) / screen->devicePixelRatio();
            if (screen->geometry().contains(logical)) {
                callback(logical);
                break;
            }
        }
    });
    helper->start(QCoreApplication::applicationFilePath(), {"--locate-caret", QString::number(pid)});
    QTimer::singleShot(300, helper, [helper] {
        if (helper->state() != QProcess::NotRunning) helper->kill();
    });
}
