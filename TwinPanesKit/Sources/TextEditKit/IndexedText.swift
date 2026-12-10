import Foundation
import TwinPanesCore

/// A file's text with as much of its line index as there is yet, read and decoded as the
/// virtualized surface shows it (`docs/plans/M9b.md`, D-d, D-e, D-h). A value, so what a
/// request takes off the main actor stays as it was while indexing goes on.
///
/// The methods answer as `VirtualTextContent`'s requests do. Each blocks on I/O (call it off
/// the main actor) and throws what `source` throws, `ByteSourceError.truncated` if it
/// delivers less than asked.
struct IndexedText: Sendable {
    /// The whole file, byte order mark included.
    let source: any ByteReading
    /// Of `source`, complete or not.
    var index: SparseLineIndex

    var extent: VirtualTextExtent { VirtualTextExtent(index, textByteCount: source.length) }

    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?
    ) throws -> [VirtualTextRow] {
        try decoded(
            index.rows(numbers, in: source).map { row in
                let isPinned = row.start.visualRow == pinned?.number
                let from = isPinned ? pinned?.start : nil
                // The label is the exact row's, however far in it is shown from.
                let beginsLine = row.start.byteOffset == row.start.lineStartByte
                return Segment(
                    bytes: (from ?? row.byteRange.lowerBound)..<row.byteRange.upperBound,
                    label: beginsLine ? .line(row.start.logicalLine + 1) : .continuation)
            })
    }

    func rows(around byte: UInt64, before: Int, after: Int) throws -> VirtualTextWindowRows {
        let ranges = try index.rows(around: byte, before: before, after: after, in: source)
        let window = VirtualTextRowWindow(
            rowStarts: ranges.map(\.lowerBound),
            end: ranges.last?.upperBound ?? extent.textBytes.lowerBound)
        let rows = try decoded(ranges.map { Segment(bytes: $0, label: .pending) })
        return VirtualTextWindowRows(window: window, rows: rows)
    }

    func position(holding byte: UInt64) throws -> VirtualTextRowPosition? {
        try index.row(containing: byte, in: source).map {
            VirtualTextRowPosition(number: $0.start.visualRow, start: $0.byteRange.lowerBound)
        }
    }

    func string(in bytes: Range<UInt64>) throws -> String {
        // A one-off read of up to Copy's limit must not evict the pages in view.
        let read = try complete(source.readSequential(bytes), of: bytes)
        // A UTF-16 range from inside a code unit would shift every unit after it.
        let offsetInText = bytes.lowerBound - extent.textBytes.lowerBound
        let cutsUnit = isUTF16 && !offsetInText.isMultiple(of: 2)
        let text = TextDecoder.decode(read.dropFirst(cutsUnit ? 1 : 0), as: index.encoding).text
        return cutsUnit ? "\u{FFFD}" + text : text
    }

    /// The status line's position and selection for `selected`, which lies in the text.
    /// Counting reads at most `scanByteCount` bytes for each.
    func caretReport(selecting selected: Range<UInt64>) throws -> LargeTextCaretReport {
        LargeTextCaretReport(
            position: try position(ofCaret: selected.lowerBound),
            selection: selected.isEmpty ? nil : try counted(selected))
    }

    /// Where Go to Line puts the caret for `target`, clamped as `LineColumn.offset` clamps:
    /// a line past the last is the last, and a column past its line's end is that end. Nil
    /// while the index has not got there. Reads about `scanByteCount` bytes of the line.
    func caretByte(at target: LineColumn) throws -> UInt64? {
        var line = UInt64(max(target.line, 1) - 1)
        if index.isComplete { line = min(line, index.logicalLineCount - 1) }
        guard let start = try index.lineStart(line, in: source)?.byteOffset else { return nil }
        // Past the limit by a character, so that none within it is cut by the read.
        let end = min(source.length, start + scanByteCount + Self.longestCharacterByteCount)
        let read = try complete(source.read(start..<end), of: start..<end)
        let decoded = TextDecoder.decode(read, as: index.encoding)
        let offsets = TextByteMap(decoded, encoding: index.encoding)
            .boundaryByteOffsets(in: decoded.text as NSString)
        var unit = 0
        for character in decoded.text.prefix(max(target.column, 1) - 1) {
            let next = unit + character.utf16.count
            // The index's line endings only: `isNewline` also takes U+2028 and others.
            let endsLine = character == "\n" || character == "\r" || character == "\r\n"
            guard !endsLine, offsets[next] <= scanByteCount else { break }
            unit = next
        }
        let caret = start + UInt64(offsets[unit])
        // Not before its row is exact, so that the view can show its line number.
        return extent.isNumbered(caret) ? caret : nil
    }

    private static let longestCharacterByteCount: UInt64 = 4

    private var isUTF16: Bool {
        index.encoding == .utf16LittleEndian || index.encoding == .utf16BigEndian
    }

    /// Counting characters decodes the text, so only `LineColumn.scanLimit` code units of
    /// it are read (PLAN.md §3).
    private var scanByteCount: UInt64 {
        UInt64(LineColumn.scanLimit * (isUTF16 ? 2 : 1))
    }

    private func position(ofCaret caret: UInt64) throws -> LargeTextStatus.Position {
        guard let row = try index.row(containing: caret, in: source) else { return .pending }
        let lineStart = row.start.lineStartByte
        let before = try characters(in: lineStart..<max(lineStart, caret))
        return .known(
            line: row.start.logicalLine + 1, column: before.count + 1,
            isColumnTruncated: before.isTruncated)
    }

    private func counted(_ selected: Range<UInt64>) throws -> LargeTextStatus.Selection {
        let characters = try characters(in: selected)
        return LargeTextStatus.Selection(
            byteCount: UInt64(selected.count), characterCount: characters.count,
            isCharacterCountTruncated: characters.isTruncated)
    }

    private func characters(in bytes: Range<UInt64>) throws -> (count: Int, isTruncated: Bool) {
        let end = min(bytes.upperBound, bytes.lowerBound + scanByteCount)
        let count = bytes.isEmpty ? 0 : try string(in: bytes.lowerBound..<end).count
        return (count, end < bytes.upperBound)
    }

    private struct Segment {
        let bytes: Range<UInt64>
        let label: VirtualTextRowLabel
    }

    /// Decodes `segments`, ascending and adjacent but for a pinned one's cut, from one read.
    private func decoded(_ segments: [Segment]) throws -> [VirtualTextRow] {
        guard let first = segments.first, let last = segments.last else { return [] }
        let span = first.bytes.lowerBound..<last.bytes.upperBound
        let read = try complete(source.read(span), of: span)
        return segments.map { segment in
            let skipped = Int(segment.bytes.lowerBound - span.lowerBound)
            return VirtualTextRow(
                decoding: read.dropFirst(skipped).prefix(segment.bytes.count),
                from: segment.bytes.lowerBound, as: index.encoding, label: segment.label)
        }
    }

    private func complete(_ read: Data, of range: Range<UInt64>) throws -> Data {
        guard read.count == range.count else {
            throw ByteSourceError.truncated(
                expected: range.upperBound, available: range.lowerBound + UInt64(read.count))
        }
        return read
    }
}

/// The part of `LargeTextStatus` that takes reading the text.
struct LargeTextCaretReport: Equatable, Sendable {
    let position: LargeTextStatus.Position
    let selection: LargeTextStatus.Selection?
}
