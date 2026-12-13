import Foundation

/// Source-text word runs, indexed off the main actor for selection across visual rows.
struct StructuredWordRanges: Sendable {
    private let starts: [Int]
    private let length: Int

    init(_ text: String, isCancelled: () -> Bool) throws {
        var starts: [Int] = []
        var previous: VirtualTextWords.Kind?
        var offset = 0
        for character in text {
            if isCancelled() { throw CancellationError() }
            let kind = VirtualTextWords.kind(of: character)
            if kind != previous || character.isNewline {
                starts.append(offset)
            }
            previous = character.isNewline ? nil : kind
            offset += character.utf16.count
        }
        self.starts = starts
        length = offset
    }

    func range(at byte: UInt64) -> Range<UInt64>? {
        guard !starts.isEmpty else { return nil }
        let unit = min(Int(byte / 2), length - 1)
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= unit { low = middle + 1 } else { high = middle }
        }
        let index = max(0, low - 1)
        let end = index + 1 < starts.count ? starts[index + 1] : length
        return UInt64(starts[index] * 2)..<UInt64(end * 2)
    }
}
