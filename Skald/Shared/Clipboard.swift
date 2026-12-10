import AppKit
import SkaldPlatform27

/// The one way the overlay and the panel put text on the clipboard, and only when the user presses Copy.
protocol Clipboard {
    func write(_ text: String)
}

/// What the panel reads of a clipboard: its change count and its items.
protocol ClipboardSource {
    var changeCount: Int { get }
    var pasteboardItems: [NSPasteboardItem]? { get }
}

extension NSPasteboard: ClipboardSource {}

/// The general pasteboard, written as an ordinary copy the user asked for.
final class SystemClipboard: Clipboard {
    /// The clipboard's text for the panel when no field was captured, or nil when there is none, when another
    /// app marked an item concealed or transient, as password managers do, or when the clipboard changed while it
    /// was read. The text comes only from the items whose types were checked.
    static func text(from source: any ClipboardSource = NSPasteboard.general) -> String? {
        let count = source.changeCount
        guard let items = source.pasteboardItems,
              !items.contains(where: { !ClipboardMarkers.neverReplayed.isDisjoint(with: $0.types) })
        else { return nil }
        let strings = items.compactMap { $0.string(forType: .string) }
        guard source.changeCount == count, !strings.isEmpty else { return nil }
        return strings.joined(separator: "\n")
    }

    func write(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
