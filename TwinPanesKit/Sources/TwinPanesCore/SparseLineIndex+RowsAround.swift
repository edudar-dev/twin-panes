import Foundation

extension SparseLineIndex {
    /// The byte ranges, line endings included, of rows cut without the scan: `after` rows
    /// from the one holding `byteOffset` and up to `before` ahead of it, as far as the text
    /// goes. The cuts depend only on the text, so a row start of any answer starts a row in
    /// every other. A line of at most the checkpoint spacing, ending included, is cut as the
    /// index cuts it; a longer one may not be.
    ///
    /// Blocks on I/O (call it off the main actor). Reads in proportion to the rows asked
    /// for plus a few checkpoint spacings, however long the lines. Throws what `source`
    /// throws, and `ByteSourceError.truncated` if it delivers less than its length.
    public func rows(
        around byteOffset: UInt64, before: Int, after: Int, in source: some ByteReading
    ) throws -> [Range<UInt64>] {
        let textStart = checkpoints[0].byteOffset
        // Long enough that a CR LF where a block begins ends a line within it.
        let smallest = 2 * VisualRowRule.lookaheadByteCount
        let unitSize = CodeUnitLayout(encoding).size
        let blocks = RowBlocks(
            source: source, rule: rowRule, textStart: textStart,
            textEnd: max(textStart, source.length),
            byteCount: UInt64(max(Int(checkpointByteSpacing), smallest) / unitSize * unitSize))
        return try blocks.rows(around: byteOffset, before: before, after: after)
    }
}

/// The text in blocks of one size, each with at most one anchor, a row start found from
/// bytes at the block alone: its first line start, or where one line covers it the
/// character boundary at its start. The rows from an anchor to the next are the row rule's,
/// so they are the same whichever byte they are cut for.
private struct RowBlocks<Source: ByteReading> {
    let source: Source
    let rule: VisualRowRule
    let textStart: UInt64
    let textEnd: UInt64
    let byteCount: UInt64

    func rows(around byteOffset: UInt64, before: Int, after: Int) throws -> [Range<UInt64>] {
        let offset = min(max(byteOffset, textStart), textEnd)
        // An anchor may be a few bytes ahead of its block, never a whole block.
        var block = (offset - textStart + UInt64(VisualRowRule.lookaheadByteCount)) / byteCount
        // The first block's anchor is the text's start, so this ends there at the latest.
        var first = textStart
        while block > 0 {
            if let start = try anchor(of: block), start <= offset {
                first = start
                break
            }
            block -= 1
        }
        var next = try anchor(of: block + 1)
        var rows = try self.rows(from: first, to: next)
        var held = rows.lastIndex { $0.lowerBound <= offset } ?? 0
        var earlier = block
        while held < before, earlier > 0 {
            earlier -= 1
            guard let start = try anchor(of: earlier) else { break }
            let ahead = try self.rows(from: start, to: first)
            rows.insert(contentsOf: ahead, at: 0)
            held += ahead.count
            first = start
        }
        var later = block + 1
        while rows.count - held < after, let start = next {
            later += 1
            next = try anchor(of: later)
            rows += try self.rows(from: start, to: next)
        }
        return Array(rows[(held - min(held, before))..<(held + min(rows.count - held, after))])
    }

    /// Nil for a block past the text, or one no line starts in before the text ends.
    private func anchor(of block: UInt64) throws -> UInt64? {
        guard block > 0 else { return textStart }
        let blockStart = textStart + block * byteCount
        guard blockStart < textEnd else { return nil }
        let blockEnd = blockStart + byteCount
        // From a little before, to see what precedes the block.
        let from = blockStart - UInt64(VisualRowRule.lookaheadByteCount)
        let end = min(textEnd, blockEnd + UInt64(VisualRowRule.lookaheadByteCount))
        return try bytes(from..<end).withUnsafeBytes { raw in
            var walker = VisualRowWalker(raw, rule: rule, reachesEnd: end == textEnd)
            while let rowBreak = walker.next() {
                let start = from + UInt64(rowBreak.nextRowStart)
                guard rowBreak.ending != nil, start >= blockStart else { continue }
                if start < blockEnd || start == textEnd { return start }
                break
            }
            guard blockEnd < textEnd else { return nil }
            let cut = rule.characterStart(atOrBefore: Int(blockStart - from), in: raw)
            return from + UInt64(cut)
        }
    }

    /// The rows from the row start `start` up to `limit`, where the last is cut off; with no
    /// limit, to the end of the text, whose last row may be empty.
    private func rows(from start: UInt64, to limit: UInt64?) throws -> [Range<UInt64>] {
        // Past the limit as far as it takes to settle a row that begins before it.
        let reach = UInt64(rule.segmentByteCount + VisualRowRule.lookaheadByteCount)
        let end = min(textEnd, (limit ?? textEnd) + reach)
        return try bytes(start..<end).withUnsafeBytes { raw in
            var walker = VisualRowWalker(raw, rule: rule, reachesEnd: end == textEnd)
            var rows: [Range<UInt64>] = []
            var rowStart = start
            while rowStart < limit ?? .max {
                guard let rowBreak = walker.next() else {
                    // The text's last row, which a segment longer than a block lets run on.
                    rows.append(rowStart..<(limit ?? textEnd))
                    break
                }
                let following = start + UInt64(rowBreak.nextRowStart)
                rows.append(rowStart..<min(following, limit ?? following))
                rowStart = following
            }
            return rows
        }
    }

    private func bytes(_ range: Range<UInt64>) throws -> Data {
        try SparseLineIndex.bytes(range, of: source)
    }
}
