import Foundation
import TwinPanesCore

/// One version of a tab's file, as `LargeTextReader` takes it.
struct LargeTextVersion {
    let snapshot: EditSnapshot
}

/// Reads one tab's large text (`docs/plans/M9b.md`, D-d, D-g): picks the encoding, makes the
/// content the surface shows and indexes its lines into it. One reading at a time: another
/// supersedes it, and nothing of a superseded one arrives. Releasing the reader ends it.
@MainActor
final class LargeTextReader {
    typealias Detection = @Sendable (EditSnapshot, TextEncoding?) throws -> EncodingDetection

    /// Called when `content` has been replaced.
    var onContentChange: (@MainActor () -> Void)?
    /// Called when `scannedFraction`, `isComplete`, `lineEndings` or `failure` may have
    /// changed.
    var onProgressChange: (@MainActor () -> Void)?

    /// The latest reading's text; nil before the first is made and if it couldn't be.
    private(set) var content: LargeTextContent?
    /// The share of the text indexed, 0 to 1.
    private(set) var scannedFraction = 0.0
    /// Why the file couldn't be read, or not to its end.
    private(set) var failure: (any Error)?
    var encoding: TextEncoding? { index?.encoding }
    var isComplete: Bool { index?.isComplete ?? false }
    /// Of the lines indexed so far.
    var lineEndings: LineEndingCounts? { index?.lineEndings }

    private var index: SparseLineIndex?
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

    /// Reads `version` as `encoding`, or as its first 64 KiB suggest when nil. The last
    /// content stays until the new one is made, but is indexed no further.
    func read(_ version: LargeTextVersion, as encoding: TextEncoding?) {
        stop()
        let read = latestRead
        // Only the main actor loads `self`, so it is never released on the queue.
        let receive: @MainActor @Sendable (Result<SparseLineScanner, any Error>) -> Void = {
            [weak self] result in
            guard let self, read == latestRead else { return }
            show(result, of: version.snapshot)
        }
        queue.async { [detect, snapshot = version.snapshot] in
            let result = Result { SparseLineScanner(try detect(snapshot, encoding)) }
            DispatchQueue.main.async { MainActor.assumeIsolated { receive(result) } }
        }
    }

    /// Drops a reading not yet made and ends indexing. What has been read stays.
    func stop() {
        latestRead += 1
        indexer.cancel()
    }

    private func show(_ result: Result<SparseLineScanner, any Error>, of snapshot: EditSnapshot) {
        switch result {
        case .success(let scanner):
            content = LargeTextContent(source: snapshot, index: scanner.index)
            index = scanner.index
            scannedFraction = scanner.index.isComplete ? 1 : 0
            failure = nil
            indexer.start(scanner, over: snapshot) { [weak self] in self?.take($0) }
        case .failure(let error):
            content = nil
            index = nil
            scannedFraction = 0
            failure = error
        }
        onContentChange?()
        onProgressChange?()
    }

    private func take(_ update: LineIndexUpdate) {
        index = update.index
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
