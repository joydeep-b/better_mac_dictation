import AppKit
import AVFoundation
import CoreGraphics

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let fnMonitor = FnDoublePressMonitor()
    private let paster = ClipboardPaster()
    private let caretLocator = CaretLocator()
    private let bubble = DictationBubbleController()

    private var audioStreamer: AudioStreamer?
    private var realtimeClient: RealtimeTranscriptionClient?
    private var cleaner: TranscriptCleaner?
    private var targetApp: NSRunningApplication?
    private var transcript = ""
    private var isDictating = false
    private var activeErrorMessage: String?
    private var lastErrorMessage: String?
    private var lastErrorMenuItem: NSMenuItem?
    private var showLastErrorMenuItem: NSMenuItem?
    private var copyLastErrorMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        Task { @MainActor in
            await requestRequiredPermissions()
            fnMonitor.start()
        }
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
        menu.addItem(NSMenuItem(title: "Request Permissions", action: #selector(requestPermissionsFromMenu), keyEquivalent: ""))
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
        menu.addItem(NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Input Monitoring Settings", action: #selector(openInputMonitoringSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
        updateStatus("Ready")
    }

    @MainActor
    private func startDictation() async {
        guard !isDictating else { return }
        guard let apiKey = apiKey(), !apiKey.isEmpty else {
            updateStatus("Missing API key")
            showAlert(title: "OpenAI API key required", message: "Set an API key from the menu bar item before dictating.")
            return
        }

        isDictating = true
        activeErrorMessage = nil
        transcript = ""
        cleaner = TranscriptCleaner(apiKey: apiKey)
        let capture = caretLocator.capture()
        appendLog("POSITION source=\(capture.source) app=\(capture.targetApp?.localizedName ?? "unknown")")
        targetApp = capture.targetApp
        bubble.show(at: capture.caretRect)
        updateStatus("Listening")

        let client = RealtimeTranscriptionClient(apiKey: apiKey)
        client.onDelta = { [weak self] delta in
            Task { @MainActor in
                guard let self else { return }
                self.transcript += delta
                let draft = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !draft.isEmpty {
                    self.bubble.updateStreaming(draft)
                }
            }
        }
        client.onCompleted = { [weak self] finalText in
            Task { @MainActor in
                guard let self else { return }
                if !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.transcript = finalText
                    self.bubble.updateStreaming(finalText.trimmingCharacters(in: .whitespacesAndNewlines))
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
        let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        realtimeClient?.close()
        realtimeClient = nil

        if hadError {
            bubble.dismiss()
            updateStatus("Error")
        } else if !finalText.isEmpty {
            bubble.setCleaning()
            updateStatus("Cleaning")
            let cleaned = await (cleaner?.clean(finalText) ?? finalText)
            bubble.enterEditMode(with: cleaned)
            updateStatus("Review")
        } else {
            bubble.dismiss()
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
        isDictating = false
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
        case "Paste failed", "Missing API key":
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

        let textToInsert = finalText + " "
        bubble.dismiss()
        cleaner = nil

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
        bubble.dismiss()
        cleaner = nil
        targetApp = nil
        updateStatus("Ready")
    }

    private func rememberError(_ message: String) {
        lastErrorMessage = message
        lastErrorMenuItem?.title = "Last Error: \(message.abbreviatedForMenu)"
        showLastErrorMenuItem?.isEnabled = true
        copyLastErrorMenuItem?.isEnabled = true
        appendLog("ERROR \(message)")
    }

    @MainActor
    private func requestRequiredPermissions() async {
        var requestedSomething = false

        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            requestedSomething = true
            showAlert(
                title: "Microphone Permission",
                message: "Better Mac Dictation needs microphone access to record your speech. Approve the next macOS prompt."
            )
            _ = await requestMicrophonePermission()
        }

        if !AXIsProcessTrusted() {
            requestedSomething = true
            showAlert(
                title: "Accessibility Permission",
                message: "Better Mac Dictation needs Accessibility access to paste text into the active app. Approve the next macOS prompt."
            )
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
            try? await Task.sleep(nanoseconds: 800_000_000)
        }

        if !CGPreflightListenEventAccess() {
            requestedSomething = true
            showAlert(
                title: "Input Monitoring Permission",
                message: "Better Mac Dictation needs Input Monitoring to detect double-press-and-hold Fn globally. Approve the next macOS prompt."
            )
            CGRequestListenEventAccess()
            try? await Task.sleep(nanoseconds: 800_000_000)
        }

        if requestedSomething {
            updateStatus("Ready")
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    @objc private func setAPIKey() {
        let alert = NSAlert()
        alert.messageText = "OpenAI API Key"
        alert.informativeText = "This prototype stores the key in UserDefaults. Keychain storage should replace this before regular use."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.stringValue = UserDefaults.standard.string(forKey: "OpenAIAPIKey") ?? ""
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            UserDefaults.standard.set(input.stringValue, forKey: "OpenAIAPIKey")
        }
    }

    @objc private func requestPermissionsFromMenu() {
        Task { @MainActor in
            await requestRequiredPermissions()
            checkPermissions()
        }
    }

    @objc private func checkPermissions() {
        let trusted = AXIsProcessTrusted()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let inputMonitoring = CGPreflightListenEventAccess()
        showAlert(
            title: "Permissions",
            message: "Accessibility: \(trusted ? "granted" : "missing")\nMicrophone: \(mic == .authorized ? "granted" : "missing")\nInput Monitoring: \(inputMonitoring ? "granted" : "missing")"
        )
    }

    @objc private func showLastError() {
        showAlert(title: "Last Dictation Error", message: lastErrorMessage ?? "No dictation error has been recorded.")
    }

    @objc private func copyLastError() {
        guard let lastErrorMessage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastErrorMessage, forType: .string)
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

    private func apiKey() -> String? {
        if let key = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !key.isEmpty {
            return key
        }
        return UserDefaults.standard.string(forKey: "OpenAIAPIKey")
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
            if FileManager.default.fileExists(atPath: logURL.path),
               let handle = try? FileHandle(forWritingTo: logURL) {
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(line.utf8))
                try handle.close()
            } else {
                try line.write(to: logURL, atomically: true, encoding: .utf8)
            }
        } catch {
            NSLog("Better Mac Dictation could not write log: \(error.localizedDescription)")
        }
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
}
