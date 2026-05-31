import AppKit

@MainActor
final class OnboardingWindowController: NSObject {
    var onComplete: (() -> Void)?

    private var window: NSWindow?
    private var steps: [PermissionKind] = []
    private var currentIndex = 0
    private var pollTimer: Timer?
    private var waitingForGrantSince: Date?
    private var grantedAdvanceTask: Task<Void, Never>?

    private let iconView = NSImageView()
    private let stepLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let whyLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let dotsStack = NSStackView()
    private let grantButton = NSButton()
    private let settingsButton = NSButton()

    func presentIfNeeded() {
        steps = PermissionKind.allCases.filter { !$0.isGranted }
        guard !steps.isEmpty else {
            onComplete?()
            return
        }

        if window == nil {
            buildWindow()
        }

        currentIndex = 0
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        showCurrentStep()
    }

    private func buildWindow() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 460))
        content.translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 48, weight: .medium)
        iconView.contentTintColor = .controlAccentColor

        stepLabel.font = .systemFont(ofSize: 13)
        stepLabel.textColor = .secondaryLabelColor
        stepLabel.alignment = .center

        titleLabel.font = .boldSystemFont(ofSize: 22)
        titleLabel.alignment = .center

        whyLabel.font = .systemFont(ofSize: 14)
        whyLabel.textColor = .labelColor
        whyLabel.alignment = .center
        whyLabel.maximumNumberOfLines = 0
        whyLabel.preferredMaxLayoutWidth = 480

        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center

        dotsStack.orientation = .horizontal
        dotsStack.spacing = 10
        dotsStack.alignment = .centerY
        dotsStack.distribution = .fillEqually

        grantButton.bezelStyle = .rounded
        grantButton.target = self
        grantButton.action = #selector(grantTapped)
        grantButton.keyEquivalent = "\r"

        settingsButton.bezelStyle = .accessoryBarAction
        settingsButton.title = "Open System Settings..."
        settingsButton.target = self
        settingsButton.action = #selector(openSettingsTapped)

        let buttonStack = NSStackView(views: [grantButton, settingsButton])
        buttonStack.orientation = .vertical
        buttonStack.spacing = 10
        buttonStack.alignment = .centerX

        let stack = NSStackView(views: [
            iconView,
            stepLabel,
            titleLabel,
            whyLabel,
            statusLabel,
            dotsStack,
            buttonStack
        ])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -40),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),
            whyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
            grantButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 220)
        ])

        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Welcome to Better Mac Dictation"
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        window = panel
    }

    private func showCurrentStep() {
        stopPolling()
        grantedAdvanceTask?.cancel()
        grantedAdvanceTask = nil
        waitingForGrantSince = nil

        guard currentIndex < steps.count else {
            finish()
            return
        }

        let step = steps[currentIndex]
        iconView.image = NSImage(systemSymbolName: step.sfSymbol, accessibilityDescription: step.title)
        stepLabel.stringValue = "Step \(currentIndex + 1) of \(steps.count)"
        titleLabel.stringValue = "\(step.title) Access"
        whyLabel.stringValue = step.canPromptDirectly ? step.why : step.deniedSettingsMessage
        statusLabel.stringValue = "Click the button below to continue."
        statusLabel.textColor = .secondaryLabelColor
        updateDots()
        updateButtons(for: step)
        startPolling()
    }

    private func updateDots() {
        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for index in 0..<steps.count {
            let dot = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 5
            if index < currentIndex {
                dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            } else if index == currentIndex {
                dot.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.5).cgColor
            } else {
                dot.layer?.backgroundColor = NSColor.separatorColor.cgColor
            }
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 10),
                dot.heightAnchor.constraint(equalToConstant: 10)
            ])
            dotsStack.addArrangedSubview(dot)
        }
    }

    private func updateButtons(for step: PermissionKind) {
        if step.canPromptDirectly {
            grantButton.title = "Grant Access"
            grantButton.isHidden = false
            settingsButton.isHidden = false
        } else {
            grantButton.title = "Open System Settings..."
            grantButton.isHidden = false
            settingsButton.isHidden = true
        }
    }

    @objc private func grantTapped() {
        guard currentIndex < steps.count else { return }
        let step = steps[currentIndex]

        if step.canPromptDirectly {
            statusLabel.stringValue = "Waiting for approval..."
            statusLabel.textColor = .secondaryLabelColor
            waitingForGrantSince = Date()
            step.request()
        } else {
            openSettings(for: step)
        }
    }

    @objc private func openSettingsTapped() {
        guard currentIndex < steps.count else { return }
        openSettings(for: steps[currentIndex])
    }

    private func openSettings(for step: PermissionKind) {
        guard let url = URL(string: step.settingsURLString) else { return }
        statusLabel.stringValue = "Waiting for approval in System Settings..."
        statusLabel.textColor = .secondaryLabelColor
        waitingForGrantSince = Date()
        NSWorkspace.shared.open(url)
    }

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollGrantStatus()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollGrantStatus() {
        guard currentIndex < steps.count else { return }
        let step = steps[currentIndex]

        if let started = waitingForGrantSince,
           Date().timeIntervalSince(started) >= 10,
           !step.isGranted {
            statusLabel.stringValue = "If this doesn't update, quit and reopen Better Mac Dictation."
            statusLabel.textColor = .systemOrange
        }

        guard step.isGranted else { return }

        stopPolling()
        statusLabel.stringValue = "✓ Granted"
        statusLabel.textColor = .systemGreen
        waitingForGrantSince = nil

        grantedAdvanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            advance()
        }
    }

    private func advance() {
        currentIndex += 1
        if currentIndex >= steps.count {
            finish()
        } else {
            showCurrentStep()
        }
    }

    private func finish() {
        stopPolling()
        grantedAdvanceTask?.cancel()
        grantedAdvanceTask = nil
        window?.close()
        window = nil
        NSApp.setActivationPolicy(.accessory)
        onComplete?()
    }
}
