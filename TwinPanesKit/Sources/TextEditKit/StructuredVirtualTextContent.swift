import Foundation
import TwinPanesCore

/// A `StructuredDocument` as the virtualized surface shows it (D61, docs/spec/browser.md#preview-pane-and-quick-view).
/// The whole text is indexed from the start, so rows are exact and no change is ever
/// reported.
///
/// The surface's byte offsets are those of the text in UTF-16 LE, two to a unit: the line
/// index and row decoding of a file's text then serve it too, and a token's range maps to
/// bytes by doubling.
@MainActor
final class StructuredVirtualTextContent: VirtualTextContent {
    let extent: VirtualTextExtent
    var onExtentChange: (@MainActor () -> Void)?
    var onHighlightsChange: (@MainActor () -> Void)?

    private let text: IndexedText
    private let colors: SyntaxSpans
    private let queue: DispatchQueue
    private nonisolated static let bytesPerUnit: UInt64 = 2

    /// Indexes `document`, which scales with it: call it off the main actor. Requests are
    /// answered from `queue`. Throws what indexing does, which text held in memory gives no
    /// cause for.
    nonisolated init(_ document: StructuredDocument, queue: DispatchQueue) throws {
        let bytes = document.text.utf16.map(\.littleEndian).withUnsafeBytes { Data($0) }
        let source = DocumentBytes(bytes: bytes)
        var scanner = SparseLineScanner(
            EncodingDetection(encoding: .utf16LittleEndian, byteOrderMarkLength: 0))
        while !scanner.index.isComplete {
            try scanner.scanChunk(of: source)
        }
        text = IndexedText(source: source, index: scanner.index)
        extent = text.extent
        colors = SyntaxSpans(document.tokens)
        self.queue = queue
    }

    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?,
        completion: @escaping @MainActor (Result<[VirtualTextRow], any Error>) -> Void
    ) {
        answer(completion) { [colors] text in
            try text.rows(numbers, pinned: pinned).map { Self.colored($0, by: colors) }
        }
    }

    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void
    ) {
        answer(completion) { [colors] text in
            let cut = try text.rows(around: byte, before: before, after: after)
            return VirtualTextWindowRows(
                window: cut.window, rows: cut.rows.map { Self.colored($0, by: colors) })
        }
    }

    func locate(
        _ byte: UInt64,
        completion: @escaping @MainActor (Result<VirtualTextRowPosition?, any Error>) -> Void
    ) {
        answer(completion) { try $0.position(holding: byte) }
    }

    func copyText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        answer(completion) { try $0.string(in: bytes) }
    }

    /// Runs `read` over the text on the queue.
    private func answer<Value: Sendable>(
        _ completion: @escaping @MainActor (Result<Value, any Error>) -> Void,
        reading read: @escaping @Sendable (IndexedText) throws -> Value
    ) {
        queue.async { [text] in
            let result = Result { try read(text) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    private nonisolated static func colored(
        _ row: VirtualTextRow, by colors: SyntaxSpans
    ) -> VirtualTextRow {
        guard let bytes = row.bytes else { return row }
        var colored = row
        colored.spans = colors.spans(
            in: Int(bytes.lowerBound / bytesPerUnit)..<Int(bytes.upperBound / bytesPerUnit))
        return colored
    }
}

private struct DocumentBytes: ByteReading {
    let bytes: Data
    var length: UInt64 { UInt64(bytes.count) }

    func read(_ range: Range<UInt64>) throws -> Data {
        bytes[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

/// A document's tokens, arranged to give any row's without going through all of them.
/// `StructuredDocument` promises no order and none apart from each other, so neither is
/// assumed.
private struct SyntaxSpans: Sendable {
    private struct Token {
        let units: Range<Int>
        let kind: SyntaxTokenKind
        /// Where the document has it: of two that overlap, the later one wins.
        let order: Int
    }

    /// By where they start.
    private let tokens: [Token]
    /// How far each of `tokens` and those before it reach, so ascending.
    private let reaches: [Int]

    init(_ source: [SyntaxToken]) {
        tokens = source.enumerated().compactMap { order, token in
            Range(token.range).map { Token(units: $0, kind: token.kind, order: order) }
        }
        .sorted { $0.units.lowerBound < $1.units.lowerBound }
        var reach = 0
        reaches = tokens.map {
            reach = max(reach, $0.units.upperBound)
            return reach
        }
    }

    /// The spans of a row holding the text's `units`, counted from its start.
    func spans(in units: Range<Int>) -> [VirtualTextSpan] {
        var (low, high) = (0, reaches.count)
        while low < high {
            let middle = (low + high) / 2
            if reaches[middle] > units.lowerBound { high = middle } else { low = middle + 1 }
        }
        return tokens[low...]
            .prefix { $0.units.lowerBound < units.upperBound }
            .filter { $0.units.overlaps(units) }
            .sorted { $0.order < $1.order }
            .map {
                let cut = $0.units.clamped(to: units)
                return VirtualTextSpan(
                    units: cut.lowerBound - units.lowerBound..<cut.upperBound - units.lowerBound,
                    role: .syntax($0.kind))
            }
    }
}
