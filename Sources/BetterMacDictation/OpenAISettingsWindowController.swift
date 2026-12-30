import AppKit

@MainActor
final class OpenAISettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    private let cleanupModelCombo = NSComboBox()
    private let cleanupReasoningPopup = NSPopUpButton()
    private let cleanupServiceTierPopup = NSPopUpButton()
    private let cleanupMaxOutputTokensField = NSTextField()
    private let saveFailedReports = NSButton(
        checkboxWithTitle: "Save failed cleanup reports to disk (includes dictated text)",
        target: nil, action: nil
    )
    private let transcriptionModelCombo = NSComboBox()
    private let transcriptionLanguageField = NSTextField()
    private let transcriptionDelayPopup = NSPopUpButton()

    func present() {
        if window == nil {
            buildWindow()
        }

        loadFields(from: OpenAISettingsStore.load())
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildWindow() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 500))
        content.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "OpenAI Settings")
        titleLabel.font = .boldSystemFont(ofSize: 22)

        let subtitleLabel = NSTextField(wrappingLabelWithString: "Choose the models and request options used for realtime transcription and cleanup. The API key remains stored separately in Keychain.")
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.maximumNumberOfLines = 0

        configureCombo(cleanupModelCombo, suggestions: ["gpt-5.5", "gpt-5.5-mini", "gpt-5.4-mini"])
        configurePopup(cleanupReasoningPopup, values: Array(CleanupReasoningEffort.allCases))
        configurePopup(cleanupServiceTierPopup, values: Array(CleanupServiceTier.allCases))
        cleanupMaxOutputTokensField.placeholderString = "Automatic"
        cleanupMaxOutputTokensField.formatter = Self.positiveIntegerFormatter

        configureCombo(transcriptionModelCombo, suggestions: ["gpt-realtime-whisper"])
        transcriptionLanguageField.placeholderString = "en"
        configurePopup(transcriptionDelayPopup, values: Array(TranscriptionDelay.allCases))

        let cleanupSection = section(
            title: "Cleanup",
            rows: [
                row(label: "Model", control: cleanupModelCombo),
                row(label: "Reasoning effort", control: cleanupReasoningPopup),
                row(label: "Service tier", control: cleanupServiceTierPopup),
                row(label: "Max output tokens", control: cleanupMaxOutputTokensField),
                saveFailedReports
            ]
        )

        let transcriptionSection = section(
            title: "Realtime Transcription",
            rows: [
                row(label: "Model", control: transcriptionModelCombo),
                row(label: "Language", control: transcriptionLanguageField),
                row(label: "Delay", control: transcriptionDelayPopup)
            ]
        )

        let resetButton = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetTapped))
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped))
        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        saveButton.keyEquivalent = "\r"
        for button in [resetButton, cancelButton, saveButton] {
            button.bezelStyle = .rounded
        }

        let buttonStack = NSStackView(views: [resetButton, NSView(), cancelButton, saveButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8
        buttonStack.alignment = .centerY
        buttonStack.distribution = .fill

        let stack = NSStackView(views: [titleLabel, subtitleLabel, cleanupSection, transcriptionSection, buttonStack])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            subtitleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            cleanupSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
            transcriptionSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonStack.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        let panel = NSWindow(
            contentRect: content.frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "OpenAI Settings"
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        panel.delegate = self
        window = panel
    }

    private func loadFields(from settings: OpenAISettings) {
        let settings = settings.normalized
        cleanupModelCombo.stringValue = settings.cleanupModel
        select(settings.cleanupReasoningEffort, in: cleanupReasoningPopup)
        select(settings.cleanupServiceTier, in: cleanupServiceTierPopup)
        cleanupMaxOutputTokensField.stringValue = settings.cleanupMaxOutputTokens.map(String.init) ?? ""
        saveFailedReports.state = settings.saveFailedCleanupReports ? .on : .off
        transcriptionModelCombo.stringValue = settings.transcriptionModel
        transcriptionLanguageField.stringValue = settings.transcriptionLanguage
        select(settings.transcriptionDelay, in: transcriptionDelayPopup)
    }

    private func settingsFromFields() -> OpenAISettings? {
        let tokenText = cleanupMaxOutputTokensField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenOverride: Int?
        if tokenText.isEmpty {
            tokenOverride = nil
        } else if let value = Int(tokenText), value > 0 {
            tokenOverride = value
        } else {
            showValidationAlert("Max output tokens must be blank or a positive whole number.")
            return nil
        }

        return OpenAISettings(
            cleanupModel: cleanupModelCombo.stringValue,
            cleanupReasoningEffort: selectedValue(in: cleanupReasoningPopup, fallback: OpenAISettings.defaults.cleanupReasoningEffort),
            cleanupServiceTier: selectedValue(in: cleanupServiceTierPopup, fallback: OpenAISettings.defaults.cleanupServiceTier),
            cleanupMaxOutputTokens: tokenOverride,
            saveFailedCleanupReports: saveFailedReports.state == .on,
            transcriptionModel: transcriptionModelCombo.stringValue,
            transcriptionLanguage: transcriptionLanguageField.stringValue,
            transcriptionDelay: selectedValue(in: transcriptionDelayPopup, fallback: OpenAISettings.defaults.transcriptionDelay)
        ).normalized
    }

    @objc private func resetTapped() {
        loadFields(from: .defaults)
    }

    @objc private func cancelTapped() {
        window?.close()
    }

    @objc private func saveTapped() {
        guard let settings = settingsFromFields() else { return }
        OpenAISettingsStore.save(settings)
        window?.close()
    }

    private func showValidationAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Could not save settings"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    private func section(title: String, rows: [NSView]) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: 14)

        let stack = NSStackView(views: [titleLabel] + rows)
        stack.orientation = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func row(label: String, control: NSView) -> NSView {
        let labelView = NSTextField(labelWithString: label)
        labelView.alignment = .right
        labelView.textColor = .secondaryLabelColor
        labelView.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [labelView, control])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            labelView.widthAnchor.constraint(equalToConstant: 140),
            control.widthAnchor.constraint(equalToConstant: 300),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 26)
        ])
        return stack
    }

    private func configureCombo(_ combo: NSComboBox, suggestions: [String]) {
        combo.completes = true
        combo.numberOfVisibleItems = min(6, max(1, suggestions.count))
        combo.addItems(withObjectValues: suggestions)
    }

    private func configurePopup<T: RawRepresentable>(_ popup: NSPopUpButton, values: [T]) where T.RawValue == String {
        popup.removeAllItems()
        for value in values {
            popup.addItem(withTitle: value.rawValue.capitalized)
            popup.lastItem?.representedObject = value.rawValue
        }
    }

    private func select<T: RawRepresentable>(_ value: T, in popup: NSPopUpButton) where T.RawValue == String {
        for item in popup.itemArray where item.representedObject as? String == value.rawValue {
            popup.select(item)
            return
        }
    }

    private func selectedValue<T: RawRepresentable>(in popup: NSPopUpButton, fallback: T) -> T where T.RawValue == String {
        guard let rawValue = popup.selectedItem?.representedObject as? String,
              let value = T(rawValue: rawValue) else {
            return fallback
        }
        return value
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private static let positiveIntegerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 1
        formatter.allowsFloats = false
        return formatter
    }()
}
