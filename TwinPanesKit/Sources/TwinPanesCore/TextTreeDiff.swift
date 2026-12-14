import Foundation

/// The bytes of two versions of a file that differ, widened to whole lines. Both ranges
/// start at the same file offset; the bytes before it and the bytes after each end are the
/// same in both versions (D71, docs/spec/editors.md#editable-text-mode).
public struct TextWindow: Equatable, Sendable {
    /// In the old version, in file offsets (after any byte order mark).
    public let oldBytes: Range<UInt64>
    /// In the new version, in file offsets.
    public let newBytes: Range<UInt64>

    public init(oldBytes: Range<UInt64>, newBytes: Range<UInt64>) {
        self.oldBytes = oldBytes
        self.newBytes = newBytes
    }
}

/// How the text of one version turns into the text of another.
public enum TextChange: Equatable, Sendable {
    /// Both versions have the same bytes.
    case none
    /// Decoding `newBytes` and putting the result in place of the decoded `oldBytes`
    /// gives the text of the new version.
    case window(TextWindow)
    /// The change is too big for a window, or touches the byte order mark: decode again.
    case decodeAgain
}

/// Compares two versions of a file by their pieces and finds the lines to decode again
/// (D-e). The work is O(pieces) for the comparison plus reads of the changed lines and
/// the lines at their edges.
///
/// The window starts at a line start and ends at a line end in both versions. A line
/// feed or a carriage return not followed by a line feed ends a line, and a CR LF pair
/// stays whole. Each is one code unit that is also an ASCII scalar, so a decoder is in its
/// initial state after it in every encoding (UTF-8, UTF-16, the single-byte ones), and
/// decoding the window apart from the text around it gives the same characters and
/// placeholders as decoding the whole file. In UTF-16 units count from the end of the
/// byte order mark, and if the two versions' lengths differ by an odd number nothing after
/// the change is shared: the window then runs to the end of both files.
public struct TextTreeDiff: Sendable {
    /// The most bytes of either version a window may cover (1 MiB, about 20 ms to decode
    /// in a Debug build); a wider change, or a line that long, asks to decode again.
    public static let cheapWindowByteCount: UInt64 = 1 << 20
    /// How many bytes one read looks at while searching for a line start or end.
    static let searchChunkByteCount: UInt64 = 4_096

    private let unitSize: UInt64
    private let isHighByteFirst: Bool
    private let byteOrderMarkLength: UInt64
    private let cheapWindowByteCount: UInt64

    /// `byteOrderMarkLength` is how many bytes before the text the file starts with.
    public init(
        encoding: TextEncoding, byteOrderMarkLength: Int,
        cheapWindowByteCount: UInt64 = TextTreeDiff.cheapWindowByteCount
    ) {
        unitSize = encoding == .utf16LittleEndian || encoding == .utf16BigEndian ? 2 : 1
        isHighByteFirst = encoding == .utf16BigEndian
        self.byteOrderMarkLength = UInt64(byteOrderMarkLength)
        self.cheapWindowByteCount = cheapWindowByteCount
    }

    /// What to decode again to turn the text of `old` into the text of `new`. Pieces
    /// count as the same bytes when they take them from the same source and place, whatever
    /// the tree's shape. Throws what reading the snapshots throws.
    public func change(from old: EditSnapshot, to new: EditSnapshot) throws -> TextChange {
        let (prefix, sharedSuffix) = SessionJournal.sharedEnds(old.tree, new.tree)
        if prefix == old.length && prefix == new.length { return .none }
        guard prefix >= byteOrderMarkLength else { return .decodeAgain }
        let isShifted = unitSize == 2 && old.length % 2 != new.length % 2
        let suffix = isShifted ? 0 : sharedSuffix

        let alignedPrefix =
            byteOrderMarkLength + (prefix - byteOrderMarkLength) / unitSize * unitSize
        guard let start = try lineStart(atOrBefore: alignedPrefix, old, new),
            let tail = try distanceToLineEnd(suffix: suffix, old, new)
        else { return .decodeAgain }
        let window = TextWindow(
            oldBytes: start..<(old.length - suffix + tail),
            newBytes: start..<(new.length - suffix + tail))
        let isCheap =
            window.oldBytes.upperBound - start <= cheapWindowByteCount
            && window.newBytes.upperBound - start <= cheapWindowByteCount
        return isCheap ? .window(window) : .decodeAgain
    }

    // MARK: Line boundaries

    private func unit(in data: Data, at offset: UInt64) -> UInt16? {
        let index = data.startIndex + Int(offset)
        guard index + Int(unitSize) <= data.endIndex else { return nil }
        if unitSize == 1 { return UInt16(data[index]) }
        let (first, second) = (UInt16(data[index]), UInt16(data[index + 1]))
        return isHighByteFirst ? first << 8 | second : second << 8 | first
    }

    private static let lineFeed: UInt16 = 0x0A
    private static let carriageReturn: UInt16 = 0x0D

    /// Whether a line starts at `offset`, an aligned offset: it's the start of the text or
    /// the end of the file, or follows a line feed or a CR that no line feed follows.
    private func isLineBoundary(_ snapshot: EditSnapshot, at offset: UInt64) throws -> Bool {
        guard offset > byteOrderMarkLength, offset < snapshot.length else { return true }
        let around = try snapshot.read(
            (offset - unitSize)..<min(offset + unitSize, snapshot.length))
        switch unit(in: around, at: 0) {
        case Self.lineFeed: return true
        case Self.carriageReturn: return unit(in: around, at: unitSize) != Self.lineFeed
        default: return false
        }
    }

    /// The start of the line holding `offset`, an aligned offset within the bytes the
    /// versions share. Nil if the line is longer than the window may be.
    private func lineStart(
        atOrBefore offset: UInt64, _ old: EditSnapshot, _ new: EditSnapshot
    ) throws -> UInt64? {
        if try isLineBoundary(old, at: offset), try isLineBoundary(new, at: offset) {
            return offset
        }
        // Below `offset` the bytes are shared: look at them in `old` only. A terminator
        // unit ends before `searched`, so the unit after it is read too.
        var searched = offset - unitSize
        while searched > byteOrderMarkLength {
            let chunkStart =
                searched - min(Self.searchChunkByteCount, searched - byteOrderMarkLength)
            guard offset - chunkStart <= cheapWindowByteCount else { return nil }
            let chunk = try old.read(chunkStart..<(searched + unitSize))
            var terminator = searched - unitSize
            while terminator >= chunkStart {
                let next = unit(in: chunk, at: terminator + unitSize - chunkStart)
                switch unit(in: chunk, at: terminator - chunkStart) {
                case Self.lineFeed: return terminator + unitSize
                case Self.carriageReturn where next != Self.lineFeed: return terminator + unitSize
                default: break
                }
                if terminator < chunkStart + unitSize { break }
                terminator -= unitSize
            }
            searched = chunkStart
        }
        return byteOrderMarkLength
    }

    /// How far past the start of the `suffix` shared bytes the changed lines end; nil if
    /// that's farther than the window may be.
    private func distanceToLineEnd(
        suffix: UInt64, _ old: EditSnapshot, _ new: EditSnapshot
    ) throws -> UInt64? {
        let suffixStart = new.length - suffix
        guard suffix > 0 else { return 0 }
        let misalignment = (suffixStart - byteOrderMarkLength) % unitSize
        let firstAligned = misalignment == 0 ? suffixStart : suffixStart + unitSize - misalignment
        if try isLineBoundary(old, at: old.length - suffix + firstAligned - suffixStart),
            try isLineBoundary(new, at: firstAligned)
        {
            return firstAligned - suffixStart
        }
        // From `firstAligned` on the bytes are shared: look at them in `new` only.
        var searched = firstAligned
        while searched + unitSize <= new.length {
            guard searched - suffixStart <= cheapWindowByteCount else { return nil }
            let chunk = try new.read(
                searched..<min(searched + Self.searchChunkByteCount + unitSize, new.length))
            var terminator = searched
            while terminator + unitSize <= min(searched + Self.searchChunkByteCount, new.length) {
                let next = unit(in: chunk, at: terminator + unitSize - searched)
                switch unit(in: chunk, at: terminator - searched) {
                case Self.lineFeed: return terminator + unitSize - suffixStart
                case Self.carriageReturn where next != Self.lineFeed:
                    return terminator + unitSize - suffixStart
                default: terminator += unitSize
                }
            }
            searched = terminator
        }
        return new.length - suffixStart
    }
}
