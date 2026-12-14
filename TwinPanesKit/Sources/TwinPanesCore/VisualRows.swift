import Darwin

private let lineFeedUnit: UInt16 = 0x0A
private let carriageReturnUnit: UInt16 = 0x0D

/// Where the large-text viewer's visual rows begin (D76,
/// docs/spec/editors.md#read-only-large-text-viewer): after LF, CR
/// or CR LF, and inside a line longer than `segmentByteCount` at the last character
/// boundary within that many bytes. A line ending doesn't count towards them, so it never
/// makes a row of its own. The index scan and every lookup from its checkpoints go through
/// this one definition, so that they agree on the rows.
struct VisualRowRule: Equatable, Sendable {
    /// A row start at `offset` is decided by the bytes before `offset` plus this, and by
    /// those after the previous row start.
    static let lookaheadByteCount = 4

    /// The smallest segment: it holds any one character.
    static let minimumSegmentByteCount = 4

    let encoding: TextEncoding
    /// In whole code units.
    let segmentByteCount: Int

    init(_ encoding: TextEncoding, segmentByteCount: Int = LargeTextLimits.segmentByteCount) {
        precondition(segmentByteCount >= Self.minimumSegmentByteCount, "segment too small")
        let unitSize = CodeUnitLayout(encoding).size
        self.encoding = encoding
        self.segmentByteCount = segmentByteCount / unitSize * unitSize
    }

    /// The last character boundary at or before `offset`, so never inside a UTF-8 sequence
    /// or a UTF-16 surrogate pair. `offset` is on a code unit of `bytes`, which start on one.
    /// Bytes that form no character may be cut anywhere: they decode one by one.
    func characterStart(atOrBefore offset: Int, in bytes: UnsafeRawBufferPointer) -> Int {
        switch encoding {
        case .utf8: utf8CharacterStart(atOrBefore: offset, in: bytes)
        case .utf16LittleEndian, .utf16BigEndian:
            utf16CharacterStart(atOrBefore: offset, in: bytes)
        case .windowsLatin1, .isoLatin1, .macRoman: offset
        }
    }

    /// Where to enter a text at `offset`, a code unit of `bytes`, without knowing where
    /// its line began: the last line start at or before it, else (the line is longer than
    /// `bytes` reach back) the last character boundary with text after it. `startsText`
    /// says that `bytes` start where the text does; otherwise their first unit only tells
    /// what precedes the second.
    func entryRowStart(
        atOrBefore offset: Int, in bytes: UnsafeRawBufferPointer, startsText: Bool
    ) -> Int {
        let layout = CodeUnitLayout(encoding)
        func unit(at offset: Int) -> UInt16? {
            offset + layout.size <= bytes.count ? layout.unit(at: offset, in: bytes) : nil
        }
        var start = offset
        while start > 0 {
            switch unit(at: start - layout.size) {
            case lineFeedUnit: return start
            case carriageReturnUnit where unit(at: start) != lineFeedUnit: return start
            default: start -= layout.size
            }
        }
        if startsText { return 0 }
        var cut = offset
        while cut > 0, [nil, lineFeedUnit, carriageReturnUnit].contains(unit(at: cut)) {
            cut -= layout.size
        }
        return characterStart(atOrBefore: cut, in: bytes)
    }

    private func utf8CharacterStart(
        atOrBefore offset: Int, in bytes: UnsafeRawBufferPointer
    ) -> Int {
        guard bytes[offset] & 0xC0 == 0x80 else { return offset }
        var lead = offset - 1
        // A sequence has at most three continuation bytes.
        while lead >= 0, offset - lead <= 3 {
            let byte = bytes[lead]
            if byte & 0xC0 != 0x80 {
                let sequenceLength = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
                return sequenceLength > offset - lead ? lead : offset
            }
            lead -= 1
        }
        return offset
    }

    private func utf16CharacterStart(
        atOrBefore offset: Int, in bytes: UnsafeRawBufferPointer
    ) -> Int {
        let layout = CodeUnitLayout(encoding)
        guard offset >= layout.size, offset + layout.size <= bytes.count,
            UTF16.isTrailSurrogate(layout.unit(at: offset, in: bytes)),
            UTF16.isLeadSurrogate(layout.unit(at: offset - layout.size, in: bytes))
        else { return offset }
        return offset - layout.size
    }
}

/// The end of a visual row.
struct VisualRowBreak {
    let nextRowStart: Int
    /// The line ending that closed the row; nil where the line continues on the next row.
    let ending: LineEnding?
}

/// Steps through the visual rows of bytes that start at a row start.
struct VisualRowWalker {
    private(set) var rowStart = 0

    private let bytes: UnsafeRawBufferPointer
    private let rule: VisualRowRule
    private let reachesEnd: Bool
    private let unitSize: Int
    private let lineFeed: LineEndingFinder
    private let carriageReturn: LineEndingFinder
    /// The next of each at or after `rowStart`, or one before it that is yet to be sought
    /// again. Kept across rows, so that each byte is searched once however short they are.
    private var nextLineFeed = -1
    private var nextReturn = -1

    /// `reachesEnd` says that the text ends where `bytes` do.
    init(_ bytes: UnsafeRawBufferPointer, rule: VisualRowRule, reachesEnd: Bool) {
        let layout = CodeUnitLayout(rule.encoding)
        self.bytes = bytes
        self.rule = rule
        self.reachesEnd = reachesEnd
        unitSize = layout.size
        lineFeed = LineEndingFinder(lineFeedUnit, layout)
        carriageReturn = LineEndingFinder(carriageReturnUnit, layout)
    }

    /// Moves to the next row, or returns nil: the row at `rowStart` is the text's last, or
    /// `bytes` end too early to settle where it ends. Given at least `segmentByteCount`
    /// plus `lookaheadByteCount` bytes, the first call settles it.
    mutating func next() -> VisualRowBreak? {
        if nextLineFeed < rowStart { nextLineFeed = lineFeed.offset(in: bytes, from: rowStart) }
        if nextReturn < rowStart { nextReturn = carriageReturn.offset(in: bytes, from: rowStart) }
        let ending = nextLineFeed < nextReturn ? nextLineFeed : nextReturn
        let segmentEnd = rowStart + rule.segmentByteCount
        let found: VisualRowBreak
        if ending <= segmentEnd, ending < bytes.count {
            let after = ending + unitSize
            if ending == nextLineFeed {
                found = VisualRowBreak(nextRowStart: after, ending: .lf)
            } else if after == nextLineFeed, after < bytes.count {
                found = VisualRowBreak(nextRowStart: after + unitSize, ending: .crlf)
            } else if after + unitSize <= bytes.count || reachesEnd {
                found = VisualRowBreak(nextRowStart: after, ending: .cr)
            } else {
                return nil
            }
        } else {
            // The line goes on past the segment only if what follows is not its ending.
            guard segmentEnd + unitSize <= bytes.count || reachesEnd && segmentEnd < bytes.count
            else { return nil }
            let cut = rule.characterStart(atOrBefore: segmentEnd, in: bytes)
            found = VisualRowBreak(nextRowStart: cut, ending: nil)
        }
        rowStart = found.nextRowStart
        return found
    }
}

/// Finds LF or CR as one code unit of an encoding with `memchr`: a loop over the units is
/// several times slower in Debug builds (D76).
private struct LineEndingFinder {
    private let unitSize: Int
    private let searchedByte: Int32
    private let searchedByteIndex: Int

    init(_ unit: UInt16, _ layout: CodeUnitLayout) {
        let encoded = layout.bytes(of: unit)
        unitSize = encoded.count
        // The unit's other byte in UTF-16 is zero, too common to search for.
        searchedByteIndex = encoded.firstIndex { $0 != 0 } ?? 0
        searchedByte = Int32(encoded[searchedByteIndex])
    }

    /// Where the next such unit at or after `start` begins, or `bytes.count` if none does.
    /// `bytes` start on a unit boundary, which hits must keep to.
    func offset(in bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        guard let base = bytes.baseAddress else { return bytes.count }
        var from = start
        while from < bytes.count,
            let hit = memchr(base + from, searchedByte, bytes.count - from)
        {
            let found = base.distance(to: UnsafeRawPointer(hit))
            if unitSize == 1 { return found }
            let unitStart = found - searchedByteIndex
            if unitStart % unitSize == 0, unitStart + unitSize <= bytes.count,
                bytes[unitStart + 1 - searchedByteIndex] == 0
            {
                return unitStart
            }
            from = found + 1
        }
        return bytes.count
    }
}
