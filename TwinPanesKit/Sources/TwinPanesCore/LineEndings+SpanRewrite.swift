import Foundation

extension SpanWriter {
    /// Writes the span, text in `encoding` that starts after any byte order mark, with
    /// every line ending as `target`; every other byte comes out as it was. Throws as
    /// `forEachSpanChunk(_:)` and `append(_:)` do.
    public func rewriteLineEndings(in encoding: TextEncoding, to target: LineEnding) throws {
        var rewriter = LineEndingRewriter(encoding: encoding, to: target)
        try forEachSpanChunk { try append(rewriter.rewrite($0)) }
        try append(rewriter.finish())
    }
}

extension SpanRewrite {
    /// The most bytes one line ending can grow into: CR or LF, one unit, becomes CR LF.
    private static let longestLineEndingGrowth: UInt64 = 2

    /// The span (the text after the byte order mark, which the caller leaves out) with
    /// every line ending as `target`, written off the main actor like any rewrite; the
    /// session then swaps it in with `EditorSession.finishSpanRewrite`. Throws as
    /// `write(expectedLength:…)` and `SpanWriter.rewriteLineEndings(in:to:)` do.
    public func rewriteLineEndings(
        in encoding: TextEncoding, to target: LineEnding,
        cancellation: SearchCancellation = .init(), progress: Progress? = nil
    ) throws -> Written {
        try write(
            expectedLength: UInt64(span.count) * Self.longestLineEndingGrowth,
            cancellation: cancellation, progress: progress
        ) {
            try $0.rewriteLineEndings(in: encoding, to: target)
        }
    }
}
