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
        let isUTF16 =
            index.encoding == .utf16LittleEndian || index.encoding == .utf16BigEndian
        let offsetInText = bytes.lowerBound - extent.textBytes.lowerBound
        let cutsUnit = isUTF16 && !offsetInText.isMultiple(of: 2)
        let text = TextDecoder.decode(read.dropFirst(cutsUnit ? 1 : 0), as: index.encoding).text
        return cutsUnit ? "\u{FFFD}" + text : text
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
