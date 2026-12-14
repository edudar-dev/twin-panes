import Foundation

/// Hex Replace All above `SpanRewrite.matchThreshold` (D72,
/// docs/spec/editors.md#in-file-find-and-replace): one pass
/// over the span that finds and replaces as it writes, keeping no match list, so it
/// covers a 4 GiB file with millions of matches.
extension SpanWriter {
    /// Bytes of output gathered before they go to the add buffer, so a short pattern with a
    /// long replacement doesn't grow one chunk's output without bound.
    static let replaceFlushSize = 4 << 20

    /// Writes the span with every non-overlapping match of `pattern`, from the span's
    /// start, replaced by `replacement`, and returns how many it replaced. A match that
    /// straddles two chunks counts. Throws as `append(_:)` and `forEachSpanChunk(_:)` do.
    public func replaceMatches(of pattern: SearchPattern, with replacement: Data) throws -> Int {
        let m = pattern.count
        var count = 0
        var output = Data()
        // The bytes no match has been looked for in yet: the last `m - 1` of a chunk, or
        // fewer when a match ran into them.
        var carry = Data()
        try forEachSpanChunk { chunk in
            var window = carry
            window.append(chunk)
            let unchecked = window.count - (m - 1)
            var copied = 0
            var failure: (any Error)?
            window.withUnsafeBytes { buffer in
                SearchScan.matches(pattern, in: buffer, before: unchecked, from: 0) { at in
                    output.append(window[copied..<at])
                    output.append(replacement)
                    count += 1
                    copied = at + m
                    guard output.count >= Self.replaceFlushSize else { return copied }
                    do {
                        try append(output)
                    } catch {
                        failure = error
                        return nil
                    }
                    output.removeAll(keepingCapacity: true)
                    return copied
                }
            }
            if let failure { throw failure }
            let kept = max(copied, unchecked)
            output.append(window[copied..<kept])
            carry = Data(window[kept...])
            try append(output)
            output.removeAll(keepingCapacity: true)
        }
        try append(carry)
        return count
    }
}

extension SpanRewrite {
    /// The most bytes replacing matches of `pattern` in the span with `replacement` can
    /// write: the span itself, plus the growth of as many matches as fit in it. Used for
    /// the free-space check, which runs before the matches are counted.
    public func longestResult(replacing pattern: SearchPattern, with replacement: Data) -> UInt64 {
        let m = UInt64(pattern.count)
        let r = UInt64(replacement.count)
        guard r > m else { return UInt64(span.count) }
        return UInt64(span.count) + UInt64(span.count) / m * (r - m)
    }
}
