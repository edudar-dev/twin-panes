import Foundation

/// Where each line of the text begins, as UTF-16 offsets (docs/spec/editors.md#editable-text-mode).
///
/// Lines end at LF, CR or CR LF, the file's line endings; a CR LF pair is one break.
/// U+2028, U+2029 and form feed don't end lines, although `NSTextView` shows the first two
/// as breaks. Text that ends with a line ending has a last, empty line, and empty text has
/// one empty line, so `lineCount` is always at least 1.
///
/// Offsets are `UInt32`: text mode opens only files under the 16 MB threshold, so offsets
/// stay far below 4 Gi units and the index costs 4 bytes a line. A larger text is a
/// precondition violation; offsets clamp to `UInt32.max` instead of trapping.
public struct LineStarts: Sendable, Equatable {
    /// Strictly increasing; starts with 0.
    private var starts: [UInt32] = [0]

    /// Indexes `text`. Scales with the text: call it off the main actor for large text.
    public init(_ text: String) {
        var previousWasCarriageReturn = false
        var offset = 0
        for unit in text.utf16 {
            offset += 1
            if unit == Self.lineFeed {
                starts.append(Self.offset(offset))
            } else if previousWasCarriageReturn {
                starts.append(Self.offset(offset - 1))
            }
            previousWasCarriageReturn = unit == Self.carriageReturn
        }
        if previousWasCarriageReturn { starts.append(Self.offset(offset)) }
    }

    /// The number of lines, at least 1.
    public var lineCount: Int { starts.count }

    /// The offset where line `line` (0-based) begins, or nil when there is no such line.
    public func lineStart(of line: Int) -> Int? {
        starts.indices.contains(line) ? Int(starts[line]) : nil
    }

    /// The line (0-based) holding the unit at `unit`; an offset past the end belongs to the
    /// last line and a negative one to the first. O(log n).
    public func lineIndex(forUnit unit: Int) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if Int(starts[middle]) <= unit { low = middle + 1 } else { high = middle }
        }
        return max(low - 1, 0)
    }

    /// Updates the index for replacing `range` of `oldText` with `replacement`: later starts
    /// shift, the lines the edit touches are scanned again, and a CR LF pair the edit joins
    /// or splits is handled. `oldText` is the text before the edit and is only read near
    /// the edit. A range past the text is clamped to it. Scales with the touched lines, so
    /// a long line is scanned whole.
    public mutating func replaceRange(
        _ range: Range<Int>, withText replacement: String, in oldText: NSString
    ) {
        let oldLength = oldText.length
        let removedStart = min(max(range.lowerBound, 0), oldLength)
        let removedEnd = min(max(range.upperBound, removedStart), oldLength)
        let replacementUnits = Array(replacement.utf16)

        // Start one line early when the edit follows a CR, which a leading LF would join.
        let firstRescanned = lineIndex(forUnit: removedStart - 1)
        let firstKept = starts.firstIndex { Int($0) > removedEnd } ?? starts.count
        let rescanStart = Int(starts[firstRescanned])
        let rescanEnd = firstKept < starts.count ? Int(starts[firstKept]) : oldLength

        var rescanned = Self.units(of: oldText, rescanStart..<removedStart)
        rescanned += replacementUnits
        rescanned += Self.units(of: oldText, removedEnd..<rescanEnd)
        let isAtTextEnd = firstKept == starts.count
        let newStarts = Self.lineStarts(
            in: rescanned, offset: rescanStart, includingEnd: isAtTextEnd)

        let shift = replacementUnits.count - (removedEnd - removedStart)
        let shiftedTail = starts[firstKept...].map { Self.offset(Int($0) + shift) }
        starts.replaceSubrange(firstRescanned..., with: newStarts + shiftedTail)
    }

    private static func units(of text: NSString, _ range: Range<Int>) -> [UInt16] {
        guard !range.isEmpty else { return [] }
        var units = [UInt16](repeating: 0, count: range.count)
        text.getCharacters(
            &units, range: NSRange(location: range.lowerBound, length: range.count))
        return units
    }

    /// The line starts in `units`, which begin at `offset` in the text: the first one is
    /// `offset` itself. A break at the very end starts a line only when `includingEnd`;
    /// otherwise the following start is one the caller keeps.
    private static func lineStarts(
        in units: [UInt16], offset: Int, includingEnd: Bool
    ) -> [UInt32] {
        var found = [Self.offset(offset)]
        for (index, unit) in units.enumerated() {
            let isBreak =
                unit == lineFeed
                || (unit == carriageReturn
                    && !(index + 1 < units.count && units[index + 1] == lineFeed))
            let next = index + 1
            if isBreak && (next < units.count || includingEnd) {
                found.append(Self.offset(offset + next))
            }
        }
        return found
    }

    private static let lineFeed: UInt16 = 0x0A
    private static let carriageReturn: UInt16 = 0x0D

    private static func offset(_ value: Int) -> UInt32 { UInt32(clamping: value) }
}
