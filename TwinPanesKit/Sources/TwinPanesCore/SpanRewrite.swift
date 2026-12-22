import Foundation

public enum SpanRewriteError: Error, Equatable, CustomStringConvertible {
    /// The volume holding the add buffer has less room than the rewrite expects to write.
    case notEnoughSpace(needed: UInt64, available: UInt64)
    /// Another edit changed the version or wrote to the add buffer while the rewrite ran;
    /// the bytes it wrote stay unused (the add buffer is append-only).
    case fileEdited

    public var description: String {
        switch self {
        case .notEnoughSpace(let needed, let available):
            let format = { (bytes: UInt64) in
                ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            }
            return "Not enough space: needs \(format(needed)), \(format(available)) free"
        case .fileEdited: return "The file was edited"
        }
    }
}

/// Rewrites one span of a version as one run of new bytes in the add buffer
/// (D72, docs/spec/storage.md#piece-tree-and-edit-buffer), so an edit with many matches
/// adds one piece rather than one
/// per match. The caller produces the new bytes (from the span's chunks, or from decoded
/// text) through a `SpanWriter`; the session then swaps the span for them (`Written`).
///
/// `write` blocks on I/O: run it off the main actor (`Searcher.run`).
public struct SpanRewrite: Sendable {
    /// Above this many matches a Replace All rewrites the span instead of adding a piece
    /// per match: the per-match edit runs on the main actor at about 4.3 µs a match
    /// (about 21 ms at this count), and each match adds pieces (D72,
    /// docs/spec/storage.md#piece-tree-and-edit-buffer).
    public static let matchThreshold = 5_000
    /// Progress goes out at most this often, and always once at the end.
    public static let progressInterval: Duration = .milliseconds(100)
    /// Bytes of the span read per chunk.
    public static let defaultChunkSize = 4 << 20

    /// How much of the input is done, from 0 to 1, called on the writing thread.
    public typealias Progress = @Sendable (Double) -> Void

    /// The new bytes, ready for the session to put in place of `span` in `base`.
    public struct Written: Sendable {
        public let base: PieceTree
        public let span: Range<UInt64>
        /// Where the new bytes are in the add buffer.
        public let added: Range<UInt64>
        let add: AddBuffer

        /// Returns a copy targeting a different span in the same `base` tree (used when
        /// the replaced range's length is only known after streaming, such as overwrite paste).
        public func replacing(_ newSpan: Range<UInt64>) -> Written {
            precondition(newSpan.upperBound <= base.length, "a span past the end")
            return Written(base: base, span: newSpan, added: added, add: add)
        }
    }

    public let snapshot: EditSnapshot
    public let span: Range<UInt64>
    let add: AddBuffer
    /// Free bytes on the add buffer's volume when the rewrite was made; nil if unknown.
    let availableSpace: UInt64?
    public let chunkSize: Int
    let now: @Sendable () -> ContinuousClock.Instant

    /// A rewrite of `span` (which must lie in `snapshot`) into `add`, the add buffer
    /// `snapshot`'s session appends to. `now` stands in for the clock in tests.
    public init(
        snapshot: EditSnapshot, span: Range<UInt64>, add: AddBuffer, availableSpace: UInt64?,
        chunkSize: Int = SpanRewrite.defaultChunkSize,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        precondition(span.upperBound <= snapshot.length, "a span past the end")
        (self.snapshot, self.span, self.add) = (snapshot, span, add)
        (self.availableSpace, self.chunkSize, self.now) = (availableSpace, max(1, chunkSize), now)
    }

    /// Calls `produce` to write the new bytes and returns where they went. Throws
    /// `SpanRewriteError.notEnoughSpace` before writing when `expectedLength` doesn't fit,
    /// `CancellationError` once `cancellation` is set, `.fileEdited` when another append
    /// lands among the new bytes, and any error `produce` or a write throws.
    public func write(
        expectedLength: UInt64, cancellation: SearchCancellation = .init(),
        progress: Progress? = nil, _ produce: (SpanWriter) throws -> Void
    ) throws -> Written {
        if let availableSpace, expectedLength > availableSpace {
            throw SpanRewriteError.notEnoughSpace(needed: expectedLength, available: availableSpace)
        }
        let writer = SpanWriter(
            rewrite: self, cancellation: cancellation,
            throttle: ThrottledProgress(report: progress, now: now))
        try produce(writer)
        writer.finish()
        return Written(base: snapshot.tree, span: span, added: writer.written, add: add)
    }
}

/// Where a `SpanRewrite`'s producer writes the new bytes, in order; it lives on the
/// writing thread for one rewrite.
public final class SpanWriter {
    let rewrite: SpanRewrite
    private let cancellation: SearchCancellation
    private let throttle: ThrottledProgress
    /// The new bytes so far; anything else appended after they began breaks the run.
    private(set) var written: Range<UInt64>

    fileprivate init(
        rewrite: SpanRewrite, cancellation: SearchCancellation, throttle: ThrottledProgress
    ) {
        (self.rewrite, self.cancellation, self.throttle) = (rewrite, cancellation, throttle)
        let start = rewrite.add.length
        written = start..<start
    }

    /// Appends `bytes` after the ones written so far. Throws `CancellationError` once the
    /// rewrite is cancelled and `SpanRewriteError.fileEdited` if another edit appended.
    public func append(_ bytes: Data) throws {
        if cancellation.isCancelled { throw CancellationError() }
        let added = try rewrite.add.append(bytes)
        guard added.lowerBound == written.upperBound else { throw SpanRewriteError.fileEdited }
        written = written.lowerBound..<added.upperBound
    }

    /// Reports that `fraction` of the input is done; throttled to
    /// `SpanRewrite.progressInterval`.
    public func reportProgress(_ fraction: Double) { throttle.send(min(fraction, 1)) }

    /// Reads the span in order, the rewrite's `chunkSize` bytes at a time, calls `body` with
    /// each chunk and reports the share read as progress.
    public func forEachSpanChunk(_ body: (Data) throws -> Void) throws {
        let span = rewrite.span
        var at = span.lowerBound
        while at < span.upperBound {
            if cancellation.isCancelled { throw CancellationError() }
            let end = min(span.upperBound, at + UInt64(rewrite.chunkSize))
            let chunk = try rewrite.snapshot.readSequential(at..<end)
            guard UInt64(chunk.count) == end - at else {
                throw ByteSourceError.truncated(expected: end, available: at + UInt64(chunk.count))
            }
            try body(chunk)
            at = end
            reportProgress(Double(at - span.lowerBound) / Double(span.count))
        }
    }

    fileprivate func finish() { throttle.send(1) }
}

/// Lets progress through at most once per `SpanRewrite.progressInterval`, and the end
/// (1) once, always.
private final class ThrottledProgress {
    private let report: SpanRewrite.Progress?
    private let now: @Sendable () -> ContinuousClock.Instant
    private var lastSent: ContinuousClock.Instant?
    private var sentEnd = false

    init(report: SpanRewrite.Progress?, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        (self.report, self.now) = (report, now)
    }

    func send(_ fraction: Double) {
        guard let report, !sentEnd else { return }
        let instant = now()
        if fraction < 1, let lastSent, instant - lastSent < SpanRewrite.progressInterval {
            return
        }
        lastSent = instant
        sentEnd = fraction >= 1
        report(fraction)
    }
}
