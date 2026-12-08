import Foundation

/// Where the lines and visual rows of a large text begin, kept as one checkpoint about
/// every `checkpointByteSpacing` bytes instead of an offset per line (docs/plans/M9b.md,
/// D-d). A value: a copy taken during the scan stays as it was. Byte offsets count from the
/// start of the file; lines and rows count from 0.
public struct SparseLineIndex: Equatable, Sendable {
    /// The start of a visual row, where a scan can pick up with no other state.
    public struct Checkpoint: Equatable, Sendable {
        public let byteOffset: UInt64
        /// The line the row belongs to.
        public let logicalLine: UInt64
        public let visualRow: UInt64
    }

    let rowRule: VisualRowRule
    let checkpointByteSpacing: UInt64
    /// In text order, never empty: the first is the byte after any byte order mark. Two are
    /// at most the spacing, a segment and a line ending apart.
    public fileprivate(set) var checkpoints: [Checkpoint]
    /// The last row found so far, which the scan continues from.
    public fileprivate(set) var lastRowStart: Checkpoint
    /// The endings of the lines before `lastRowStart`.
    public fileprivate(set) var lineEndings = LineEndingCounts()
    /// Whether the scan reached the end of the text.
    public fileprivate(set) var isComplete = false

    public var encoding: TextEncoding { rowRule.encoding }
    /// The lines found so far, at least 1: an empty text has one empty line, and a text
    /// ending in a line ending has a last, empty one (as `LineStarts` counts them).
    public var logicalLineCount: UInt64 { lastRowStart.logicalLine + 1 }
    public var visualRowCount: UInt64 { lastRowStart.visualRow + 1 }
}

/// Builds a `SparseLineIndex` one chunk at a time. Memory stays at one chunk and the index.
public struct SparseLineScanner: Sendable {
    public static let defaultChunkByteCount = 4 << 20

    /// The index of what has been scanned.
    public private(set) var index: SparseLineIndex

    /// Starts at the first byte after the byte order mark. The sizes are
    /// `LargeTextLimits`'; tests pass small ones.
    public init(
        _ detection: EncodingDetection,
        segmentByteCount: Int = LargeTextLimits.segmentByteCount,
        checkpointByteSpacing: Int = LargeTextLimits.checkpointByteSpacing
    ) {
        let first = SparseLineIndex.Checkpoint(
            byteOffset: UInt64(detection.byteOrderMarkLength), logicalLine: 0, visualRow: 0)
        index = SparseLineIndex(
            rowRule: VisualRowRule(detection.encoding, segmentByteCount: segmentByteCount),
            checkpointByteSpacing: UInt64(checkpointByteSpacing), checkpoints: [first],
            lastRowStart: first)
    }

    /// Reads about `byteCount` bytes of `source` from the last row found and indexes them;
    /// does nothing once the index is complete. Every call takes the same `source`. Blocks
    /// on I/O: call it off the main actor. Throws what `source` throws, and
    /// `ByteSourceError.truncated` if it delivers less than its length, leaving the index
    /// as it was.
    public mutating func scanChunk(
        of source: some ByteReading, byteCount: Int = defaultChunkByteCount
    ) throws {
        guard !index.isComplete else { return }
        let start = index.lastRowStart.byteOffset
        // Enough to settle at least one row, so that every call moves on.
        let smallest = index.rowRule.segmentByteCount + VisualRowRule.lookaheadByteCount
        let end = min(source.length, start + UInt64(max(byteCount, smallest)))
        let chunk = start < end ? try source.readSequential(start..<end) : Data()
        guard start <= end, UInt64(chunk.count) == end - start else {
            throw ByteSourceError.truncated(
                expected: source.length, available: start + UInt64(chunk.count))
        }
        let reachesEnd = end == source.length
        chunk.withUnsafeBytes { addRows(of: $0, reachesEnd: reachesEnd) }
        index.isComplete = reachesEnd
    }

    /// Adds the rows of `chunk`, which starts at the last row found.
    private mutating func addRows(of chunk: UnsafeRawBufferPointer, reachesEnd: Bool) {
        var rows = VisualRowWalker(chunk, rule: index.rowRule, reachesEnd: reachesEnd)
        let chunkOffset = index.lastRowStart.byteOffset
        var line = index.lastRowStart.logicalLine
        var row = index.lastRowStart.visualRow
        var endings = index.lineEndings
        var checkpointDue =
            index.checkpoints[index.checkpoints.count - 1].byteOffset + index.checkpointByteSpacing
        while let rowBreak = rows.next() {
            row += 1
            if let ending = rowBreak.ending {
                line += 1
                switch ending {
                case .lf: endings.lf += 1
                case .crlf: endings.crlf += 1
                case .cr: endings.cr += 1
                }
            }
            let byteOffset = chunkOffset + UInt64(rowBreak.nextRowStart)
            if byteOffset >= checkpointDue {
                index.checkpoints.append(
                    .init(byteOffset: byteOffset, logicalLine: line, visualRow: row))
                checkpointDue = byteOffset + index.checkpointByteSpacing
            }
        }
        index.lastRowStart = .init(
            byteOffset: chunkOffset + UInt64(rows.rowStart), logicalLine: line, visualRow: row)
        index.lineEndings = endings
    }
}
