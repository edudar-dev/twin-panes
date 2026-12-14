import Foundation
import TwinPanesCore

private let lineFeed: UInt16 = 0x0A
private let carriageReturn: UInt16 = 0x0D

/// How an edit of the text changes the line endings it has (D72, docs/spec/editors.md#editable-text-mode): the
/// endings the edit takes away and the ones it brings, so the counts taken at load stay
/// right while the text is edited and Return and the final line ending keep to the file's
/// most common ending.
struct LineEndingChange: Equatable {
    private(set) var removed = LineEndingCounts()
    private(set) var added = LineEndingCounts()

    /// Only ending text brings: the final line ending appended to an edit.
    init(adding text: String) {
        added = LineEndingCounts(counting: text.utf16)
    }

    /// Adds `other`'s counts to this change.
    mutating func include(_ other: LineEndingChange) {
        removed.add(other.removed)
        added.add(other.added)
    }

    /// The change `edit` makes to `text`, the text before it. A CR LF pair the edit cuts
    /// (a LF typed after a CR, a LF deleted behind a CR) is counted whole before and after:
    /// each part is widened by one unit over a CR before it and a LF after it, and parts
    /// whose widened ranges meet are counted as one.
    init(of edit: TextEdit, in text: NSString) {
        var group: [TextReplacement] = []
        var groupEnd = 0
        for replacement in edit.replacements {
            let lower = Self.widenedLowerBound(replacement.range.lowerBound, in: text)
            if !group.isEmpty, lower > groupEnd {
                count(group, widenedTo: groupEnd, in: text)
                group = []
            }
            group.append(replacement)
            groupEnd = Self.widenedUpperBound(replacement.range.upperBound, in: text)
        }
        count(group, widenedTo: groupEnd, in: text)
    }

    /// Counts the endings of the old text the `group` of parts spans, widened to
    /// `widenedEnd`, and of the text that takes its place.
    private mutating func count(
        _ group: [TextReplacement], widenedTo widenedEnd: Int, in text: NSString
    ) {
        guard let first = group.first else { return }
        let start = Self.widenedLowerBound(first.range.lowerBound, in: text)
        var newText = ""
        var at = start
        for part in group {
            newText += text.substring(with: NSRange(at..<part.range.lowerBound)) + part.text
            at = part.range.upperBound
        }
        newText += text.substring(with: NSRange(at..<widenedEnd))
        let oldText = text.substring(with: NSRange(start..<widenedEnd))
        removed.add(LineEndingCounts(counting: oldText.utf16))
        added.add(LineEndingCounts(counting: newText.utf16))
    }

    private static func widenedLowerBound(_ offset: Int, in text: NSString) -> Int {
        offset > 0 && text.character(at: offset - 1) == carriageReturn ? offset - 1 : offset
    }

    private static func widenedUpperBound(_ offset: Int, in text: NSString) -> Int {
        offset < text.length && text.character(at: offset) == lineFeed ? offset + 1 : offset
    }
}

extension LineEndingCounts {
    /// Counts the endings of `units`; a CR at the end counts as CR.
    init(counting units: some Sequence<UInt16>) {
        self.init()
        var followsCarriageReturn = false
        for unit in units {
            if unit == lineFeed {
                if followsCarriageReturn { crlf += 1 } else { lf += 1 }
            } else if followsCarriageReturn {
                cr += 1
            }
            followsCarriageReturn = unit == carriageReturn
        }
        if followsCarriageReturn { cr += 1 }
    }

    fileprivate mutating func add(_ other: LineEndingCounts) {
        lf += other.lf
        crlf += other.crlf
        cr += other.cr
    }

    mutating func apply(_ change: LineEndingChange) {
        lf += change.added.lf - change.removed.lf
        crlf += change.added.crlf - change.removed.crlf
        cr += change.added.cr - change.removed.cr
    }
}
