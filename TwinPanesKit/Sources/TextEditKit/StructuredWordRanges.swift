import Foundation

/// Source-text word runs, indexed off the main actor for selection across visual rows.
struct StructuredWordRanges: Sendable {
    private let starts: [Int]
    private let kinds: [VirtualTextWords.Kind]
    private let length: Int

    init(_ text: String, isCancelled: () -> Bool) throws {
        var starts: [Int] = []
        var kinds: [VirtualTextWords.Kind] = []
        var previous: VirtualTextWords.Kind?
        var offset = 0
        for character in text {
            if isCancelled() { throw CancellationError() }
            let kind = VirtualTextWords.kind(of: character)
            if kind != previous || character.isNewline {
                starts.append(offset)
                kinds.append(kind)
            }
            previous = character.isNewline ? nil : kind
            offset += character.utf16.count
        }
        self.starts = starts
        self.kinds = kinds
        length = offset
    }

    func range(at byte: UInt64) -> Range<UInt64>? {
        guard let index = index(at: byte) else { return nil }
        return UInt64(starts[index] * 2)..<UInt64(end(of: index) * 2)
    }

    func end(after byte: UInt64) -> UInt64 {
        guard byte < UInt64(length * 2), var index = index(at: byte) else {
            return UInt64(length * 2)
        }
        while index < kinds.count && kinds[index] == .space { index += 1 }
        return index < kinds.count ? UInt64(end(of: index) * 2) : UInt64(length * 2)
    }

    func start(before byte: UInt64) -> UInt64 {
        guard byte > 0, var index = index(at: byte - 1) else { return 0 }
        while kinds[index] == .space {
            guard index > 0 else { return 0 }
            index -= 1
        }
        return UInt64(starts[index] * 2)
    }

    private func end(of index: Int) -> Int {
        index + 1 < starts.count ? starts[index + 1] : length
    }

    private func index(at byte: UInt64) -> Int? {
        guard !starts.isEmpty else { return nil }
        let unit = min(Int(byte / 2), length - 1)
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= unit { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }
}
