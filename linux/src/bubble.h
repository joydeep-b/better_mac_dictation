#pragma once
#include <QWidget>
#include <functional>
class QLabel;
class QPlainTextEdit;
class QPushButton;

QIcon symbol(const QString &name);

class Bubble : public QWidget {
public:
    explicit Bubble(bool passive);
    void showAt(QPoint anchor);
    void status(const QString &message, const QString &icon, bool warning = false);
    void draft(const QString &text, bool editable);
    QString draft() const;
    void hint(const QString &text, bool allowPaste = true);
    std::function<void()> accept, cancel, copy, interaction;

private:
    bool eventFilter(QObject *obj, QEvent *event) override;
    void closeEvent(QCloseEvent *event) override;
    QLabel *icon, *title, *help;
    QPlainTextEdit *editor;
    QPushButton *insert = nullptr;
    bool passive;
};
