import Foundation

/// Where the lines and visual rows of a large text begin, kept as one checkpoint about
/// every `checkpointByteSpacing` bytes instead of an offset per line (D76,
/// docs/spec/editors.md#read-only-large-text-viewer). A value: a copy taken during the
/// scan stays as it was. Byte offsets count from the
/// start of the file; lines and rows count from 0.
public struct SparseLineIndex: Equatable, Sendable {
    /// The start of a visual row, where a scan can pick up with no other state.
    public struct Checkpoint: Equatable, Sendable {
        public let byteOffset: UInt64
        /// The line the row belongs to.
        public let logicalLine: UInt64
        public let visualRow: UInt64
        /// Where that line begins, which may be far back: no lookup has to search for it.
        public let lineStartByte: UInt64
        /// The CR LF and CR endings before the row, which a resumed scan counts on from
        /// (the LF ones are the other lines before it).
        let crlfCount: Int
        let crCount: Int
    }

    let rowRule: VisualRowRule
    let checkpointByteSpacing: UInt64
    /// In text order, never empty: the first is the byte after any byte order mark. Two are
    /// at most the spacing, a segment and a line ending apart.
    public fileprivate(set) var checkpoints: [Checkpoint]
    /// The last row found so far, which the scan continues from.
    public fileprivate(set) var lastRowStart: Checkpoint
    /// Whether the scan reached the end of the text.
    public fileprivate(set) var isComplete = false

    public var encoding: TextEncoding { rowRule.encoding }
    /// The lines found so far, at least 1: an empty text has one empty line, and a text
    /// ending in a line ending has a last, empty one (as `LineStarts` counts them).
    public var logicalLineCount: UInt64 { lastRowStart.logicalLine + 1 }
    public var visualRowCount: UInt64 { lastRowStart.visualRow + 1 }
    /// The endings of the lines before `lastRowStart`.
    public var lineEndings: LineEndingCounts {
        let (crlf, cr) = (lastRowStart.crlfCount, lastRowStart.crCount)
        return LineEndingCounts(lf: Int(lastRowStart.logicalLine) - crlf - cr, crlf: crlf, cr: cr)
    }
}

extension SparseLineIndex.Checkpoint {
    /// The start of the row after this one. `rowBreak` counts from `bytesOffset`.
    func following(_ rowBreak: VisualRowBreak, bytesOffset: UInt64) -> Self {
        let byteOffset = bytesOffset + UInt64(rowBreak.nextRowStart)
        return Self(
            byteOffset: byteOffset,
            logicalLine: logicalLine + (rowBreak.ending == nil ? 0 : 1),
            visualRow: visualRow + 1,
            lineStartByte: rowBreak.ending == nil ? lineStartByte : byteOffset,
            crlfCount: crlfCount + (rowBreak.ending == .crlf ? 1 : 0),
            crCount: crCount + (rowBreak.ending == .cr ? 1 : 0))
    }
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
            byteOffset: UInt64(detection.byteOrderMarkLength), logicalLine: 0, visualRow: 0,
            lineStartByte: UInt64(detection.byteOrderMarkLength), crlfCount: 0, crCount: 0)
        index = SparseLineIndex(
            rowRule: VisualRowRule(detection.encoding, segmentByteCount: segmentByteCount),
            checkpointByteSpacing: UInt64(checkpointByteSpacing), checkpoints: [first],
            lastRowStart: first)
    }

    /// Continues `previous` over an edited text read as `detection`, keeping the
    /// checkpoints the edit cannot have moved. `firstChangedByte` is the first byte the two
    /// texts don't share (`PieceTree.firstChangedByte(since:)`), nil if they are identical.
    /// Another encoding or byte order mark starts over. Sizes are `previous`'.
    public init(
        resuming previous: SparseLineIndex, as detection: EncodingDetection,
        firstChangedByte: UInt64?
    ) {
        self.init(
            detection, segmentByteCount: previous.rowRule.segmentByteCount,
            checkpointByteSpacing: Int(previous.checkpointByteSpacing))
        guard detection.encoding == previous.encoding,
            index.checkpoints[0] == previous.checkpoints[0]
        else { return }
        guard let firstChangedByte else {
            index = previous
            return
        }
        // A row start is decided by the bytes before it and the lookahead, so those must
        // be shared; the first checkpoint depends on none.
        let kept = previous.lastCheckpointIndex {
            $0.byteOffset + UInt64(VisualRowRule.lookaheadByteCount) <= firstChangedByte
        }
        index.checkpoints = Array(previous.checkpoints[...kept])
        index.lastRowStart = previous.checkpoints[kept]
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
        var rowStart = index.lastRowStart
        var checkpointDue =
            index.checkpoints[index.checkpoints.count - 1].byteOffset + index.checkpointByteSpacing
        while let rowBreak = rows.next() {
            rowStart = rowStart.following(rowBreak, bytesOffset: chunkOffset)
            if rowStart.byteOffset >= checkpointDue {
                index.checkpoints.append(rowStart)
                checkpointDue = rowStart.byteOffset + index.checkpointByteSpacing
            }
        }
        index.lastRowStart = rowStart
    }
}
