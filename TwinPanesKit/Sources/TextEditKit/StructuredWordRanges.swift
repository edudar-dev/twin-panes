import Foundation

/// Source-text word runs, indexed off the main actor for selection across visual rows.
struct StructuredWordRanges: Sendable {
    private let starts: [Int]
    private let kinds: [VirtualTextWords.Kind]
    private let nonSpace: [Int]
    private let length: Int

    init(_ text: String, isCancelled: () -> Bool) throws {
        var starts: [Int] = []
        var kinds: [VirtualTextWords.Kind] = []
        var nonSpace: [Int] = []
        var previous: VirtualTextWords.Kind?
        var offset = 0
        for character in text {
            if isCancelled() { throw CancellationError() }
            let kind = VirtualTextWords.kind(of: character)
            if kind != previous || character.isNewline {
                starts.append(offset)
                kinds.append(kind)
                if kind != .space { nonSpace.append(starts.count - 1) }
            }
            previous = character.isNewline ? nil : kind
            offset += character.utf16.count
        }
        self.starts = starts
        self.kinds = kinds
        self.nonSpace = nonSpace
        length = offset
    }

    func range(at byte: UInt64) -> Range<UInt64>? {
        guard let index = index(at: byte) else { return nil }
        return UInt64(starts[index] * 2)..<UInt64(end(of: index) * 2)
    }

    func end(after byte: UInt64) -> UInt64 {
        guard byte < UInt64(length * 2), let index = index(at: byte) else {
            return UInt64(length * 2)
        }
        if kinds[index] != .space { return UInt64(end(of: index) * 2) }
        let next = nonSpaceInsertion(at: index)
        return next < nonSpace.count ? UInt64(end(of: nonSpace[next]) * 2) : UInt64(length * 2)
    }

    func start(before byte: UInt64) -> UInt64 {
        guard byte > 0, let index = index(at: byte - 1) else { return 0 }
        if kinds[index] != .space { return UInt64(starts[index] * 2) }
        let next = nonSpaceInsertion(at: index)
        return next > 0 ? UInt64(starts[nonSpace[next - 1]] * 2) : 0
    }

    private func nonSpaceInsertion(at index: Int) -> Int {
        var low = 0
        var high = nonSpace.count
        while low < high {
            let middle = (low + high) / 2
            if nonSpace[middle] < index { low = middle + 1 } else { high = middle }
        }
        return low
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
