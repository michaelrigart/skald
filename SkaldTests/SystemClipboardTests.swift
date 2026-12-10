import AppKit
import Testing
@testable import Skald

/// A clipboard that changes between the reads of its change count.
private final class ChangingClipboard: ClipboardSource {
    private var reads = 0
    private let item = NSPasteboardItem()

    init(text: String) {
        item.setString(text, forType: .string)
    }

    var changeCount: Int {
        reads += 1
        return reads
    }

    var pasteboardItems: [NSPasteboardItem]? { [item] }
}

/// Each test writes a private named pasteboard, never the general one.
@MainActor struct SystemClipboardTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.michaelrigart.skald.tests.\(UUID().uuidString)"))

    private func hold(_ text: String, marker: String? = nil) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if let marker { pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(marker)) }
    }

    @Test func plainTextIsRead() {
        hold("We flew to teh office")
        #expect(SystemClipboard.text(from: pasteboard) == "We flew to teh office")
        pasteboard.releaseGlobally()
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"])
    func concealedOrTransientTextIsNeverRead(_ marker: String) {
        hold("a password", marker: marker)
        #expect(SystemClipboard.text(from: pasteboard) == nil)
        pasteboard.releaseGlobally()
    }

    @Test func aConcealedItemAfterAPlainOneIsNeverRead() {
        let plain = NSPasteboardItem()
        plain.setString("We flew to teh office", forType: .string)
        let concealed = NSPasteboardItem()
        concealed.setString("a password", forType: .string)
        concealed.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.clearContents()
        pasteboard.writeObjects([plain, concealed])
        #expect(SystemClipboard.text(from: pasteboard) == nil)
        pasteboard.releaseGlobally()
    }

    @Test func aClipboardThatChangedWhileItWasReadHasNoText() {
        #expect(SystemClipboard.text(from: ChangingClipboard(text: "a password")) == nil)
    }

    @Test func theTextOfSeveralItemsIsJoinedByLineBreaks() {
        let first = NSPasteboardItem()
        first.setString("one", forType: .string)
        let second = NSPasteboardItem()
        second.setString("two", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])
        #expect(SystemClipboard.text(from: pasteboard) == "one\ntwo")
        pasteboard.releaseGlobally()
    }

    @Test func anEmptyClipboardHasNoText() {
        pasteboard.clearContents()
        #expect(SystemClipboard.text(from: pasteboard) == nil)
        pasteboard.releaseGlobally()
    }
}
