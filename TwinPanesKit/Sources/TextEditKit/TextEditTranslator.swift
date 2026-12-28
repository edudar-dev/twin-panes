import Foundation
import TwinPanesCore

/// One part of a text edit: `range`, in UTF-16 units of the text before the edit, becomes
/// `text`.
public struct TextReplacement: Equatable, Sendable {
    public let range: Range<Int>
    public let text: String

    public init(_ range: Range<Int>, with text: String) {
        self.range = range
        self.text = text
    }
}

/// An edit of the text view's storage (D71, docs/spec/editors.md#editable-text-mode): one replacement, or several
/// for a multi-selection, all against the text before the edit.
public struct TextEdit: Equatable, Sendable {
    public let replacements: [TextReplacement]

    /// Nil when a range is negative, or a replacement starts before the one before it ends.
    /// Ranges may touch, as `RangeReplacement`'s do, and inserts at one offset keep their
    /// order.
    public init?(_ replacements: [TextReplacement]) {
        var previousEnd = 0
        for replacement in replacements {
            guard replacement.range.lowerBound >= previousEnd else { return nil }
            previousEnd = replacement.range.upperBound
        }
        self.replacements = replacements
    }
}

/// The units on each side of an edit's new text to decode again with it.
public struct NeighbourUnits: Equatable, Sendable {
    public let before: Int
    /// Nil for all that follows, to the end of the text.
    public let after: Int?

    public init(before: Int, after: Int?) {
        self.before = before
        self.after = after
    }
}

/// Turns storage edits into byte edits for the session and keeps the text indexes in step
/// (D-e). A pure value: `translate` answers, `apply` is the one place that changes the
/// indexes, once the storage has changed.
public struct TextEditTranslator: Sendable {
    public let encoding: TextEncoding
    /// The bytes of the byte order mark; the map counts from after it, the file from before.
    public let byteOrderMarkLength: Int

    public init(encoding: TextEncoding, byteOrderMarkLength: Int) {
        self.encoding = encoding
        self.byteOrderMarkLength = byteOrderMarkLength
    }

    /// The file byte ranges `edit` replaces, with the encoded replacements, in order. Never
    /// touches the byte order mark. Deleting a placeholder deletes exactly its bytes (D-c).
    /// A range boundary inside a surrogate pair widens to the whole pair, which is the
    /// character the bytes hold. The failure is the first character, in order, that the
    /// encoding can't hold: the edit is refused (D-h). `text` and `map` describe the text
    /// before the edit.
    public func translate(
        _ edit: TextEdit, in text: NSString, map: TextByteMap
    ) -> Result<[RangeReplacement], UnencodableCharacter> {
        let offsets = byteOffsets(for: edit, in: text, map: map)
        let shift = UInt64(byteOrderMarkLength)
        var byteEdits: [RangeReplacement] = []
        byteEdits.reserveCapacity(edit.replacements.count)
        for (index, replacement) in edit.replacements.enumerated() {
            let encoded: Data
            do {
                encoded = try TextEncoder.encode(replacement.text, as: encoding)
            } catch {
                return .failure(error)
            }
            let start = offsets[2 * index]
            let end = offsets[2 * index + 1]
            byteEdits.append(
                RangeReplacement(UInt64(start) + shift..<UInt64(end) + shift, with: encoded))
        }
        return .success(byteEdits)
    }

    /// Keep isolated edits local. Widening two edits inside the same surrogate pair
    /// can also make their boundaries overlap, so those need independent lookups.
    private func byteOffsets(for edit: TextEdit, in text: NSString, map: TextByteMap) -> [Int] {
        var positions: [Int] = []
        positions.reserveCapacity(2 * edit.replacements.count)
        var ordered = true
        for replacement in edit.replacements {
            let range = Self.wholeCharacters(replacement.range, in: text)
            if let previous = positions.last, range.lowerBound < previous { ordered = false }
            positions.append(range.lowerBound)
            positions.append(range.upperBound)
        }
        guard ordered, edit.replacements.count > 1 else {
            return positions.map { map.byteOffset(forUnit: $0, in: text) }
        }
        return map.byteOffsets(forSortedUnits: positions, in: text)
    }

    private static let lineFeed: UInt16 = 0x0A
    private static let carriageReturn: UInt16 = 0x0D

    /// Whether `replacement`, made in a text of `textLength` UTF-16 units, leaves the file
    /// needing a final line ending (D-g): it inserts text at the end of the text, and that
    /// text doesn't end with CR or LF. Deletions and edits elsewhere never do.
    public static func leavesNoFinalLineEnding(
        _ replacement: TextReplacement, inTextOfLength textLength: Int
    ) -> Bool {
        guard replacement.range.upperBound == textLength, let last = replacement.text.utf16.last
        else { return false }
        return last != Self.lineFeed && last != Self.carriageReturn
    }

    /// Updates `map` and `lineStarts` after the storage changed from `oldText` to `newText`
    /// by `edit`. A single replacement reads only near the edit; several make one copy of
    /// `oldText`, because each index reads the text between the parts.
    public func apply(
        _ edit: TextEdit, to map: inout TextByteMap, lineStarts: inout LineStarts,
        oldText: NSString, newText: NSString
    ) {
        if edit.replacements.count == 1, let replacement = edit.replacements.first {
            let units = characterRange(replacement.range, in: oldText)
            updateLineStarts(&lineStarts, replacing: units, with: replacement, in: oldText)
            updateMap(&map, replacing: units, with: replacement, in: newText)
            return
        }
        // Last part first, so the earlier parts' offsets stay valid in the shrinking copy.
        let working = NSMutableString(string: oldText as String)
        for replacement in edit.replacements.reversed() {
            let units = characterRange(replacement.range, in: working)
            updateLineStarts(&lineStarts, replacing: units, with: replacement, in: working)
            working.replaceCharacters(in: NSRange(units), with: replacement.text)
            updateMap(&map, replacing: units, with: replacement, in: working)
        }
    }

    /// `range` widened to whole characters, which is what an edit of it replaces.
    public func characterRange(_ range: Range<Int>, in text: NSString) -> Range<Int> {
        Self.wholeCharacters(range, in: text)
    }

    /// The first half of `apply` for one replacement, for a caller that can read the text
    /// only until the storage changes: `oldText` is the text before the edit, `units` the
    /// `characterRange` the replacement replaces.
    public func updateLineStarts(
        _ lineStarts: inout LineStarts, replacing units: Range<Int>,
        with replacement: TextReplacement, in oldText: NSString
    ) {
        lineStarts.replaceRange(units, withText: replacement.text, in: oldText)
    }

    /// The second half of `apply` for one replacement: `newText` is the text after the edit.
    public func updateMap(
        _ map: inout TextByteMap, replacing units: Range<Int>,
        with replacement: TextReplacement, in newText: NSString
    ) {
        map.replace(units: units, with: Self.inserted(replacement), in: newText)
    }

    /// The most placeholders that can take part in one character: a UTF-8 sequence has at
    /// most four bytes, each its own placeholder when ill-formed.
    private static let longestCharacterUnits = 4

    /// The stretch of the text after `replacement` that a fresh decode of the file may read
    /// differently from the text the edit left (D-c, D-e), as the units it takes on each side
    /// of the new text; nil for the ordinary edit, which needs no decoding again. `units` is
    /// `characterRange` of the replacement and `map` describes the text before the edit.
    ///
    /// Typed text is whole characters, so it separates what lies on its two sides; only
    /// deleting text can join the placeholders next to it into a character, in the encodings
    /// that have multi-unit characters. The window takes the placeholders touching the
    /// deleted text, up to the longest character on each side.
    ///
    /// The other case is typing after the odd trailing byte of a UTF-16 file: the byte pairs
    /// with the first typed byte, so every unit typed, and the final line ending that goes
    /// with it, is read one byte out of step. The window is the byte and all that follows.
    public func unitsToDecodeAgain(
        afterReplacing units: Range<Int>, with replacement: TextReplacement, map: TextByteMap
    ) -> NeighbourUnits? {
        if isTypingAfterOddTrailingByte(at: units, in: map) {
            return NeighbourUnits(before: 1, after: nil)
        }
        guard replacement.text.isEmpty, !units.isEmpty, hasMultiUnitCharacters,
            map.placeholderByteCount(atUnit: units.lowerBound - 1) != nil,
            map.placeholderByteCount(atUnit: units.upperBound) != nil
        else { return nil }
        let before = Self.placeholderRunLength(
            from: units.lowerBound - 1, step: -1, in: map)
        let after = Self.placeholderRunLength(from: units.upperBound, step: 1, in: map)
        return NeighbourUnits(before: before, after: after)
    }

    private static let oddTrailingByteCount = 1

    private func isTypingAfterOddTrailingByte(at units: Range<Int>, in map: TextByteMap) -> Bool {
        guard encoding == .utf16LittleEndian || encoding == .utf16BigEndian,
            units.lowerBound == map.unitCount
        else { return false }
        return map.placeholderByteCount(atUnit: units.lowerBound - 1) == Self.oddTrailingByteCount
    }

    /// UTF-8 and UTF-16 have characters of several code units, which ill-formed units
    /// next to each other can complete; the single-byte encodings don't.
    private var hasMultiUnitCharacters: Bool {
        switch encoding {
        case .utf8, .utf16LittleEndian, .utf16BigEndian: true
        case .windowsLatin1, .isoLatin1, .macRoman: false
        }
    }

    /// How many consecutive placeholders start at `unit`, walking by `step`, up to the
    /// longest character.
    private static func placeholderRunLength(from unit: Int, step: Int, in map: TextByteMap) -> Int
    {
        var length = 0
        while length < longestCharacterUnits,
            map.placeholderByteCount(atUnit: unit + step * length) != nil
        {
            length += 1
        }
        return length
    }

    private static func inserted(_ replacement: TextReplacement) -> DecodedText {
        DecodedText(text: replacement.text, placeholders: [])
    }

    private static func wholeCharacters(_ range: Range<Int>, in text: NSString) -> Range<Int> {
        let lower =
            isInsideSurrogatePair(at: range.lowerBound, in: text)
            ? range.lowerBound - 1 : range.lowerBound
        let upper =
            isInsideSurrogatePair(at: range.upperBound, in: text)
            ? range.upperBound + 1 : range.upperBound
        return lower..<upper
    }

    private static func isInsideSurrogatePair(at unit: Int, in text: NSString) -> Bool {
        unit > 0 && unit < text.length && UTF16.isLeadSurrogate(text.character(at: unit - 1))
            && UTF16.isTrailSurrogate(text.character(at: unit))
    }
}
