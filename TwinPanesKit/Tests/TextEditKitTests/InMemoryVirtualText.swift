@testable import TextEditKit

/// Equal rows, answered only when the test says so.
@MainActor
final class InMemoryVirtualText: VirtualTextContent {
    enum Request: Equatable {
        case rows(Range<UInt64>, pinned: VirtualTextRowPosition?)
        case around(UInt64)
        case locate(UInt64)
        case copy(Range<UInt64>)
    }

    static let bytesPerRow: UInt64 = 10

    private(set) var extent: VirtualTextExtent
    var onExtentChange: (@MainActor () -> Void)?
    var onHighlightsChange: (@MainActor () -> Void)?
    private(set) var highlights: [Range<Int>] = []
    private(set) var requests: [Request] = []
    var failure: (any Error)?
    var copiedText: String?
    var hasSynchronousRowPositions = true
    /// Rows around a byte come back empty, as of a text that got shorter.
    var answersShort = false
    var text: @MainActor (UInt64) -> String = { "row \($0)" }
    var spans: [VirtualTextSpan] = []
    /// Exact rows that go on with the line before; each row is otherwise a line.
    var continuationRows: Set<UInt64> = []
    /// How far before its window row an exact row is said to start.
    var bytesIntoExactRow: UInt64 = 0
    private let rowCount: UInt64
    private var unanswered: [@MainActor () -> Void] = []

    init(rowCount: UInt64, indexed: UInt64? = nil) {
        self.rowCount = rowCount
        extent = Self.extent(rowCount: rowCount, indexed: indexed ?? rowCount)
    }

    var isWaiting: Bool { !unanswered.isEmpty }

    func answerNext() { unanswered.removeFirst()() }

    /// Out of turn, ahead of any older request.
    func answerNewest() { unanswered.popLast()?() }

    /// What `copyText` answers for `bytes`.
    static func copied(_ bytes: Range<UInt64>) -> String { "bytes \(bytes)" }

    /// Answers until nothing more is asked for.
    func answerAll() {
        while isWaiting { answerNext() }
    }

    func index(rows indexed: UInt64) {
        extent = Self.extent(rowCount: rowCount, indexed: indexed)
        onExtentChange?()
    }

    /// Marks these units of every row.
    func highlight(_ units: [Range<Int>]) {
        highlights = units
        onHighlightsChange?()
    }

    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?,
        completion: @escaping @MainActor (Result<[VirtualTextRow], any Error>) -> Void
    ) {
        requests.append(.rows(numbers, pinned: pinned))
        answerLater(completion) {
            numbers.map { self.row($0, label: self.exactLabel($0)) }
        }
    }

    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void
    ) {
        requests.append(.around(byte))
        answerLater(completion) {
            let top = min(byte / Self.bytesPerRow, self.rowCount - 1)
            let first = top - min(top, UInt64(before))
            let end = self.answersShort ? first : min(self.rowCount, top + UInt64(after))
            let numbers = first..<end
            let window = VirtualTextRowWindow(
                rowStarts: numbers.map { $0 * Self.bytesPerRow },
                end: numbers.upperBound * Self.bytesPerRow)
            let rows = numbers.map {
                let known = self.extent.isNumbered($0 * Self.bytesPerRow)
                return self.row($0, label: known ? self.exactLabel($0) : .pending)
            }
            return VirtualTextWindowRows(window: window, rows: rows)
        }
    }

    func byteStart(of row: UInt64) -> UInt64? {
        hasSynchronousRowPositions ? row * Self.bytesPerRow : nil
    }

    func locate(
        _ byte: UInt64,
        completion: @escaping @MainActor (Result<VirtualTextRowPosition?, any Error>) -> Void
    ) {
        requests.append(.locate(byte))
        answerLater(completion) {
            let number = byte / Self.bytesPerRow
            let start = number * Self.bytesPerRow - self.bytesIntoExactRow
            return VirtualTextRowPosition(number: number, start: start)
        }
    }

    func copyText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        requests.append(.copy(bytes))
        answerLater(completion) { [copiedText] in copiedText ?? Self.copied(bytes) }
    }

    private func exactLabel(_ number: UInt64) -> VirtualTextRowLabel {
        guard !continuationRows.contains(number) else { return .continuation }
        let continuationsBefore = continuationRows.filter { $0 < number }.count
        return .line(number + 1 - UInt64(continuationsBefore))
    }

    private func row(_ number: UInt64, label: VirtualTextRowLabel) -> VirtualTextRow {
        VirtualTextRow(
            id: number * Self.bytesPerRow, text: text(number), spans: spans, label: label,
            highlights: highlights,
            byteOffsets: Self.offsets(of: text(number), row: number))
    }

    private static func offsets(of text: String, row number: UInt64) -> [UInt64] {
        var byte = number * bytesPerRow
        var offsets: [UInt64] = []
        for scalar in text.unicodeScalars {
            offsets += [UInt64](repeating: byte, count: scalar.utf16.count)
            byte += UInt64(String(scalar).utf8.count)
        }
        return offsets + [(number + 1) * bytesPerRow]
    }

    private func answerLater<Value>(
        _ completion: @escaping @MainActor (Result<Value, any Error>) -> Void,
        _ value: @escaping @MainActor () -> Value
    ) {
        unanswered.append { [failure] in
            completion(failure.map { .failure($0) } ?? .success(value()))
        }
    }

    private static func extent(rowCount: UInt64, indexed: UInt64) -> VirtualTextExtent {
        VirtualTextExtent(
            rowCount: indexed, textBytes: 0..<rowCount * bytesPerRow,
            indexedEnd: indexed * bytesPerRow, isComplete: indexed == rowCount,
            lineCount: max(1, indexed))
    }
}
