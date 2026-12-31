import AppKit
import ApplicationServices

/// Puts text where your cursor is, using the clipboard for a moment and then restoring it.
@MainActor
enum Typer {
    private static var original: [[(NSPasteboard.PasteboardType, Data)]]?
    private static var latest = 0

    static var isAllowed: Bool { return AXIsProcessTrusted() }

    static func askPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Returns false when the text could only be copied, not typed.
    static func type(_ text: String) -> Bool {
        let board = NSPasteboard.general
        guard isAllowed else {
            board.clearContents()
            board.setString(text, forType: .string)
            return false
        }
        // When two dictations land close together, keep what was there before the first.
        if original == nil {
            original = (board.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            }
        }
        latest += 1
        let mine = latest
        board.clearContents()
        board.setString(text, forType: .string)
        // Asks clipboard managers not to keep it.
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ours = board.changeCount
        press(9, flags: .maskCommand)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            MainActor.assumeIsolated {
                guard mine == latest else { return }
                let saved = original ?? []
                original = nil
                // Leave the clipboard alone if you've copied something since.
                guard NSPasteboard.general.changeCount == ours else { return }
                NSPasteboard.general.clearContents()
                let items = saved.filter { !$0.isEmpty }.map { contents -> NSPasteboardItem in
                    let item = NSPasteboardItem()
                    for (type, data) in contents { item.setData(data, forType: type) }
                    return item
                }
                if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
            }
        }
        return true
    }

    static func press(_ key: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    static func playPause() {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (16 << 16) | (state << 8), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
