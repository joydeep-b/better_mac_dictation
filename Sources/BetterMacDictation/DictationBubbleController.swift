import AppKit

@MainActor
final class DictationBubbleController: NSObject {
    var onCommit: ((String) -> Void)?
    var onCancel: (() -> Void)?

    var currentText: String {
        textView.string
    }

    private let panel = DictationBubblePanel(
        contentRect: NSRect(x: 0, y: 0, width: 420, height: 108),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let bubbleView = SpeechBubbleView()
    private let scrollView = NSScrollView()
    private let textView = CommitTextView()
    private let hintLabel = NSTextField(labelWithString: "")
    private let countdownRing = CountdownRingView()
    private var anchorRect = CGRect(x: 0, y: 0, width: 1, height: 18)
    private var isEditing = false
    private var isCleaning = false
    private let panelWidth: CGFloat = 520
    private let horizontalInset: CGFloat = 22
    private let topInset: CGFloat = 24
    private let bottomInset: CGFloat = 22
    private let hintHeight: CGFloat = 16
    private let hintSpacing: CGFloat = 10
    private let autoAcceptInterval: TimeInterval = 5.0
    private var countdownDeadline: Date?
    private var countdownTimer: Timer?

    override init() {
        super.init()
        configurePanel()
    }

    func show(at caretRect: CGRect) {
        anchorRect = caretRect
        isEditing = false
        isCleaning = false
        stopCountdown()
        textView.string = ""
        textView.isEditable = false
        textView.isSelectable = false
        hintLabel.stringValue = "Listening..."
        hintLabel.textColor = .secondaryLabelColor
        resizeAndPosition()
        panel.orderFrontRegardless()
    }

    func updateStreaming(_ text: String) {
        guard !isEditing, !isCleaning else { return }
        textView.string = text
        hintLabel.stringValue = "Listening..."
        resizeAndPosition()
    }

    func setCleaning(with text: String) {
        guard !isEditing else { return }
        isCleaning = true
        stopCountdown()
        textView.string = text
        textView.isEditable = false
        textView.isSelectable = true
        hintLabel.stringValue = "Cleaning up... Enter to insert now  -  Esc to cancel"
        hintLabel.textColor = .secondaryLabelColor
        resizeAndPosition()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
    }

    func enterEditMode(with cleaned: String, cleanupFailed: Bool = false) {
        isEditing = true
        isCleaning = false
        textView.string = cleaned
        textView.isEditable = true
        textView.isSelectable = true
        if cleanupFailed {
            hintLabel.stringValue = "⚠ Cleanup failed — showing raw text.  Enter to insert  ·  Esc to cancel"
            hintLabel.textColor = .systemOrange
        } else {
            hintLabel.stringValue = "Enter to insert  -  Shift+Enter for newline  -  Esc to cancel"
            hintLabel.textColor = .secondaryLabelColor
        }
        resizeAndPosition()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        countdownRing.isHidden = false
        startCountdown()
    }

    func dismiss() {
        stopCountdown()
        isEditing = false
        isCleaning = false
        panel.orderOut(nil)
    }

    func resumeListening(withExisting text: String) {
        isEditing = false
        isCleaning = false
        stopCountdown()
        textView.string = text
        textView.isEditable = false
        textView.isSelectable = false
        hintLabel.stringValue = "Listening..."
        hintLabel.textColor = .secondaryLabelColor
        resizeAndPosition()
    }

    private func configurePanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        bubbleView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = bubbleView

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.textContainerInset = NSSize(width: 0, height: 8)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.allowsUndo = true
        textView.onCommit = { [weak self] in
            guard let self else { return }
            self.onCommit?(self.textView.string)
        }
        textView.onCancel = { [weak self] in
            self?.onCancel?()
        }
        textView.onInteraction = { [weak self] in
            self?.stopCountdown()
        }

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center

        countdownRing.translatesAutoresizingMaskIntoConstraints = false
        countdownRing.isHidden = true

        bubbleView.onInteraction = { [weak self] in
            self?.stopCountdown()
        }

        bubbleView.addSubview(scrollView)
        bubbleView.addSubview(hintLabel)
        bubbleView.addSubview(countdownRing)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: topInset),
            scrollView.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: horizontalInset),
            scrollView.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -horizontalInset),
            scrollView.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -hintSpacing),

            hintLabel.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: horizontalInset),
            hintLabel.trailingAnchor.constraint(equalTo: countdownRing.leadingAnchor, constant: -8),
            hintLabel.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -bottomInset),
            hintLabel.heightAnchor.constraint(equalToConstant: hintHeight),

            countdownRing.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -horizontalInset),
            countdownRing.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            countdownRing.widthAnchor.constraint(equalToConstant: 16),
            countdownRing.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    private func startCountdown() {
        countdownTimer?.invalidate()
        countdownDeadline = Date().addingTimeInterval(autoAcceptInterval)
        countdownRing.progress = 1.0
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickCountdown()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func tickCountdown() {
        guard let deadline = countdownDeadline else { return }
        let remaining = deadline.timeIntervalSinceNow
        if remaining <= 0 {
            stopCountdown()
            onCommit?(textView.string)
        } else {
            countdownRing.progress = CGFloat(remaining / autoAcceptInterval)
        }
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownDeadline = nil
        countdownRing.isHidden = true
    }

    private func resizeAndPosition() {
        let size = desiredPanelSize()
        var origin = desiredPanelOrigin(for: size)
        let screenFrame = screenFrame(containing: anchorRect).visibleFrame
        origin.x = min(max(origin.x, screenFrame.minX + 8), screenFrame.maxX - size.width - 8)
        origin.y = min(max(origin.y, screenFrame.minY + 8), screenFrame.maxY - size.height - 8)

        bubbleView.tailX = min(max(anchorRect.midX - origin.x, 26), size.width - 26)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        bubbleView.layoutSubtreeIfNeeded()
        syncTextViewFrame(panelSize: size)
    }

    private func desiredPanelSize() -> CGSize {
        let width = panelWidth
        let text = textView.string.isEmpty ? " " : textView.string
        let font = textView.font ?? .systemFont(ofSize: 16)
        let textWidth = width - horizontalInset * 2
        let boundingRect = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let textContainerInset = textView.textContainerInset.height * 2
        let chromeHeight = topInset + hintSpacing + hintHeight + bottomInset
        let height = min(max(132, ceil(boundingRect.height) + textContainerInset + chromeHeight), 280)
        return CGSize(width: width, height: height)
    }

    private func syncTextViewFrame(panelSize: CGSize) {
        let textWidth = panelSize.width - horizontalInset * 2
        let visibleTextHeight = panelSize.height - topInset - hintSpacing - hintHeight - bottomInset
        guard let textContainer = textView.textContainer else { return }
        textContainer.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        textContainer.widthTracksTextView = true
        textView.layoutManager?.ensureLayout(for: textContainer)
        let usedHeight = textView.layoutManager?.usedRect(for: textContainer).height ?? visibleTextHeight
        let documentHeight = max(visibleTextHeight, ceil(usedHeight) + textView.textContainerInset.height * 2 + 4)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: documentHeight)
    }

    private func desiredPanelOrigin(for size: CGSize) -> CGPoint {
        CGPoint(
            x: anchorRect.midX - size.width / 2,
            y: anchorRect.maxY + 10
        )
    }

    private func screenFrame(containing rect: CGRect) -> NSScreen {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

private final class DictationBubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class CommitTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onInteraction: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        onInteraction?()
        switch event.keyCode {
        case 36, 76:
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift) {
                insertNewline(nil)
            } else {
                onCommit?()
            }
        case 53:
            onCancel?()
        default:
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        onInteraction?()
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onInteraction?()
        super.scrollWheel(with: event)
    }
}

private final class SpeechBubbleView: NSView {
    var tailX: CGFloat = 210 {
        didSet {
            needsDisplay = true
        }
    }

    var onInteraction: (() -> Void)?

    override var isFlipped: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onInteraction?()
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onInteraction?()
        super.scrollWheel(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tailHeight: CGFloat = 10
        let bodyRect = bounds.insetBy(dx: 1, dy: 1).offsetBy(dx: 0, dy: tailHeight / 2)
        let roundedBody = bodyRect.insetBy(dx: 0, dy: tailHeight)
        let fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.96)
        let strokeColor = NSColor.separatorColor.withAlphaComponent(0.9)

        fillColor.setFill()
        strokeColor.setStroke()

        let bodyPath = NSBezierPath(roundedRect: roundedBody, xRadius: 14, yRadius: 14)
        bodyPath.fill()
        bodyPath.stroke()

        let tailPath = NSBezierPath()
        let clampedTailX = min(max(tailX, 18), bounds.width - 18)
        tailPath.move(to: CGPoint(x: clampedTailX - 10, y: roundedBody.minY + 1))
        tailPath.line(to: CGPoint(x: clampedTailX, y: bounds.minY + 1))
        tailPath.line(to: CGPoint(x: clampedTailX + 10, y: roundedBody.minY + 1))
        tailPath.close()
        tailPath.fill()
        tailPath.stroke()
    }
}

private final class CountdownRingView: NSView {
    var progress: CGFloat = 1.0 {
        didSet {
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let lineWidth: CGFloat = 2.0
        let inset = lineWidth / 2 + 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        NSColor.separatorColor.withAlphaComponent(0.6).setStroke()
        track.stroke()

        let clamped = max(0, min(1, progress))
        guard clamped > 0 else { return }
        let startAngle: CGFloat = 90
        let endAngle = startAngle - 360 * clamped
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        arc.lineWidth = lineWidth
        NSColor.controlAccentColor.setStroke()
        arc.stroke()
    }
}
