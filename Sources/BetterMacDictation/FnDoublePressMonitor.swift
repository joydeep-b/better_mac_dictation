import AppKit
import CoreGraphics

final class FnDoublePressMonitor {
    var onDoublePressHold: (() -> Void)?
    var onHoldRelease: (() -> Void)?

    private let doublePressWindow: TimeInterval = 0.35
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var fnIsDown = false
    private var firstTapReleasedAt: Date?
    private var dictationHoldActive = false

    func start() {
        guard globalMonitor == nil, localMonitor == nil else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event: event)
            return event
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        globalMonitor = nil
        localMonitor = nil
    }

    private func handle(event: NSEvent) {
        guard event.keyCode == 63 || event.modifierFlags.contains(.function) || fnIsDown else {
            return
        }

        let isFnDown = event.modifierFlags.contains(.function)
        guard isFnDown != fnIsDown else { return }
        fnIsDown = isFnDown

        if isFnDown {
            if let releasedAt = firstTapReleasedAt,
               Date().timeIntervalSince(releasedAt) <= doublePressWindow {
                firstTapReleasedAt = nil
                dictationHoldActive = true
                onDoublePressHold?()
            }
        } else {
            if dictationHoldActive {
                dictationHoldActive = false
                onHoldRelease?()
            } else {
                firstTapReleasedAt = Date()
            }
        }
    }
}
