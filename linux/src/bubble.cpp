#include "bubble.h"
#include <QApplication>
#include <QCloseEvent>
#include <QKeyEvent>
#include <QLabel>
#include <QLayout>
#include <QPainter>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QScreen>
#include <QSvgRenderer>

QIcon symbol(const QString &name) {
    QSvgRenderer svg(":/icons/" + name + ".svg");
    QPixmap pix(64, 64);
    pix.fill(Qt::transparent);
    QPainter painter(&pix);
    svg.render(&painter);
    painter.end();
    return QIcon(pix);
}

Bubble::Bubble(bool passive)
    : QWidget(nullptr, Qt::Tool | Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint),
      passive(passive) {
    setWindowRole("BetterDictationBubble");
    setWindowTitle("Better Dictation");
    if (passive) {
        setWindowFlag(Qt::X11BypassWindowManagerHint);
        setWindowFlag(Qt::WindowDoesNotAcceptFocus);
        setWindowFlag(Qt::WindowTransparentForInput);
        setAttribute(Qt::WA_ShowWithoutActivating);
    }
    setObjectName("bubble");
    setStyleSheet(R"(
        QWidget { background:#18232f; color:#f3f8ff; font-size:14px; }
        #bubble { border:1px solid #526578; }
        #title { font-weight:600; }
        #hint { font-size:12px; color:#c5d3dd; }
        QPlainTextEdit { background:#101922; border:1px solid #364655;
                         padding:6px; border-radius:5px; font-size:16px; }
        QPlainTextEdit:focus { border-color:#5ddfc7; }
        QPushButton { background:#304252; border:none; padding:6px 12px; border-radius:5px; }
        QPushButton:hover { background:#415466; }
        QPushButton#accept { background:#67e1c7; color:#0e2830; font-weight:600; }
        QPushButton#accept:hover { background:#9df4dc; }
    )");
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(14, 12, 14, 12);
    layout->setSpacing(9);
    auto *heading = new QHBoxLayout;
    heading->addWidget(icon = new QLabel);
    heading->addWidget(title = new QLabel, 1);
    title->setObjectName("title");
    title->setTextFormat(Qt::PlainText);
    layout->addLayout(heading);
    layout->addWidget(editor = new QPlainTextEdit, 1);
    editor->setPlaceholderText("Speak while holding Left Ctrl…");
    editor->setTabChangesFocus(false);
    editor->installEventFilter(this);
    layout->addWidget(help = new QLabel);
    help->setObjectName("hint");
    help->setTextFormat(Qt::PlainText);
    help->setWordWrap(true);
    if (!passive) {
        auto *buttons = new QHBoxLayout;
        auto button = [&](const QString &label, std::function<void()> fn) {
            auto *b = new QPushButton(label);
            b->setFocusPolicy(Qt::NoFocus);
            connect(b, &QPushButton::clicked, this, fn);
            buttons->addWidget(b);
            return b;
        };
        button("Cancel", [this] { cancel(); });
        buttons->addStretch();
        button("Copy", [this] { copy(); });
        insert = button("Insert  ↵", [this] { accept(); });
        insert->setObjectName("accept");
        layout->addLayout(buttons);
    }
}

void Bubble::showAt(QPoint anchor) {
    auto *screen = QApplication::screenAt(anchor);
    if (!screen) screen = QApplication::primaryScreen();
    auto area = screen->availableGeometry();
    setFixedSize(qMin(450, area.width()), qMin(passive ? 155 : 235, area.height()));
    int y = anchor.y() + 20;
    if (y + height() > area.bottom()) y = anchor.y() - height() - 20;
    QPoint pos(qBound(area.left(), anchor.x() - 22, area.right() - width() + 1),
               qBound(area.top(), y, area.bottom() - height() + 1));
    move(pos);
    show();
    raise();
    if (!passive) {
        activateWindow();
        editor->setFocus();
    }
}

void Bubble::status(const QString &message, const QString &name, bool warning) {
    icon->setPixmap(symbol(name).pixmap(20, 20));
    title->setText(message);
    title->setStyleSheet(warning ? "color:#ffc787" : "color:#81ecd3");
    setWindowTitle("Better Dictation — " + message);
}

QString Bubble::draft() const { return editor->toPlainText(); }

void Bubble::draft(const QString &text, bool editable) {
    editor->setReadOnly(!editable);
    editor->setPlainText(text);
    editor->moveCursor(QTextCursor::End);
    editor->ensureCursorVisible();
}

void Bubble::hint(const QString &text, bool allowPaste) {
    help->setText(text);
    if (insert) insert->setVisible(allowPaste);
}

void Bubble::closeEvent(QCloseEvent *event) {
    if (cancel) cancel();
    event->accept();
}

bool Bubble::eventFilter(QObject *obj, QEvent *event) {
    if (obj == editor && event->type() == QEvent::KeyPress && !passive) {
        auto *key = static_cast<QKeyEvent *>(event);
        interaction();
        if (key->key() == Qt::Key_Escape) {
            cancel();
            return true;
        }
        if (key->key() == Qt::Key_Return || key->key() == Qt::Key_Enter) {
            if (key->modifiers() & Qt::ShiftModifier) {
                if (!editor->isReadOnly()) editor->insertPlainText("\n");
            } else if (!key->isAutoRepeat() && insert->isVisible()) {
                accept();
            }
            return true;
        }
    }
    return QWidget::eventFilter(obj, event);
}
