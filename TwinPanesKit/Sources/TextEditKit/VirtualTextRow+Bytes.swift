import Foundation

extension VirtualTextRow {
    /// The file bytes the row covers; nil if the content gave no `byteOffsets`.
    var bytes: Range<UInt64>? {
        guard let first = byteOffsets.first, let last = byteOffsets.last else { return nil }
        return first..<last
    }

    /// The UTF-16 offset of the boundary that `byte` falls at or inside, rounded down: a
    /// byte inside a character or a placeholder gives that one's start.
    func unit(floorOf byte: UInt64) -> Int {
        let after = firstBoundary { $0 > byte }
        guard after > 0 else { return 0 }
        let value = byteOffsets[after - 1]
        return firstBoundary { $0 >= value }
    }

    /// As `unit(floorOf:)`, rounded up: a byte inside a character gives its end.
    func unit(ceilOf byte: UInt64) -> Int {
        min(firstBoundary { $0 >= byte }, max(0, byteOffsets.count - 1))
    }

    /// How many units of `text` come before a trailing line break, which a caret stays
    /// before.
    var contentUnitCount: Int {
        let units = Array(text.utf16.suffix(2))
        let lineFeed: UInt16 = 0x0A, carriageReturn: UInt16 = 0x0D
        var count = text.utf16.count
        if units.last == lineFeed {
            count -= units.count == 2 && units[0] == carriageReturn ? 2 : 1
        } else if units.last == carriageReturn {
            count -= 1
        }
        return count
    }

    /// The first position of the ascending `byteOffsets` whose byte satisfies `isAtOrPast`
    /// (which must hold from some position on), or their count.
    private func firstBoundary(where isAtOrPast: (UInt64) -> Bool) -> Int {
        var low = 0
        var high = byteOffsets.count
        while low < high {
            let middle = (low + high) / 2
            if isAtOrPast(byteOffsets[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

extension VirtualTextRow {
    /// Where a caret may stand in the row, in bytes: before each character of its content
    /// and at the content's end. None without `byteOffsets`.
    var caretStops: [UInt64] {
        guard !byteOffsets.isEmpty else { return [] }
        var stops = [byteOffsets[0]]
        var unit = 0
        for character in text {
            unit += character.utf16.count
            guard unit <= contentUnitCount else { break }
            stops.append(byteOffsets[unit])
        }
        return stops
    }

    /// Whether `byte` is where the row ends with no line break, as a piece of a hard-split
    /// line does: the same byte starts the next row.
    func isUnbrokenEnd(_ byte: UInt64) -> Bool {
        byte == bytes?.upperBound && contentUnitCount == text.utf16.count
    }
}

extension [VirtualTextRow] {
    /// The position of the row that holds the caret `byte`, of rows adjacent and ascending.
    /// A byte where one row ends and the next begins belongs to the next, and the end of the
    /// last row to it. Nil where no row has it.
    func index(holding byte: UInt64) -> Int? {
        guard let index = lastIndex(where: { ($0.bytes?.lowerBound ?? .max) <= byte }),
            let bytes = self[index].bytes,
            byte < bytes.upperBound || index == count - 1 && byte == bytes.upperBound
        else { return nil }
        return index
    }
}
