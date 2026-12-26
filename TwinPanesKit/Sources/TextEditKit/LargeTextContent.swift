import Foundation
import TwinPanesCore

/// A file's text as the virtualized surface shows it (D77, docs/spec/editors.md#read-only-large-text-viewer): requests
/// read and decode off the main actor what `IndexedText` answers, and answer on it. The
/// index is whatever the last `update` brought; running the indexer is the owner's.
@MainActor
final class LargeTextContent: VirtualTextContent {
    private(set) var extent: VirtualTextExtent
    var onExtentChange: (@MainActor () -> Void)?
    var onHighlightsChange: (@MainActor () -> Void)?

    private var text: IndexedText
    /// Tests hold it, to have an answer arrive late.
    let rowQueue = DispatchQueue(
        label: "TwinPanes.LargeTextContent.rows", qos: .userInitiated)
    /// One for the app, apart from the rows', which a long Copy must not hold up. Serial,
    /// as a superseded read is not cancelled (D66).
    private static let copyQueue = DispatchQueue(
        label: "TwinPanes.LargeTextContent.copy", qos: .userInitiated)

    /// Apart from the rows', which counting for the status line must not hold up.
    private let lookupQueue: DispatchQueue

    /// `source` is the whole file and `index` a scan of it, however far it has got.
    /// `lookupQueue` stands in for a queue of the content's own in tests.
    init(source: any ByteReading, index: SparseLineIndex, lookupQueue: DispatchQueue? = nil) {
        self.lookupQueue =
            lookupQueue
            ?? DispatchQueue(label: "TwinPanes.LargeTextContent.lookups", qos: .userInitiated)
        text = IndexedText(source: source, index: index)
        extent = text.extent
    }

    /// Takes a longer version of the same text, of which the one before is a prefix, and a
    /// scan of it. The rows on screen stay until the new ones arrive.
    func extend(source: any ByteReading, index: SparseLineIndex) {
        text = IndexedText(source: source, index: index)
        extent = text.extent
        onExtentChange?()
        onHighlightsChange?()
    }

    func highlight(_ ranges: [Range<UInt64>]) {
        text.highlights = ranges
        onHighlightsChange?()
    }

    /// Takes a later scan of the same source in the same encoding; another text or encoding
    /// takes a new content, and passing one here traps.
    func update(_ index: SparseLineIndex) {
        precondition(
            index.encoding == text.index.encoding
                && index.checkpoints[0] == text.index.checkpoints[0],
            "an index of another reading of the file")
        text.index = index
        guard extent != text.extent else { return }
        extent = text.extent
        onExtentChange?()
    }

    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?,
        completion: @escaping @MainActor (Result<[VirtualTextRow], any Error>) -> Void
    ) {
        answer(completion, on: rowQueue) { try $0.rows(numbers, pinned: pinned) }
    }

    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void
    ) {
        answer(completion, on: rowQueue) {
            try $0.rows(around: byte, before: before, after: after)
        }
    }

    func locate(
        _ byte: UInt64,
        completion: @escaping @MainActor (Result<VirtualTextRowPosition?, any Error>) -> Void
    ) {
        answer(completion, on: rowQueue) { try $0.position(holding: byte) }
    }

    func copyText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        answer(completion, on: Self.copyQueue) { try $0.string(in: bytes) }
    }

    func searchText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        answer(completion, on: Self.copyQueue) { try $0.searchText(in: bytes) }
    }

    /// `IndexedText.caretReport(selecting:)`, off the main actor.
    func caretReport(
        selecting selected: Range<UInt64>,
        completion: @escaping @MainActor (Result<LargeTextCaretReport, any Error>) -> Void
    ) {
        answer(completion, on: lookupQueue) { try $0.caretReport(selecting: selected) }
    }

    /// `IndexedText.caretByte(at:)`, off the main actor.
    func caretByte(
        at target: LineColumn,
        completion: @escaping @MainActor (Result<UInt64?, any Error>) -> Void
    ) {
        answer(completion, on: lookupQueue) { try $0.caretByte(at: target) }
    }

    /// Runs `read` on `queue` over the text as indexed now.
    private func answer<Value: Sendable>(
        _ completion: @escaping @MainActor (Result<Value, any Error>) -> Void,
        on queue: DispatchQueue,
        reading read: @escaping @Sendable (IndexedText) throws -> Value
    ) {
        queue.async { [text] in
            let result = Result { try read(text) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}
