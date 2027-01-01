#include "preferences.h"
#include "protocol.h"
#include <QApplication>
#include <QCheckBox>
#include <QClipboard>
#include <QComboBox>
#include <QDateTime>
#include <QDesktopServices>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QFileDialog>
#include <QFormLayout>
#include <QFutureWatcher>
#include <QIntValidator>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QSettings>
#include <QtConcurrentRun>
#include <libsecret/secret.h>
#include <sys/stat.h>
#include <unistd.h>

void preferences() {
    QSettings store;
    auto s = Settings::load(store);
    QDialog dialog;
    dialog.setWindowTitle("Better Dictation — Settings");
    auto *form = new QFormLayout(&dialog);
    QLineEdit transcription, language, cleanup, tokens;
    QComboBox delay, effort, tier;
    QCheckBox save("Save failed cleanup reports to disk");
    delay.addItems({"low", "medium", "high"});
    tier.addItem("Standard", "default");
    tier.addItem("Flex", "flex");
    tier.addItem("Priority", "priority");
    tokens.setValidator(new QIntValidator(1, 2147483647, &tokens));
    tokens.setPlaceholderText("Automatic");
    QObject::connect(&cleanup, &QLineEdit::textChanged, &dialog, [&] {
        auto previous = effort.currentText();
        effort.clear();
        effort.addItems(Settings::efforts(cleanup.text().trimmed()));
        effort.setCurrentText(previous.isEmpty() ? "low" : previous);
    });
    auto populate = [&](const Settings &settings) {
        transcription.setText(settings.transcription);
        language.setText(settings.language);
        delay.setCurrentText(settings.delay);
        cleanup.setText(settings.cleanup);
        effort.setCurrentText(settings.effort);
        tier.setCurrentIndex(tier.findData(settings.tier));
        tokens.setText(settings.outputTokens ? QString::number(settings.outputTokens) : QString());
        save.setChecked(settings.saveFailures);
    };
    populate(s);
    form->addRow("Transcription model", &transcription);
    form->addRow("Language code", &language);
    form->addRow("Delay", &delay);
    form->addRow("Cleanup model", &cleanup);
    form->addRow("Reasoning effort", &effort);
    form->addRow("Service tier", &tier);
    form->addRow("Output token limit", &tokens);
    form->addRow(&save);
    form->addRow(new QLabel("Reports include dictated text. Turning saving off leaves existing files in place."));
    QDialogButtonBox buttons(QDialogButtonBox::Save | QDialogButtonBox::Cancel |
                             QDialogButtonBox::RestoreDefaults);
    form->addRow(&buttons);
    QObject::connect(buttons.button(QDialogButtonBox::RestoreDefaults), &QPushButton::clicked,
                     &dialog, [&] { populate({}); });
    QObject::connect(&buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QObject::connect(&buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        if ((!tokens.text().isEmpty() && !tokens.hasAcceptableInput()) ||
            cleanup.text().trimmed().isEmpty() || transcription.text().trimmed().isEmpty() ||
            language.text().trimmed().isEmpty()) {
            QMessageBox::warning(&dialog, "Check settings", "Supply both models, a language and a positive or blank token limit.");
            return;
        }
        s.transcription = transcription.text().trimmed();
        s.language = language.text().trimmed();
        s.delay = delay.currentText();
        s.cleanup = cleanup.text().trimmed();
        s.effort = effort.currentText();
        s.tier = tier.currentData().toString();
        s.outputTokens = tokens.text().toInt();
        s.saveFailures = save.isChecked();
        s.save(store);
        dialog.accept();
    });
    dialog.exec();
}

void credential(QObject *owner, KeyOp op, const QString &key,
                std::function<void(bool, QString)> callback) {
    using Result = std::pair<bool, QString>;
    auto *watcher = new QFutureWatcher<Result>(owner);
    QObject::connect(watcher, &QFutureWatcher<Result>::finished, owner, [watcher, callback] {
        auto result = watcher->result();
        watcher->deleteLater();
        callback(result.first, result.second);
    });
    watcher->setFuture(QtConcurrent::run([op, key] {
        static const SecretSchema schema = [] {
            SecretSchema s{};
            s.name = "local.better-dictation.OpenAI";
            s.flags = SECRET_SCHEMA_NONE;
            s.attributes[0] = {"provider", SECRET_SCHEMA_ATTRIBUTE_STRING};
            return s;
        }();
        GError *error = nullptr;
        QString value;
        bool ok = true;
        if (op == KeyOp::Read) {
            auto *password = secret_password_lookup_sync(&schema, nullptr, &error,
                                                         "provider", "OpenAI", nullptr);
            if (password) {
                value = QString::fromUtf8(password);
                secret_password_free(password);
            }
        } else if (op == KeyOp::Save) {
            ok = secret_password_store_sync(&schema, SECRET_COLLECTION_DEFAULT, "Better Dictation — OpenAI",
                                            key.toUtf8().constData(), nullptr, &error, "provider", "OpenAI", nullptr);
            value = key;
        } else {
            secret_password_clear_sync(&schema, nullptr, &error, "provider", "OpenAI", nullptr);
        }
        if (error) {
            g_error_free(error);
            ok = false;
        }
        return Result{ok, value};
    }));
}

void keyDialog(QObject *owner, std::function<void(bool, QString)> callback) {
    QDialog dialog;
    dialog.setWindowTitle("OpenAI API key");
    auto *layout = new QFormLayout(&dialog);
    layout->addRow(new QLabel("Audio and text are sent to OpenAI when you dictate."));
    QLineEdit key;
    key.setEchoMode(QLineEdit::Password);
    layout->addRow("API key", &key);
    QCheckBox persist("Save in Secret Service keyring");
    persist.setChecked(true);
    layout->addRow(&persist);
    QDialogButtonBox buttons(QDialogButtonBox::Save | QDialogButtonBox::Cancel);
    auto *remove = buttons.addButton("Delete stored key", QDialogButtonBox::DestructiveRole);
    layout->addRow(&buttons);
    QObject::connect(&buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QObject::connect(&buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        if (!key.text().trimmed().isEmpty()) dialog.accept();
    });
    QObject::connect(remove, &QPushButton::clicked, &dialog, [&] {
        if (QMessageBox::question(&dialog, "Delete API key", "Remove the saved key from the keyring?") == QMessageBox::Yes)
            dialog.done(2);
    });
    auto result = dialog.exec();
    if (result == 2) credential(owner, KeyOp::Delete, {}, callback);
    if (result != QDialog::Accepted) return;
    if (persist.isChecked()) credential(owner, KeyOp::Save, key.text().trimmed(), callback);
    else callback(true, key.text().trimmed());
}

static bool ensureReportDir() {
    const auto dir = reportDirectory();
    if (!QDir().mkpath(dir)) return false;
    struct stat info{};
    auto path = QFile::encodeName(dir);
    return lstat(path.constData(), &info) == 0 && S_ISDIR(info.st_mode) &&
           info.st_uid == getuid() && chmod(path.constData(), 0700) == 0;
}

bool storeFailedReport(const QString &report) {
    QSettings store;
    if (!store.value("saveFailures", false).toBool() || !ensureReportDir()) return false;
    auto name = QDateTime::currentDateTimeUtc().toString("yyyyMMdd-HHmmss-zzz");
    return saveReport(reportDirectory() + "/" + name + ".json", report);
}

void showReport(const QString &report) {
    QDialog dialog;
    dialog.setWindowTitle("Last cleanup — contains dictated text");
    auto *layout = new QVBoxLayout(&dialog);
    auto *view = new QPlainTextEdit(report);
    view->setReadOnly(true);
    layout->addWidget(view);
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Close);
    layout->addWidget(buttons);
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    auto button = [&](QString label, std::function<void()> action) {
        auto *b = buttons->addButton(label, QDialogButtonBox::ActionRole);
        QObject::connect(b, &QPushButton::clicked, &dialog, action);
    };
    button("Copy", [&] { QApplication::clipboard()->setText(report); });
    button("Save to File…", [&] {
        auto path = QFileDialog::getSaveFileName(&dialog, "Save a new file", "cleanup.json");
        if (!path.isEmpty() && !saveReport(path, report))
            QMessageBox::warning(&dialog, "Save failed", "Choose an unused, writable filename.");
    });
    button("Open Folder", [&] {
        if (ensureReportDir()) QDesktopServices::openUrl(QUrl::fromLocalFile(reportDirectory()));
    });
    dialog.resize(720, 520);
    dialog.exec();
}
