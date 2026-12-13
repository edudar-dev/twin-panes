import AppKit
import TwinPanesCore

/// A structured document measured into viewport-width visual rows.
@MainActor
final class WrappedStructuredTextContent: VirtualTextContent {
    let extent: VirtualTextExtent
    var onExtentChange: (@MainActor () -> Void)?
    var onHighlightsChange: (@MainActor () -> Void)?
    private let document: WrappedDocument
    private let queue: DispatchQueue

    nonisolated init(_ document: StructuredDocument, index: WrappedTextIndex, queue: DispatchQueue)
    {
        let bytes = document.text.utf16.map(\.littleEndian).withUnsafeBytes { Data($0) }
        self.document = WrappedDocument(
            bytes: bytes, starts: index.starts, colors: SyntaxSpans(document.tokens),
            words: index.words)
        self.queue = queue
        extent = VirtualTextExtent(
            rowCount: UInt64(index.starts.count), textBytes: 0..<UInt64(bytes.count),
            indexedEnd: UInt64(bytes.count), isComplete: true, lineCount: 1)
    }

    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?,
        completion: @escaping @MainActor (Result<[VirtualTextRow], any Error>) -> Void
    ) {
        answer(completion) { document in
            numbers.map { document.row(Int($0), pinned: pinned) }
        }
    }

    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void
    ) {
        answer(completion) { document in
            let position = document.position(byte)
            let first = max(0, position - before)
            let end = min(document.starts.count, position + after)
            let rows = (first..<end).map { document.row($0, pinned: nil) }
            let starts = rows.compactMap { $0.bytes?.lowerBound }
            return VirtualTextWindowRows(
                window: VirtualTextRowWindow(
                    rowStarts: starts, end: rows.last?.bytes?.upperBound ?? byte), rows: rows)
        }
    }

    func wordRange(at byte: UInt64) -> Range<UInt64>? { document.words.range(at: byte) }

    func wordStart(before byte: UInt64) -> UInt64? { document.words.start(before: byte) }
    func wordEnd(after byte: UInt64) -> UInt64? { document.words.end(after: byte) }

    func byteStart(of row: UInt64) -> UInt64? {
        guard row < document.starts.count else { return nil }
        return UInt64(document.starts[Int(row)] * 2)
    }

    func locate(
        _ byte: UInt64,
        completion: @escaping @MainActor (Result<VirtualTextRowPosition?, any Error>) -> Void
    ) {
        answer(completion) { document in
            let position = document.position(byte)
            return VirtualTextRowPosition(
                number: UInt64(position), start: UInt64(document.starts[position] * 2))
        }
    }

    func copyText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        answer(completion) { document in
            TextDecoder.decode(
                document.bytes.subdata(in: Int(bytes.lowerBound)..<Int(bytes.upperBound)),
                as: .utf16LittleEndian
            ).text
        }
    }

    private func answer<Value: Sendable>(
        _ completion: @escaping @MainActor (Result<Value, any Error>) -> Void,
        read: @escaping @Sendable (WrappedDocument) -> Value
    ) {
        queue.async { [document] in
            let value = read(document)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(.success(value)) } }
        }
    }
}

private struct WrappedDocument: Sendable {
    let bytes: Data
    let starts: [Int]
    let colors: SyntaxSpans
    let words: StructuredWordRanges

    func position(_ byte: UInt64) -> Int {
        let unit = Int(byte / 2)
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= unit { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    func row(_ number: Int, pinned: VirtualTextRowPosition?) -> VirtualTextRow {
        let start =
            pinned.flatMap { $0.number == UInt64(number) ? Int($0.start) : nil }
            ?? starts[number] * 2
        let end = number + 1 < starts.count ? starts[number + 1] * 2 : bytes.count
        var row = VirtualTextRow(
            decoding: bytes.subdata(in: start..<end), from: UInt64(start), as: .utf16LittleEndian,
            label: .continuation)
        row.spans = colors.spans(in: start / 2..<end / 2)
        return row
    }
}
