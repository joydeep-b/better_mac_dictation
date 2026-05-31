import AppKit
import Foundation

@MainActor
final class ClipboardPaster {
    func paste(_ text: String, underlined: Bool = false) async throws {
        guard AXIsProcessTrusted() else {
            throw DictationError.permission("Accessibility permission is required to paste dictation text.")
        }

        try await writePasteboardAndPaste(text, underlined: underlined)
    }

    private func writePasteboardAndPaste(_ text: String, underlined: Bool) async throws {
        let pasteboard = NSPasteboard.general
        let previousItems = pasteboard.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if underlined,
           let rtf = NSAttributedString(
                string: text,
                attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
           ).rtf(from: NSRange(location: 0, length: (text as NSString).length)) {
            item.setData(rtf, forType: .rtf)
        }
        pasteboard.writeObjects([item])
        try await Task.sleep(nanoseconds: 120_000_000)

        try postKey(virtualKey: 0x09, flags: .maskCommand)

        try await Task.sleep(nanoseconds: 650_000_000)
        if pasteboard.string(forType: .string) == text, let previousItems {
            pasteboard.clearContents()
            pasteboard.writeObjects(previousItems)
        }
    }

    private func postKey(virtualKey: CGKeyCode, flags: CGEventFlags) throws {
        guard
            let source = CGEventSource(stateID: .combinedSessionState),
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false)
        else {
            throw DictationError.permission("Could not synthesize keyboard event.")
        }

        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
