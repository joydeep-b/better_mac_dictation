import AppKit
import ApplicationServices

@MainActor
final class CaretLocator {
    struct Capture {
        let targetApp: NSRunningApplication?
        let caretRect: CGRect
        let source: Source
    }

    enum Source {
        case caret
        case focusedElement
        case focusedWindow
        case mousePointer
    }

    func capture() -> Capture {
        let targetApp = NSWorkspace.shared.frontmostApplication
        guard AXIsProcessTrusted() else {
            return Capture(targetApp: targetApp, caretRect: mousePointerAnchor(), source: .mousePointer)
        }

        let systemWide = AXUIElementCreateSystemWide()

        if let focusedElement = focusedElement(targetApp: targetApp, systemWide: systemWide) {
            if let caretRect = caretRect(for: focusedElement) {
                return Capture(targetApp: targetApp, caretRect: caretRect, source: .caret)
            }

            if let frame = frame(for: focusedElement) {
                return Capture(targetApp: targetApp, caretRect: smallAnchor(in: appKitRect(fromAXRect: frame)), source: .focusedElement)
            }
        }

        if let focusedWindow = focusedWindow(targetApp: targetApp, systemWide: systemWide),
           let frame = frame(for: focusedWindow) {
            return Capture(targetApp: targetApp, caretRect: smallAnchor(in: appKitRect(fromAXRect: frame)), source: .focusedWindow)
        }

        return Capture(targetApp: targetApp, caretRect: mousePointerAnchor(), source: .mousePointer)
    }

    private func focusedElement(targetApp: NSRunningApplication?, systemWide: AXUIElement) -> AXUIElement? {
        if let pid = targetApp?.processIdentifier {
            let appElement = AXUIElementCreateApplication(pid)
            enableAccessibilityTree(for: appElement)
            if let element = copyElementAttribute(appElement, kAXFocusedUIElementAttribute) {
                return element
            }
        }

        return copyElementAttribute(systemWide, kAXFocusedUIElementAttribute)
    }

    private func focusedWindow(targetApp: NSRunningApplication?, systemWide: AXUIElement) -> AXUIElement? {
        if let pid = targetApp?.processIdentifier {
            let appElement = AXUIElementCreateApplication(pid)
            if let window = copyElementAttribute(appElement, kAXFocusedWindowAttribute) {
                return window
            }
        }

        return copyElementAttribute(systemWide, kAXFocusedWindowAttribute)
    }

    /// Best-effort opt-in to richer accessibility trees: Chrome/Safari web content
    /// require "AXEnhancedUserInterface" and Electron apps require "AXManualAccessibility"
    /// before they expose focused-element and caret attributes. Failures are ignored.
    private func enableAccessibilityTree(for appElement: AXUIElement) {
        let enabled = kCFBooleanTrue as CFTypeRef
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, enabled)
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, enabled)
    }

    private func caretRect(for element: AXUIElement) -> CGRect? {
        guard
            let selectedRangeValue = valueAttribute(element, kAXSelectedTextRangeAttribute),
            let selectedRange = cfRange(from: selectedRangeValue)
        else {
            return nil
        }

        // A non-empty selection already has bounds; anchor at its leading edge.
        if selectedRange.length > 0,
           let rect = collapsedCaretRect(for: element, range: selectedRange, useTrailingEdge: false) {
            return rect
        }

        // The common case is a zero-length caret. Most apps return kAXErrorNoValue when
        // asked for the bounds of a zero-length range (rdar://14285519), so query a
        // one-character range at the caret and collapse it to the caret edge instead.
        let forwardRange = CFRange(location: selectedRange.location, length: 1)
        if let rect = collapsedCaretRect(for: element, range: forwardRange, useTrailingEdge: false) {
            return rect
        }

        // At end of document there is no character after the caret, so use the one before
        // it and anchor on its trailing edge.
        if selectedRange.location > 0 {
            let backwardRange = CFRange(location: selectedRange.location - 1, length: 1)
            if let rect = collapsedCaretRect(for: element, range: backwardRange, useTrailingEdge: true) {
                return rect
            }
        }

        return nil
    }

    private func collapsedCaretRect(for element: AXUIElement, range: CFRange, useTrailingEdge: Bool) -> CGRect? {
        var mutableRange = range
        guard
            let rangeValue = AXValueCreate(.cfRange, &mutableRange),
            let boundsValue = parameterizedValueAttribute(
                element,
                kAXBoundsForRangeParameterizedAttribute,
                parameter: rangeValue
            ),
            let axRect = cgRect(from: boundsValue)
        else {
            return nil
        }

        let rect = appKitRect(fromAXRect: axRect)
        guard isValidCaretRect(rect) else { return nil }

        let caretWidth: CGFloat = 1
        let caretHeight = rect.height > 0 ? rect.height : 18
        let caretX = useTrailingEdge ? rect.maxX : rect.minX
        return CGRect(x: caretX, y: rect.minY, width: caretWidth, height: caretHeight)
    }

    /// Rejects degenerate rects, notably the Electron/Chromium failure signature of
    /// origin (~0, ~screenHeight) which appears when the app does not report a real caret.
    private func isValidCaretRect(_ rect: CGRect) -> Bool {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite else {
            return false
        }

        let screensUnion = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let bounds = screensUnion.isNull ? (NSScreen.main?.frame ?? .zero) : screensUnion
        guard !bounds.isNull, bounds.insetBy(dx: -2, dy: -2).contains(CGPoint(x: rect.minX, y: rect.minY)) else {
            return false
        }

        // Electron/Chromium degenerate signature: x at the left edge and y pinned to the
        // bottom of the primary screen (the flipped form of AX origin (0, screenHeight)).
        if abs(rect.minX) < 1, rect.minY < 1 {
            return false
        }

        return true
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func valueAttribute(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private func parameterizedValueAttribute(
        _ element: AXUIElement,
        _ attribute: String,
        parameter: AXValue
    ) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            attribute as CFString,
            parameter,
            &value
        ) == .success else {
            return nil
        }
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private func frame(for element: AXUIElement) -> CGRect? {
        guard
            let positionValue = valueAttribute(element, kAXPositionAttribute),
            let sizeValue = valueAttribute(element, kAXSizeAttribute),
            let position = cgPoint(from: positionValue),
            let size = cgSize(from: sizeValue)
        else {
            return nil
        }

        return CGRect(origin: position, size: size)
    }

    private func cgRect(from value: AXValue) -> CGRect? {
        var rect = CGRect.zero
        guard AXValueGetValue(value, .cgRect, &rect) else { return nil }
        return rect
    }

    private func cfRange(from value: AXValue) -> CFRange? {
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(value, .cfRange, &range) else { return nil }
        return range
    }

    private func cgPoint(from value: AXValue) -> CGPoint? {
        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func cgSize(from value: AXValue) -> CGSize? {
        var size = CGSize.zero
        guard AXValueGetValue(value, .cgSize, &size) else { return nil }
        return size
    }

    private func appKitRect(fromAXRect rect: CGRect) -> CGRect {
        let primaryScreen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main
        let primaryHeight = primaryScreen?.frame.height ?? rect.maxY
        return CGRect(
            x: rect.minX,
            y: primaryHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func smallAnchor(in rect: CGRect) -> CGRect {
        let x = rect.minX + min(max(rect.width * 0.5, 0), rect.width)
        let y = rect.maxY - 24
        return CGRect(x: x, y: y, width: 1, height: 18)
    }

    private func mousePointerAnchor() -> CGRect {
        let point = NSEvent.mouseLocation
        return CGRect(
            x: point.x,
            y: point.y,
            width: 1,
            height: 18
        )
    }
}
