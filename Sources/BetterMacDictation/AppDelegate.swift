import AppKit
import AVFoundation
import CoreGraphics
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let fnMonitor = FnDoublePressMonitor()
    private let paster = ClipboardPaster()
    private let caretLocator = CaretLocator()
    private let bubble = DictationBubbleController()
    private let onboarding = OnboardingWindowController()
    private let cleanupReviewWindow = CleanupReviewWindowController()
    private let settingsWindow = OpenAISettingsWindowController()

    private var audioStreamer: AudioStreamer?
    private var realtimeClient: RealtimeTranscriptionClient?
    private var cleaner: TranscriptCleaner?
    private var targetApp: NSRunningApplication?
    private var transcript = ""
    private var isDictating = false
    private var isReviewing = false
    private var activeCleanupID: UUID?
    private var activeCleanupTask: Task<TranscriptCleanupResult, Never>?
    private var continuationPrefix: String?
    private var lastCleanupReviewRecord: CleanupReviewRecord?
    private let maxTranscriptionHistory = 10
    private var transcriptionHistory: [String] = []
    private var recentTranscriptionsMenu: NSMenu?
    private var activeErrorMessage: String?
    private var lastErrorMessage: String?
    private var lastErrorMenuItem: NSMenuItem?
    private var showLastErrorMenuItem: NSMenuItem?
    private var copyLastErrorMenuItem: NSMenuItem?
    private var reviewLastCleanupMenuItem: NSMenuItem?
    private var startAtLoginMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        APIKeyStore.migrateLegacyKeyIfNeeded()
        configureStatusItem()
        bubble.onCommit = { [weak self] text in
            Task { @MainActor in
                await self?.commitBubbleText(text)
            }
        }
        bubble.onCancel = { [weak self] in
            Task { @MainActor in
                self?.cancelBubble()
            }
        }
        fnMonitor.onDoublePressHold = { [weak self] in
            Task { @MainActor in
                await self?.startDictation()
            }
        }
        fnMonitor.onHoldRelease = { [weak self] in
            Task { @MainActor in
                await self?.stopDictation()
            }
        }
        onboarding.onComplete = { [weak self] in
            // Trigger Keychain authorization during startup instead of during the first dictation.
            _ = APIKeyStore.read()
            self?.fnMonitor.start()
        }
        onboarding.presentIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        fnMonitor.stop()
        audioStreamer?.stop()
        realtimeClient?.close()
        bubble.dismiss()
    }

    private func configureStatusItem() {
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "Better Mac Dictation")
        statusItem.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Better Mac Dictation", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Set OpenAI API Key...", action: #selector(setAPIKey), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ","))
        let startAtLogin = NSMenuItem(title: "Start at Login", action: #selector(toggleStartAtLogin), keyEquivalent: "")
        startAtLogin.target = self
        startAtLoginMenuItem = startAtLogin
        menu.addItem(startAtLogin)
        let historyItem = NSMenuItem(title: "Recent Transcriptions", action: nil, keyEquivalent: "")
        let historyMenu = NSMenu()
        historyItem.submenu = historyMenu
        recentTranscriptionsMenu = historyMenu
        menu.addItem(historyItem)
        menu.addItem(NSMenuItem(title: "Setup Permissions...", action: #selector(openOnboarding), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Check Permissions", action: #selector(checkPermissions), keyEquivalent: ""))
        lastErrorMenuItem = NSMenuItem(title: "Last Error: None", action: nil, keyEquivalent: "")
        lastErrorMenuItem?.isEnabled = false
        menu.addItem(lastErrorMenuItem!)
        showLastErrorMenuItem = NSMenuItem(title: "Show Last Error", action: #selector(showLastError), keyEquivalent: "")
        showLastErrorMenuItem?.isEnabled = false
        menu.addItem(showLastErrorMenuItem!)
        copyLastErrorMenuItem = NSMenuItem(title: "Copy Last Error", action: #selector(copyLastError), keyEquivalent: "")
        copyLastErrorMenuItem?.isEnabled = false
        menu.addItem(copyLastErrorMenuItem!)
        reviewLastCleanupMenuItem = NSMenuItem(title: "Review Last Cleanup...", action: #selector(openLastCleanupReview), keyEquivalent: "")
        reviewLastCleanupMenuItem?.isEnabled = false
        menu.addItem(reviewLastCleanupMenuItem!)
        menu.addItem(NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Input Monitoring Settings", action: #selector(openInputMonitoringSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        menu.delegate = self
        statusItem.menu = menu
        rebuildHistoryMenu()
        updateStartAtLoginState()
        updateStatus("Ready")
    }

    private func updateStartAtLoginState() {
        startAtLoginMenuItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func combinedDraft(forNew newText: String) -> String {
        guard let prefix = continuationPrefix, !prefix.isEmpty else { return newText }
        if newText.isEmpty { return prefix }
        return prefix + " " + newText
    }

    @MainActor
    private func startDictation() async {
        guard !isDictating else { return }
        guard let apiKey = APIKeyStore.read(), !apiKey.isEmpty else {
            updateStatus("Missing API key")
            showAlert(title: "OpenAI API key required", message: "Set an API key from the menu bar item before dictating.")
            return
        }

        let continuing = isReviewing
        if continuing {
            let existing = bubble.currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            continuationPrefix = existing.isEmpty ? nil : existing
            isReviewing = false
        } else {
            continuationPrefix = nil
        }

        cancelActiveCleanup()
        let settings = OpenAISettingsStore.load()
        isDictating = true
        activeErrorMessage = nil
        transcript = ""
        cleaner = TranscriptCleaner(apiKey: apiKey, settings: settings) { [weak self] message in
            Task {
                await MainActor.run {
                    self?.appendLog(message)
                }
            }
        }

        if continuing {
            bubble.resumeListening(withExisting: continuationPrefix ?? "")
        } else {
            let capture = caretLocator.capture()
            appendLog("POSITION source=\(capture.source) app=\(capture.targetApp?.localizedName ?? "unknown")")
            targetApp = capture.targetApp
            bubble.show(at: capture.caretRect)
        }
        updateStatus("Listening")

        let client = RealtimeTranscriptionClient(apiKey: apiKey, settings: settings)
        client.onDelta = { [weak self] delta in
            Task { @MainActor in
                guard let self else { return }
                self.transcript += delta
                let draft = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                let combined = self.combinedDraft(forNew: draft)
                if !combined.isEmpty {
                    self.bubble.updateStreaming(combined)
                }
            }
        }
        client.onCompleted = { [weak self] finalText in
            Task { @MainActor in
                guard let self else { return }
                let trimmed = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    self.transcript = finalText
                    self.bubble.updateStreaming(self.combinedDraft(forNew: trimmed))
                }
            }
        }
        client.onError = { [weak self] message in
            Task { @MainActor in
                self?.handleDictationError(message)
            }
        }

        do {
            try await client.connect()
            let streamer = try AudioStreamer { data in
                client.sendAudio(data)
            }
            try streamer.start()
            realtimeClient = client
            audioStreamer = streamer
        } catch {
            isDictating = false
            continuationPrefix = nil
            isReviewing = false
            realtimeClient = nil
            audioStreamer = nil
            cleaner = nil
            targetApp = nil
            bubble.dismiss()
            rememberError("Could not start dictation: \(error.localizedDescription)")
            updateStatus("Error: \(error.localizedDescription)")
            showAlert(title: "Could not start dictation", message: error.localizedDescription)
        }
    }

    @MainActor
    private func stopDictation() async {
        guard isDictating else { return }
        isDictating = false
        let hadError = activeErrorMessage != nil
        updateStatus("Transcribing")

        audioStreamer?.stop()
        audioStreamer = nil
        if !hadError {
            realtimeClient?.commitAudio()
        }

        try? await Task.sleep(nanoseconds: 900_000_000)
        let newText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        realtimeClient?.close()
        realtimeClient = nil

        let prefix = continuationPrefix
        continuationPrefix = nil

        if hadError {
            bubble.dismiss()
            isReviewing = false
            updateStatus("Error")
        } else if !newText.isEmpty {
            let rawCombined: String
            if let prefix, !prefix.isEmpty {
                rawCombined = prefix + " " + newText
            } else {
                rawCombined = newText
            }
            let cleanupID = UUID()
            activeCleanupID = cleanupID
            bubble.setCleaning(with: rawCombined)
            updateStatus("Cleaning")
            let cleanupCleaner = cleaner
            let cleanupTask = Task {
                await (cleanupCleaner?.clean(newText) ?? TranscriptCleanupResult(text: newText, reviewRecord: nil))
            }
            activeCleanupTask = cleanupTask
            let cleanupResult = await cleanupTask.value
            guard activeCleanupID == cleanupID else { return }
            activeCleanupID = nil
            activeCleanupTask = nil
            let cleanupFailed = cleanupResult.reviewRecord?.returnedRawFallback == true
            if let reviewRecord = cleanupResult.reviewRecord {
                lastCleanupReviewRecord = reviewRecord
                reviewLastCleanupMenuItem?.isEnabled = true
                reviewLastCleanupMenuItem?.title = cleanupFailed ? "Review Last Cleanup (failed)..." : "Review Last Cleanup..."
                if cleanupFailed {
                    do {
                        // Respect an opt-out made while the network request was running.
                        _ = try reviewRecord.saveFailureIfEnabled(OpenAISettingsStore.load().saveFailedCleanupReports)
                    } catch {
                        rememberError("Could not save the cleanup report: \(error.localizedDescription)")
                    }
                }
            }
            let cleanedCombined: String
            if let prefix, !prefix.isEmpty {
                cleanedCombined = prefix + " " + cleanupResult.text
            } else {
                cleanedCombined = cleanupResult.text
            }
            bubble.enterEditMode(with: cleanedCombined, cleanupFailed: cleanupFailed)
            isReviewing = true
            updateStatus(cleanupFailed ? "Cleanup failed" : "Review")
        } else if let prefix, !prefix.isEmpty {
            bubble.enterEditMode(with: prefix)
            isReviewing = true
            updateStatus("Review")
        } else {
            bubble.dismiss()
            isReviewing = false
            updateStatus("Ready")
        }
    }

    @MainActor
    private func handleDictationError(_ message: String) {
        guard activeErrorMessage == nil else { return }
        activeErrorMessage = message
        rememberError(message)
        audioStreamer?.stop()
        audioStreamer = nil
        realtimeClient?.close()
        realtimeClient = nil
        cleaner = nil
        targetApp = nil
        cancelActiveCleanup()
        isDictating = false
        isReviewing = false
        continuationPrefix = nil
        bubble.dismiss()
        updateStatus("Error: \(message)")
    }

    private func updateStatus(_ text: String) {
        statusItem.button?.toolTip = "Better Mac Dictation: \(text)"
        switch text {
        case "Listening":
            statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: text)
        case "Transcribing", "Cleaning", "Review":
            statusItem.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: text)
        case "Paste failed", "Missing API key", "Cleanup failed":
            statusItem.button?.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: text)
        case let value where value.hasPrefix("Error"):
            statusItem.button?.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: text)
        default:
            statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: text)
        }
        statusItem.button?.image?.isTemplate = true
    }

    private func commitBubbleText(_ text: String) async {
        let finalText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            cancelBubble()
            return
        }

        recordTranscription(finalText)

        let textToInsert = finalText + " "
        bubble.dismiss()
        cleaner = nil
        cancelActiveCleanup()
        isReviewing = false
        continuationPrefix = nil

        if let targetApp {
            targetApp.activate(options: [])
            try? await Task.sleep(nanoseconds: 180_000_000)
        }

        do {
            try await paster.paste(textToInsert)
            updateStatus("Ready")
        } catch {
            rememberError("Could not paste final transcript: \(error.localizedDescription)")
            updateStatus("Paste failed")
        }

        targetApp = nil
    }

    private func cancelBubble() {
        recordTranscription(bubble.currentText)
        bubble.dismiss()
        cleaner = nil
        targetApp = nil
        cancelActiveCleanup()
        isReviewing = false
        continuationPrefix = nil
        updateStatus("Ready")
    }

    private func cancelActiveCleanup() {
        activeCleanupTask?.cancel()
        activeCleanupTask = nil
        activeCleanupID = nil
    }

    private func recordTranscription(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if transcriptionHistory.first == trimmed { return }
        transcriptionHistory.insert(trimmed, at: 0)
        if transcriptionHistory.count > maxTranscriptionHistory {
            transcriptionHistory.removeLast(transcriptionHistory.count - maxTranscriptionHistory)
        }
        rebuildHistoryMenu()
    }

    private func rebuildHistoryMenu() {
        guard let menu = recentTranscriptionsMenu else { return }
        menu.removeAllItems()
        guard !transcriptionHistory.isEmpty else {
            let empty = NSMenuItem(title: "No transcriptions yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for text in transcriptionHistory {
            let item = NSMenuItem(title: text.historyMenuTitle, action: #selector(copyHistoryItem(_:)), keyEquivalent: "")
            item.target = self
            item.toolTip = text
            item.representedObject = text
            menu.addItem(item)
        }
    }

    @objc private func copyHistoryItem(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func rememberError(_ message: String) {
        lastErrorMessage = message
        lastErrorMenuItem?.title = "Last Error: \(message.abbreviatedForMenu)"
        showLastErrorMenuItem?.isEnabled = true
        copyLastErrorMenuItem?.isEnabled = true
        // API errors can include user input. Keep their details in the in-memory menu.
        appendLog("ERROR See Show Last Error for details.")
    }

    @objc private func openOnboarding() {
        onboarding.presentIfNeeded()
    }

    @objc private func openSettings() {
        settingsWindow.present()
    }

    @objc private func setAPIKey() {
        let alert = NSAlert()
        alert.messageText = "OpenAI API Key"
        alert.informativeText = "Your key is stored in your login Keychain."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.stringValue = APIKeyStore.read() ?? ""
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            let key = input.stringValue
            if key.isEmpty {
                APIKeyStore.delete()
            } else {
                APIKeyStore.save(key)
                _ = APIKeyStore.read()
            }
        }
    }

    @objc private func toggleStartAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            rememberError("Could not update Start at Login: \(error.localizedDescription)")
            showAlert(title: "Could not update Start at Login", message: error.localizedDescription)
        }
        updateStartAtLoginState()
    }

    @objc private func checkPermissions() {
        let lines = PermissionKind.allCases.map { "\($0.title): \($0.isGranted ? "granted" : "missing")" }
        showAlert(title: "Permissions", message: lines.joined(separator: "\n"))
    }

    @objc private func showLastError() {
        showAlert(title: "Last Dictation Error", message: lastErrorMessage ?? "No dictation error has been recorded.")
    }

    @objc private func copyLastError() {
        guard let lastErrorMessage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastErrorMessage, forType: .string)
    }

    @objc private func openLastCleanupReview() {
        cleanupReviewWindow.present(record: lastCleanupReviewRecord)
    }

    @objc private func openAccessibilitySettings() {
        openSettingsPane("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    @objc private func openInputMonitoringSettings() {
        openSettingsPane("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    private func openSettingsPane(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    private func appendLog(_ message: String) {
        let logsDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Logs")
        let logURL = logsDirectory.appendingPathComponent("BetterMacDictation.log")
        let line = "\(Date()) \(message)\n"

        do {
            try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
            let files = FileManager.default
            let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            if !files.fileExists(atPath: logURL.path) {
                files.createFile(atPath: logURL.path, contents: nil, attributes: permissions)
            }
            try files.setAttributes(permissions, ofItemAtPath: logURL.path)
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("Better Mac Dictation could not write log: \(error.localizedDescription)")
        }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        updateStartAtLoginState()
    }
}

private extension String {
    var abbreviatedForMenu: String {
        if count <= 72 {
            return self
        }
        let end = index(startIndex, offsetBy: 69)
        return String(self[..<end]) + "..."
    }

    var historyMenuTitle: String {
        let collapsed = components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let words = collapsed.split(separator: " ")
        let firstWords = words.prefix(6).joined(separator: " ")
        let suffix = words.count > 6 ? "..." : ""
        let title = firstWords + suffix
        return title.isEmpty ? "(empty)" : title
    }
}
