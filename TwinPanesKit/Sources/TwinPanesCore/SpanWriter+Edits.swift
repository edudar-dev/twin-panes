import Foundation

/// Text-mode Replace All above `SpanRewrite.matchThreshold` (D72,
/// docs/spec/editors.md#in-file-find-and-replace): the
/// span written with a list of byte edits applied, so many matches add one piece.
extension SpanWriter {
    /// Bytes of output gathered before they go to the add buffer.
    static let editsFlushSize = 4 << 20

    /// Writes the span with `edits` (sorted, not overlapping, inside the span, in file
    /// bytes) applied. Throws `RangeReplacementError` for edits out of order, and as
    /// `append(_:)` and `forEachSpanChunk(_:)` do.
    public func applyEdits(_ edits: [RangeReplacement]) throws {
        var previousEnd = rewrite.span.lowerBound
        for (index, edit) in edits.enumerated() {
            guard edit.range.lowerBound >= previousEnd else {
                throw RangeReplacementError.unsortedOrOverlapping(index: index)
            }
            previousEnd = edit.range.upperBound
        }
        var next = 0
        var droppedUntil = rewrite.span.lowerBound
        var chunkStart = rewrite.span.lowerBound
        var output = Data()
        try forEachSpanChunk { chunk in
            let chunkEnd = chunkStart + UInt64(chunk.count)
            var position = chunkStart
            while position < chunkEnd {
                if position < droppedUntil {
                    position = min(droppedUntil, chunkEnd)
                } else if next < edits.count, edits[next].range.lowerBound < chunkEnd {
                    let edit = edits[next]
                    output.append(
                        copy(of: chunk, from: chunkStart, position..<edit.range.lowerBound))
                    output.append(edit.bytes)
                    position = edit.range.lowerBound
                    droppedUntil = edit.range.upperBound
                    next += 1
                } else {
                    output.append(copy(of: chunk, from: chunkStart, position..<chunkEnd))
                    position = chunkEnd
                }
            }
            chunkStart = chunkEnd
            if output.count >= Self.editsFlushSize {
                try append(output)
                output.removeAll(keepingCapacity: true)
            }
        }
        // Edits at the span's end, which no chunk reaches.
        for edit in edits[next...] { output.append(edit.bytes) }
        try append(output)
    }

    private func copy(of chunk: Data, from chunkStart: UInt64, _ bytes: Range<UInt64>) -> Data {
        let start = chunk.startIndex + Int(bytes.lowerBound - chunkStart)
        return chunk[start..<start + Int(bytes.count)]
    }
}

extension SpanRewrite {
    /// The most bytes the span can become with `edits` applied, for the free-space check.
    public func longestResult(applying edits: [RangeReplacement]) -> UInt64 {
        edits.reduce(UInt64(span.count)) { total, edit in
            total + max(UInt64(edit.bytes.count), UInt64(edit.range.count))
                - UInt64(edit.range.count)
        }
    }
}
