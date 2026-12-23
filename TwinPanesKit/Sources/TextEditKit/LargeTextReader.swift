import Foundation
import TwinPanesCore

/// One version of a tab's file, as the large-text viewer reads it.
public struct LargeTextVersion {
    let snapshot: EditSnapshot
    /// The session's buffer; a reload from disk replaces it.
    let buffer: EditBuffer
    /// How often another app has written into the file while it was read live.
    let outsideRewrites: Int

    public init(snapshot: EditSnapshot, buffer: EditBuffer, outsideRewrites: Int) {
        self.snapshot = snapshot
        self.buffer = buffer
        self.outsideRewrites = outsideRewrites
    }

    /// Whether equal places in the two versions' trees hold equal bytes, so that an index
    /// of one holds for the other up to where their trees differ (D76, docs/spec/editors.md#read-only-large-text-viewer).
    fileprivate func sharesPlaces(with other: Self) -> Bool {
        buffer.lineage == other.buffer.lineage && outsideRewrites == other.outsideRewrites
    }
}

/// Reads one tab's large text (D75, D76, docs/spec/editors.md#read-only-large-text-viewer): picks the encoding, makes the
/// content the surface shows and indexes its lines into it. One reading at a time: another
/// supersedes it, and nothing of a superseded one arrives. Releasing the reader ends it.
@MainActor
final class LargeTextReader {
    typealias Detection = @Sendable (EditSnapshot, TextEncoding?) throws -> EncodingDetection

    /// Called when `content` has been replaced.
    var onContentChange: (@MainActor () -> Void)?
    /// Called when appended text is ready, with what puts it into `content`.
    var onContentExtension: (@MainActor (_ extend: () -> Void) -> Void)?
    /// Called when `scannedFraction`, `isComplete`, `lineEndings` or `failure` may have
    /// changed.
    var onProgressChange: (@MainActor () -> Void)?

    /// The latest reading's text; nil before the first is made and if it couldn't be.
    private(set) var content: LargeTextContent?
    /// The share of the text indexed, 0 to 1.
    private(set) var scannedFraction = 0.0
    /// Why the file couldn't be read, or not to its end.
    private(set) var failure: (any Error)?
    var encoding: TextEncoding? { shown?.index.encoding }
    var isComplete: Bool { shown?.index.isComplete ?? false }
    /// Of the lines indexed so far.
    var lineEndings: LineEndingCounts? { shown?.index.lineEndings }

    /// The version `content` reads and as far as it is indexed.
    private var shown: (version: LargeTextVersion, index: SparseLineIndex)?
    private let indexer: BackgroundLineIndexer
    private let queue: DispatchQueue
    private let detect: Detection
    /// The only reading still wanted: a later one, or `stop()`, moves it on.
    private var latestRead = 0

    /// The arguments stand in for the indexer, the queue the encoding is picked on and the
    /// detection in tests.
    init(
        indexer: BackgroundLineIndexer = BackgroundLineIndexer(), queue: DispatchQueue? = nil,
        detect: @escaping Detection = LargeTextReader.detect
    ) {
        self.indexer = indexer
        self.queue = queue ?? DispatchQueue(label: "TwinPanes.LargeTextReader", qos: .userInitiated)
        self.detect = detect
    }

    /// The text being read is of another file than the last shown: truncated, rewritten or
    /// replaced, not appended to.
    private(set) var readsReplacement = false

    /// Whether `version` only adds to the text shown, which then stays while it is read.
    func isAppend(_ version: LargeTextVersion) -> Bool {
        guard let shown else { return false }
        return version.buffer !== shown.version.buffer && version.sharesPlaces(with: shown.version)
    }

    /// Reads `version` as `encoding`, or as its first 64 KiB suggest when nil. The last
    /// content stays until the new one is made, but is indexed no further, and `failure`
    /// is cleared. What the last index holds of unchanged text is kept.
    func read(_ version: LargeTextVersion, as encoding: TextEncoding?) {
        stop()
        failure = nil
        readsReplacement = shown.map { $0.version.buffer.history != version.buffer.history } == true
        let read = latestRead
        let previous = shown.flatMap { shown in
            version.sharesPlaces(with: shown.version)
                ? (tree: shown.version.snapshot.tree, index: shown.index) : nil
        }
        let extends = isAppend(version) && content != nil
        // Only the main actor loads `self`, so it is never released on the queue.
        let receive: @MainActor @Sendable (Result<SparseLineScanner, any Error>) -> Void = {
            [weak self] result in
            guard let self, read == latestRead else { return }
            if extends, case .success(let scanner) = result, scanner.index.encoding == self.encoding
            {
                extend(with: scanner, of: version)
            } else {
                show(result, of: version)
            }
        }
        queue.async { [detect, snapshot = version.snapshot] in
            let result = Result {
                let detection = try detect(snapshot, encoding)
                guard let previous else { return SparseLineScanner(detection) }
                var scanner = SparseLineScanner(
                    resuming: previous.index, as: detection,
                    firstChangedByte: snapshot.tree.firstChangedByte(since: previous.tree))
                // Indexed before it is shown, so that the rows never get fewer.
                if extends && previous.index.isComplete {
                    while !scanner.index.isComplete { try scanner.scanChunk(of: snapshot) }
                }
                return scanner
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { receive(result) } }
        }
    }

    /// Drops a reading not yet made and ends indexing. What has been read stays.
    func stop() {
        latestRead += 1
        indexer.cancel()
    }

    private func show(
        _ result: Result<SparseLineScanner, any Error>, of version: LargeTextVersion
    ) {
        switch result {
        case .success(let scanner):
            content = LargeTextContent(source: version.snapshot, index: scanner.index)
            shown = (version, scanner.index)
            scannedFraction = BackgroundLineIndexer.scannedFraction(
                of: scanner.index, textByteCount: version.snapshot.length)
            failure = nil
            indexer.start(scanner, over: version.snapshot) { [weak self] in self?.take($0) }
        case .failure(let error):
            content = nil
            shown = nil
            scannedFraction = 0
            failure = error
        }
        onContentChange?()
        onProgressChange?()
    }

    private func extend(with scanner: SparseLineScanner, of version: LargeTextVersion) {
        shown = (version, scanner.index)
        scannedFraction = BackgroundLineIndexer.scannedFraction(
            of: scanner.index, textByteCount: version.snapshot.length)
        onContentExtension? { content?.extend(source: version.snapshot, index: scanner.index) }
        indexer.start(scanner, over: version.snapshot) { [weak self] in self?.take($0) }
        onProgressChange?()
    }

    private func take(_ update: LineIndexUpdate) {
        shown?.index = update.index
        scannedFraction = update.scannedFraction
        failure = update.failure
        content?.update(update.index)
        onProgressChange?()
    }

    private nonisolated static func detect(
        _ snapshot: EditSnapshot, as encoding: TextEncoding?
    ) throws -> EncodingDetection {
        guard let encoding else { return try EncodingDetector.detectFromSample(snapshot) }
        return try EncodingDetector.detect(snapshot, as: encoding)
    }
}
