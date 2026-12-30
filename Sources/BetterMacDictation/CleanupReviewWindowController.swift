import AppKit
import UniformTypeIdentifiers

@MainActor
final class CleanupReviewWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var record: CleanupReviewRecord?
    private let textView = NSTextView()

    private static let filenameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    func present(record: CleanupReviewRecord?) {
        self.record = record
        if window == nil {
            buildWindow()
        }

        updateText()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildWindow() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 820, height: 680))
        content.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "Last Cleanup Pass")
        titleLabel.font = .boldSystemFont(ofSize: 22)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = NSTextField(wrappingLabelWithString: "Inspect the exact cleanup request, parsed cleaned text, raw output payload, response metadata, and full response body.")
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.maximumNumberOfLines = 0
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.autoresizingMask = [.width, .height]

        let scrollView = NSScrollView()
        scrollView.borderType = .bezelBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let copyRequestButton = NSButton(title: "Copy Request JSON", target: self, action: #selector(copyRequestJSON))
        let copyOutputButton = NSButton(title: "Copy Output JSON", target: self, action: #selector(copyOutputJSON))
        let copyResponseButton = NSButton(title: "Copy Response JSON", target: self, action: #selector(copyResponseJSON))
        let copyAllButton = NSButton(title: "Copy All", target: self, action: #selector(copyAll))
        let saveButton = NSButton(title: "Save to File...", target: self, action: #selector(saveToFile))
        let revealButton = NSButton(title: "Reveal in Finder", target: self, action: #selector(revealInFinder))
        for button in [copyRequestButton, copyOutputButton, copyResponseButton, copyAllButton, saveButton, revealButton] {
            button.bezelStyle = .rounded
        }

        let buttonStack = NSStackView(views: [copyRequestButton, copyOutputButton, copyResponseButton, copyAllButton, saveButton, revealButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8
        buttonStack.alignment = .centerY
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(titleLabel)
        content.addSubview(subtitleLabel)
        content.addSubview(scrollView)
        content.addSubview(buttonStack)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            subtitleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            subtitleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),

            scrollView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -16),

            buttonStack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 24),
            buttonStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            buttonStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20)
        ])

        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Last Cleanup Pass"
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        panel.delegate = self
        window = panel
    }

    private func updateText() {
        guard let record else {
            textView.string = "No cleanup pass has run yet."
            return
        }
        textView.string = record.copyAllText
    }

    @objc private func copyRequestJSON() {
        guard let record else { return }
        copy(record.requestJSON)
    }

    @objc private func copyOutputJSON() {
        guard let record else { return }
        copy(record.rawOutputJSON ?? "(output was not available)")
    }

    @objc private func copyResponseJSON() {
        guard let record else { return }
        copy(record.responseJSON ?? record.rawResponseBody ?? "(response was not available)")
    }

    @objc private func copyAll() {
        guard let record else { return }
        copy(record.copyAllText)
    }

    @objc private func saveToFile() {
        guard let record, let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Cleanup \(Self.filenameFormatter.string(from: record.timestamp)).txt"
        panel.allowedContentTypes = [.plainText]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try record.copyAllText.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSApp.presentError(error)
            }
        }
    }

    @objc private func revealInFinder() {
        let directory = CleanupReviewRecord.logsDirectory
        do {
            try CleanupReviewRecord.prepareLogsDirectory(directory)
            NSWorkspace.shared.activateFileViewerSelecting([directory])
        } catch {
            NSApp.presentError(error)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
