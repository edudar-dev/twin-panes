import Foundation

extension SpanWriter {
    /// Writes the span, which starts at the file's start, as UTF-8: skips the byte order
    /// mark `detection` found, converts the rest with `UTF8Converter`. Throws
    /// `UTF8ConversionError.alreadyUTF8`, and as `forEachSpanChunk(_:)` and `append(_:)` do.
    public func convertToUTF8(from detection: EncodingDetection) throws {
        var converter = try UTF8Converter(from: detection.encoding)
        var toSkip = detection.byteOrderMarkLength
        try forEachSpanChunk { chunk in
            let skipped = min(toSkip, chunk.count)
            toSkip -= skipped
            try append(converter.convert(chunk.dropFirst(skipped)))
        }
        try append(converter.finish())
    }
}

extension SpanRewrite {
    /// The span (the whole file, so the byte order mark is dropped) as UTF-8, written off
    /// the main actor like any rewrite; the session then swaps it in with
    /// `EditorSession.finishSpanRewrite`. Throws as `write(expectedLength:…)` and
    /// `SpanWriter.convertToUTF8(from:)` do.
    public func convertToUTF8(
        from detection: EncodingDetection, cancellation: SearchCancellation = .init(),
        progress: Progress? = nil
    ) throws -> Written {
        try write(
            expectedLength: longestUTF8(of: detection), cancellation: cancellation,
            progress: progress
        ) {
            try $0.convertToUTF8(from: detection)
        }
    }

    /// The most bytes the span can become: a byte of a single-byte encoding holds at most a
    /// three-byte character, a two-byte UTF-16 unit too (a pair is four bytes for four).
    /// For the free-space check.
    private func longestUTF8(of detection: EncodingDetection) -> UInt64 {
        let isUTF16 = detection.encoding.singleByteTable == nil
        return isUTF16 ? UInt64(span.count) / 2 * 3 + 1 : UInt64(span.count) * 3
    }
}
