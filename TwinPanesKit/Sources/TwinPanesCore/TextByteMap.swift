import Foundation

/// Translates between UTF-16 offsets in decoded text and byte offsets in the file
/// (D70, docs/spec/editors.md#editable-text-mode). Byte offsets count from the first byte
/// after any byte
/// order mark.
///
/// The map keeps a checkpoint `(unit, byte)` at most every `checkpointStride` units and
/// the placeholder map, not the text: every query and edit takes the current text and
/// measures from the nearest checkpoint, so it reads at most one stride of units.
public struct TextByteMap: Sendable {
    /// The most units between two checkpoints, and so the most a query measures.
    public static let checkpointStride = 4_096

    private struct Checkpoint {
        var unit: Int
        var byte: Int
    }

    private let encoding: TextEncoding
    private let stride: Int
    /// Starts with `(0, 0)`; strictly increasing, at most `stride` units apart.
    private var checkpoints = [Checkpoint(unit: 0, byte: 0)]
    private var end = Checkpoint(unit: 0, byte: 0)
    private var placeholders: [TextPlaceholder]

    public var unitCount: Int { end.unit }
    public var byteCount: Int { end.byte }

    /// Whether the text holds bytes that decode as nothing (D-c), such as a lone UTF-16
    /// surrogate or an odd trailing byte.
    public var hasPlaceholders: Bool { !placeholders.isEmpty }

    /// Builds the map for `decoded`, which `TextDecoder` produced in `encoding`. Scales
    /// with the text: call it off the main actor for large text.
    public init(_ decoded: DecodedText, encoding: TextEncoding) {
        self.init(decoded, encoding: encoding, checkpointStride: Self.checkpointStride)
    }

    init(_ decoded: DecodedText, encoding: TextEncoding, checkpointStride: Int) {
        self.encoding = encoding
        stride = checkpointStride
        placeholders = decoded.placeholders
        end = appendCheckpoints(after: end, across: Array(decoded.text.utf16))
    }

    /// The byte offset where unit `unit` of `text` starts; `unit` is in `0...unitCount`.
    public func byteOffset(forUnit unit: Int, in text: NSString) -> Int {
        precondition((0...unitCount).contains(unit), "unit offset out of the text")
        let start = checkpoints[lastCheckpointIndex { $0.unit <= unit }]
        let measured = units(of: text, start.unit..<unit)
        return start.byte + byteLengths(of: measured, from: start.unit).reduce(0, +)
    }

    /// Byte offsets for nondecreasing UTF-16 positions in `0...unitCount`, including duplicates.
    /// Like the single query, counts each half of a surrogate pair separately.
    public func byteOffsets(forSortedUnits positions: [Int], in text: NSString) -> [Int] {
        var offsets: [Int] = []
        offsets.reserveCapacity(positions.count)
        var checkpoint = 0
        while offsets.count < positions.count {
            let first = positions[offsets.count]
            precondition((0...unitCount).contains(first), "unit offset out of the text")
            while checkpoint + 1 < checkpoints.count, checkpoints[checkpoint + 1].unit <= first {
                checkpoint += 1
            }
            let start = checkpoints[checkpoint]
            let limit = checkpoint + 1 < checkpoints.count ? checkpoints[checkpoint + 1] : end
            var stop = offsets.count
            while stop < positions.count, positions[stop] <= limit.unit {
                stop += 1
            }
            let last = positions[stop - 1]
            let lengths = byteLengths(of: units(of: text, start.unit..<last), from: start.unit)
            var cursor = start
            for unit in positions[offsets.count..<stop] {
                precondition(unit >= cursor.unit, "unit offsets out of order")
                while cursor.unit < unit {
                    cursor.byte += lengths[cursor.unit - start.unit]
                    cursor.unit += 1
                }
                offsets.append(cursor.byte)
            }
        }
        return offsets
    }

    /// The unit offset where the character holding byte `byte` starts, rounding down into a
    /// multi-byte character, a surrogate pair or a placeholder; `byte` is in
    /// `0...byteCount`, and `byteCount` answers `unitCount`.
    public func unitOffset(forByte byte: Int, in text: NSString) -> Int {
        precondition((0...byteCount).contains(byte), "byte offset out of the text")
        guard byte < byteCount else { return unitCount }
        let index = lastCheckpointIndex { $0.byte <= byte }
        let start = checkpoints[index]
        let limit = index + 1 < checkpoints.count ? checkpoints[index + 1] : end
        let lengths = byteLengths(of: units(of: text, start.unit..<limit.unit), from: start.unit)
        var unitEnd = start.byte
        for (offset, length) in lengths.enumerated() {
            unitEnd += length
            guard unitEnd <= byte else {
                let unit = start.unit + offset
                let isSecondHalf =
                    unit > 0 && UTF16.isTrailSurrogate(text.character(at: unit))
                    && UTF16.isLeadSurrogate(text.character(at: unit - 1))
                return isSecondHalf ? unit - 1 : unit
            }
        }
        preconditionFailure("the checkpoints don't match the text")
    }

    /// The byte offset of every unit boundary of `text`, `unitCount + 1` of them, in one
    /// pass over it: what `byteOffset(forUnit:in:)` would answer for each, except that a
    /// boundary inside a surrogate pair holds the pair's start.
    public func boundaryByteOffsets(in text: NSString) -> [Int] {
        let codeUnits = units(of: text, 0..<unitCount)
        var offsets = [0]
        offsets.reserveCapacity(unitCount + 1)
        var byte = 0
        for length in byteLengths(of: codeUnits, from: 0) {
            byte += length
            offsets.append(byte)
        }
        for (unit, codeUnit) in codeUnits.enumerated().dropFirst()
        where UTF16.isTrailSurrogate(codeUnit) && UTF16.isLeadSurrogate(codeUnits[unit - 1]) {
            offsets[unit] = offsets[unit - 1]
        }
        return offsets
    }

    /// The bytes the placeholder at `unit` stands for; nil when `unit` isn't a placeholder
    /// (or is outside the text).
    public func placeholderByteCount(atUnit unit: Int) -> Int? {
        let index = placeholderIndex(atOrAfter: unit)
        guard index < placeholders.count, placeholders[index].unitOffset == unit else {
            return nil
        }
        return placeholders[index].byteCount
    }

    /// Whether any placeholder lies in `units`.
    public func containsPlaceholder(in units: Range<Int>) -> Bool {
        let index = placeholderIndex(atOrAfter: units.lowerBound)
        return index < placeholders.count && placeholders[index].unitOffset < units.upperBound
    }

    /// Updates the map after `units` of the old text became `replacement`; `text` is the
    /// text after the edit. Shifts what follows and re-measures the edited stretch.
    public mutating func replace(
        units replaced: Range<Int>, with replacement: DecodedText, in text: NSString
    ) {
        let unitDelta = replacement.text.utf16.count - replaced.count
        let following = placeholders[placeholderIndex(atOrAfter: replaced.upperBound)...]
        placeholders.replaceSubrange(
            placeholderIndex(atOrAfter: replaced.lowerBound)...,
            with: replacement.placeholders.map { $0.moved(by: replaced.lowerBound) }
                + following.map { $0.moved(by: unitDelta) })

        let startIndex = lastCheckpointIndex { $0.unit <= replaced.lowerBound }
        let anchorIndex =
            checkpoints[(startIndex + 1)...].firstIndex { $0.unit >= replaced.upperBound }
            ?? checkpoints.endIndex
        let oldAnchor = anchorIndex < checkpoints.count ? checkpoints[anchorIndex] : end
        let start = checkpoints[startIndex]
        let unaffected = checkpoints[anchorIndex...]
        checkpoints.removeSubrange((startIndex + 1)...)
        let edited = units(of: text, start.unit..<(oldAnchor.unit + unitDelta))
        let byteDelta = appendCheckpoints(after: start, across: edited).byte - oldAnchor.byte
        checkpoints += unaffected.map {
            Checkpoint(unit: $0.unit + unitDelta, byte: $0.byte + byteDelta)
        }
        end = Checkpoint(unit: end.unit + unitDelta, byte: end.byte + byteDelta)
    }

    /// Measures `codeUnits`, which follow the last checkpoint `start`, appending a
    /// checkpoint every stride; returns the position after them.
    private mutating func appendCheckpoints(
        after start: Checkpoint, across codeUnits: [UInt16]
    ) -> Checkpoint {
        var position = start
        for chunkStart in Swift.stride(from: 0, to: codeUnits.count, by: stride) {
            if chunkStart > 0 { checkpoints.append(position) }
            let chunk = codeUnits[chunkStart..<min(chunkStart + stride, codeUnits.count)]
            position.byte += byteLengths(of: chunk, from: position.unit).reduce(0, +)
            position.unit += chunk.count
        }
        return position
    }

    /// The bytes each unit stands for, the first being unit `unit`: its encoded length,
    /// or for a placeholder the bytes it holds. Context-free, so a checkpoint may fall
    /// inside a surrogate pair: in UTF-8 each half counts two of the pair's four bytes.
    private func byteLengths(of codeUnits: some Sequence<UInt16>, from unit: Int) -> [Int] {
        var nextPlaceholder = placeholderIndex(atOrAfter: unit)
        return codeUnits.enumerated().map { offset, codeUnit in
            if nextPlaceholder < placeholders.count,
                placeholders[nextPlaceholder].unitOffset == unit + offset
            {
                nextPlaceholder += 1
                return placeholders[nextPlaceholder - 1].byteCount
            }
            switch (encoding, codeUnit) {
            case (.utf16LittleEndian, _), (.utf16BigEndian, _): return 2
            case (.windowsLatin1, _), (.isoLatin1, _), (.macRoman, _), (.utf8, ..<0x80): return 1
            case (.utf8, ..<0x800), (.utf8, 0xD800...0xDFFF): return 2
            case (.utf8, _): return 3
            }
        }
    }

    /// The index of the last checkpoint where `isAtOrBefore` holds; holds for `(0, 0)`.
    private func lastCheckpointIndex(where isAtOrBefore: (Checkpoint) -> Bool) -> Int {
        checkpoints.partitionIndex { !isAtOrBefore($0) } - 1
    }

    private func placeholderIndex(atOrAfter unit: Int) -> Int {
        placeholders.partitionIndex { $0.unitOffset >= unit }
    }

    private func units(of text: NSString, _ range: Range<Int>) -> [UInt16] {
        var buffer = [UInt16](repeating: 0, count: range.count)
        text.getCharacters(&buffer, range: NSRange(range))
        return buffer
    }
}

extension TextPlaceholder {
    fileprivate func moved(by units: Int) -> TextPlaceholder {
        TextPlaceholder(unitOffset: unitOffset + units, byteCount: byteCount)
    }
}

extension Array {
    /// The first index where `isInUpperPart` holds, by binary search; the array must be
    /// partitioned (every element where it fails comes first).
    fileprivate func partitionIndex(where isInUpperPart: (Element) -> Bool) -> Int {
        var (low, high) = (startIndex, endIndex)
        while low < high {
            let middle = (low + high) / 2
            if isInUpperPart(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
