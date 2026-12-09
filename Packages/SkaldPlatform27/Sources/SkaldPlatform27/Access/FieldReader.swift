import ApplicationServices
import SkaldCore
import struct SkaldCore.TextRange

/// How one field's text and selection are read, in UTF-16 offsets. Called on `AXQueue` only.
protocol FieldReader: Sendable {
    func length() -> Int?
    func selection() -> TextRange?
    /// The exact text of `range`, or nil when it can't be read.
    func string(for range: TextRange) -> String?
    func bounds(for range: TextRange) -> CGRect?
    /// Like `bounds`, but tells an app that didn't answer in time from a range without bounds.
    func boundsRead(for range: TextRange) -> BoundsRead
    /// Asks the app to select `range`; true when it accepted the call.
    func select(_ range: TextRange) -> Bool
    /// Like `select`, but tells a range the reader can't reach from one the app rejected.
    func attemptSelect(_ range: TextRange) -> SelectAttempt
    /// The text the app reports as selected.
    func selectedText() -> String?
    /// The characters the app reports as visible, as it answers; nil when it gives none.
    func visibleRange() -> TextRange?
}

enum SelectAttempt: Sendable, Equatable {
    case accepted, rejected
    /// The reader can't address the range (text markers beyond their reach); nothing was asked of the app.
    case unreachable
}

enum BoundsRead: Sendable, Equatable {
    case found(CGRect), missing, timedOut
}

extension FieldReader {
    /// The selection, only when it lies inside the field: an app can report a range near `Int.max`.
    func selectionInField() -> TextRange? {
        guard let selection = selection(), let total = length(), selection.fits(in: total) else { return nil }
        return selection
    }

    func boundsRead(for range: TextRange) -> BoundsRead {
        bounds(for: range).map { .found($0) } ?? .missing
    }

    func attemptSelect(_ range: TextRange) -> SelectAttempt {
        select(range) ? .accepted : .rejected
    }

    func selectedText() -> String? {
        selection().flatMap { string(for: $0) }
    }

    func visibleRange() -> TextRange? {
        nil
    }
}

/// The reader a newly focused field keeps while it lives (Task 19's source choice).
enum FieldSource {
    static func reader(for element: AXElement) -> (any FieldReader)? {
        let ranges = RangeReader(element)
        var markers: TextMarkerReader?
        let kind = TextAccessRules.source(rangesReadable: ranges != nil) {
            markers = TextMarkerReader(element)
            return markers != nil
        }
        switch kind {
        case .ranges: return ranges
        case .textMarkers: return markers
        case nil: return nil
        }
    }
}

/// A field read through Accessibility's character ranges, falling back to its whole value where ranged reads fail.
struct RangeReader: FieldReader {
    let element: AXElement

    /// A field qualifies when it has a selected range and its read window can be read.
    init?(_ element: AXElement) {
        self.element = element
        guard TextAccessRules.window(of: self) != nil else { return nil }
    }

    func length() -> Int? {
        element.numberOfCharacters
    }

    func selection() -> TextRange? {
        element.selectedRange.map { TextRange(location: $0.location, length: $0.length) }
    }

    func string(for range: TextRange) -> String? {
        TextAccessRules.read(
            range, ranged: { element.string(for: CFRange(range)) }, length: { element.numberOfCharacters }, value: { element.value }
        )
    }

    func bounds(for range: TextRange) -> CGRect? {
        element.bounds(for: CFRange(range)).flatMap { AXElement.usable($0) }
    }

    func boundsRead(for range: TextRange) -> BoundsRead {
        let (rect, error) = element.boundsRead(for: CFRange(range))
        if error == .cannotComplete { return .timedOut }
        return rect.flatMap { AXElement.usable($0) }.map { .found($0) } ?? .missing
    }

    func select(_ range: TextRange) -> Bool {
        element.setSelectedRange(CFRange(range)) == .success
    }

    func selectedText() -> String? {
        element.selectedText ?? selection().flatMap { string(for: $0) }
    }

    func visibleRange() -> TextRange? {
        element.visibleCharacterRange.map { TextRange(location: $0.location, length: $0.length) }
    }
}

extension CFRange {
    init(_ range: TextRange) {
        self.init(location: range.location, length: range.length)
    }
}
