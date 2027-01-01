#pragma once
#include <QString>
#include <functional>

class QObject;
void preferences();
enum class KeyOp { Read, Save, Delete };
void credential(QObject *owner, KeyOp operation, const QString &key,
                std::function<void(bool, QString)> callback);
void keyDialog(QObject *owner, std::function<void(bool, QString)> callback);
void showReport(const QString &report);
bool storeFailedReport(const QString &report);
