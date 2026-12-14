import TwinPanesCore

/// How much of a content's text has exact visual rows: what the content tells the scroll
/// state while its text is indexed (D76, docs/spec/editors.md#read-only-large-text-viewer).
struct VirtualTextExtent: Equatable, Sendable {
    /// The rows whose number and byte range are known.
    let rowCount: UInt64
    /// The text's bytes, after any byte order mark.
    let textBytes: Range<UInt64>
    /// Where those rows end.
    let indexedEnd: UInt64
    let isComplete: Bool
    /// The lines found so far: no row's label shows a larger number.
    let lineCount: UInt64

    /// Whether the row holding `byte` is among those with a known number.
    func isNumbered(_ byte: UInt64) -> Bool { isComplete || byte < indexedEnd }

    /// The rows of the whole text: until it is indexed, as long on average as those so far.
    var estimatedRowCount: UInt64 {
        guard !isComplete else { return rowCount }
        let indexedBytes = indexedEnd - textBytes.lowerBound
        let bytesPerRow =
            rowCount > 0 && indexedBytes > 0
            ? Double(indexedBytes) / Double(rowCount) : Self.assumedBytesPerRow
        let estimate = (Double(textBytes.count) / bytesPerRow).rounded(.up)
        // The row at the frontier exists, though it is not among those found.
        return max(rowCount + 1, UInt64(estimate))
    }

    /// For a text of which no row has been found yet.
    private static let assumedBytesPerRow = 80.0
}

extension VirtualTextExtent {
    /// `textByteCount` is the length of the whole source `index` scans.
    init(_ index: SparseLineIndex, textByteCount: UInt64) {
        let textStart = index.checkpoints[0].byteOffset
        let textEnd = max(textStart, textByteCount)
        // Where the frontier row ends is not known, so it is not counted yet.
        self.init(
            rowCount: index.isComplete ? index.visualRowCount : index.lastRowStart.visualRow,
            textBytes: textStart..<textEnd,
            indexedEnd: index.isComplete ? textEnd : index.lastRowStart.byteOffset,
            isComplete: index.isComplete, lineCount: index.logicalLineCount)
    }
}
