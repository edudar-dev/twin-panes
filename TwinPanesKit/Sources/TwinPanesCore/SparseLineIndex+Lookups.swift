import Foundation

/// Lookups (D76, docs/spec/editors.md#read-only-large-text-viewer). Each takes the text
/// the index was scanned from
/// and blocks on I/O (call it off the main actor). A lookup of one row or line reads at most
/// one checkpoint span: the checkpoint spacing, a segment, a line ending and the lookahead.
/// `rows(_:in:)` reads the spans holding the rows asked for. They throw what `source`
/// throws, and `ByteSourceError.truncated` if it has become shorter than what they need.
///
/// Rows are answered up to the frontier, `lastRowStart`: until `isComplete`, where that row
/// ends is not known, so it and everything after it give nil.
extension SparseLineIndex {
    public struct Row: Equatable, Sendable {
        public let start: Checkpoint
        /// Up to the next row's start, so with the line ending.
        public let byteRange: Range<UInt64>
        /// The line ending that closes the row; nil where the line goes on, and at the end.
        public let ending: LineEnding?
    }

    /// The row numbered `visualRow`; nil past the last or the frontier.
    public func row(_ visualRow: UInt64, in source: some ByteReading) throws -> Row? {
        guard visualRow < lastRowStart.visualRow else {
            return visualRow == lastRowStart.visualRow ? try finalRow(in: source) : nil
        }
        let checkpoint = lastCheckpointIndex { $0.visualRow <= visualRow }
        return try firstRow(from: checkpoint, in: source) { row, _ in
            row.visualRow == visualRow
        }?.row
    }

    /// The rows numbered `visualRows`, ending early at the last or the frontier. Reads and
    /// walks the checkpoint spans that hold them once, so also what the rows asked cover.
    public func rows(_ visualRows: Range<UInt64>, in source: some ByteReading) throws -> [Row] {
        var found: [Row] = []
        let beforeFrontier = min(visualRows.upperBound, lastRowStart.visualRow)
        if visualRows.lowerBound < beforeFrontier {
            let first = lastCheckpointIndex { $0.visualRow <= visualRows.lowerBound }
            let last = lastCheckpointIndex { $0.visualRow < beforeFrontier }
            try walkRows(from: first, throughSpanOf: last, in: source) { row, _ in
                if row.start.visualRow >= visualRows.lowerBound { found.append(row) }
                return row.start.visualRow + 1 < beforeFrontier
            }
        }
        if visualRows.contains(lastRowStart.visualRow), let final = try finalRow(in: source) {
            found.append(final)
        }
        return found
    }

    /// The row holding the byte at `byteOffset`: a byte order mark belongs to the first row
    /// and the offset at the end of the text to the last. Nil past that or the frontier.
    public func row(
        containing byteOffset: UInt64, in source: some ByteReading
    ) throws -> Row? {
        // A byte order mark counts as the text's first byte.
        let offset = max(byteOffset, checkpoints[0].byteOffset)
        guard offset < lastRowStart.byteOffset else {
            let final = try finalRow(in: source)
            return offset <= source.length ? final : nil
        }
        let checkpoint = lastCheckpointIndex { $0.byteOffset <= offset }
        return try firstRow(from: checkpoint, in: source) { _, next in
            offset < next.byteOffset
        }?.row
    }

    /// The first row of line `logicalLine`; nil if no such line has been found. Known for
    /// the frontier's own line too, unlike its rows' ends.
    public func lineStart(
        _ logicalLine: UInt64, in source: some ByteReading
    ) throws -> Checkpoint? {
        guard logicalLine <= lastRowStart.logicalLine else { return nil }
        guard logicalLine > 0 else { return checkpoints[0] }
        // The line begins after this checkpoint and no later than the next one.
        let checkpoint = lastCheckpointIndex { $0.logicalLine < logicalLine }
        return try firstRow(from: checkpoint, in: source) { _, next in
            next.logicalLine == logicalLine
        }?.next
    }

    /// Where to start showing the text around `byteOffset` before the scan has got there:
    /// the start of its line if that is within a segment, else a character boundary at most
    /// a few bytes back, which need not be where the scan will cut the line. Never inside a
    /// character or a CR LF. Reads at most a segment.
    public func approximateRowStart(
        atOrBefore byteOffset: UInt64, in source: some ByteReading
    ) throws -> UInt64 {
        let textStart = checkpoints[0].byteOffset
        guard source.length > textStart else { return textStart }
        let unitSize = UInt64(CodeUnitLayout(encoding).size)
        let target = max(textStart, min(byteOffset, source.length))
        let aligned = target - (target - textStart) % unitSize
        // One unit more than a segment, to see what precedes the farthest line start.
        let segment = UInt64(rowRule.segmentByteCount)
        let reach = segment + unitSize
        let from = aligned - min(aligned - textStart, reach)
        let bytes = try Self.bytes(from..<min(source.length, aligned + unitSize), of: source)
        let entry = bytes.withUnsafeBytes {
            rowRule.entryRowStart(
                atOrBefore: Int(aligned - from), in: $0,
                startsText: aligned - textStart <= segment)
        }
        return from + UInt64(entry)
    }

    /// The position in `checkpoints` of the last one `isEarlyEnough` accepts, or of the
    /// first. It must accept a prefix of them.
    func lastCheckpointIndex(where isEarlyEnough: (Checkpoint) -> Bool) -> Int {
        var (low, high) = (0, checkpoints.count)
        while high - low > 1 {
            let middle = (low + high) / 2
            if isEarlyEnough(checkpoints[middle]) { low = middle } else { high = middle }
        }
        return low
    }

    /// The row at the frontier, whose end is known once it is the end of the text.
    private func finalRow(in source: some ByteReading) throws -> Row? {
        guard isComplete else { return nil }
        guard source.length >= lastRowStart.byteOffset else {
            throw ByteSourceError.truncated(
                expected: lastRowStart.byteOffset, available: source.length)
        }
        return Row(
            start: lastRowStart, byteRange: lastRowStart.byteOffset..<source.length, ending: nil)
    }

    /// Walks the rows from a checkpoint to the next one (or the frontier) and returns the
    /// first that `isWanted` accepts, with the start of the row after it.
    private func firstRow(
        from checkpoint: Int, in source: some ByteReading,
        where isWanted: (_ row: Checkpoint, _ next: Checkpoint) -> Bool
    ) throws -> (row: Row, next: Checkpoint)? {
        var found: (row: Row, next: Checkpoint)?
        try walkRows(from: checkpoint, throughSpanOf: checkpoint, in: source) { row, next in
            if isWanted(row.start, next) { found = (row, next) }
            return found == nil
        }
        return found
    }

    /// Hands `visit` each row, with the next one's start, from checkpoint `first` to the end
    /// of checkpoint `last`'s span, until it returns false. One read.
    private func walkRows(
        from first: Int, throughSpanOf last: Int, in source: some ByteReading,
        visit: (_ row: Row, _ next: Checkpoint) -> Bool
    ) throws {
        var start = checkpoints[first]
        let from = start.byteOffset
        let limit =
            last + 1 < checkpoints.count
            ? checkpoints[last + 1].byteOffset : lastRowStart.byteOffset
        guard source.length >= limit else {
            throw ByteSourceError.truncated(expected: limit, available: source.length)
        }
        let end = min(source.length, limit + UInt64(VisualRowRule.lookaheadByteCount))
        let bytes = try Self.bytes(from..<end, of: source)
        bytes.withUnsafeBytes { raw in
            var rows = VisualRowWalker(raw, rule: rowRule, reachesEnd: end == source.length)
            while let rowBreak = rows.next() {
                let next = start.following(rowBreak, bytesOffset: from)
                let row = Row(
                    start: start, byteRange: start.byteOffset..<next.byteOffset,
                    ending: rowBreak.ending)
                guard visit(row, next) else { return }
                start = next
            }
        }
    }

    static func bytes(_ range: Range<UInt64>, of source: some ByteReading) throws -> Data {
        let bytes = try source.read(range)
        guard bytes.count == range.count else {
            throw ByteSourceError.truncated(
                expected: range.upperBound, available: range.lowerBound + UInt64(bytes.count))
        }
        return bytes
    }
}
