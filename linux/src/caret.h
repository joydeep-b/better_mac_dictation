#pragma once
#include <QRect>
#include <functional>
class QObject;
int caretHelper(unsigned pid);
void locateCaret(QObject *owner, unsigned pid, QRect bounds, std::function<void(QPoint)> callback);
