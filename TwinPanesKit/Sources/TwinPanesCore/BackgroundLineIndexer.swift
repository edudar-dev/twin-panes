import Foundation
import Synchronization

/// How far a `BackgroundLineIndexer` run has got.
public struct LineIndexUpdate: Sendable {
    /// What has been indexed so far; `isComplete` marks a run that reached the end.
    public let index: SparseLineIndex
    /// The share of the text the index covers, 0 to 1.
    public let scannedFraction: Double
    /// Why the run stopped short: what reading the text threw, `ByteSourceError.truncated`
    /// if it got shorter. Nil while the run goes on and when it completed.
    public let failure: (any Error)?

    fileprivate var isLast: Bool { index.isComplete || failure != nil }
}

/// The newest update the main actor has yet to take. One at most is kept: each snapshot
/// can hold its own copy of the checkpoint table, and the main actor may be busy.
private final class PendingUpdate: Sendable {
    private let latest = Mutex<LineIndexUpdate?>(nil)

    /// Whether nothing was waiting, so that the caller must arrange for a `take()`.
    func replace(with update: LineIndexUpdate) -> Bool {
        latest.withLock { latest in
            defer { latest = update }
            return latest == nil
        }
    }

    func take() -> LineIndexUpdate? {
        latest.withLock { latest in
            defer { latest = nil }
            return latest
        }
    }
}

/// Runs a `SparseLineScanner` off the main actor, one run at a time (D76,
/// docs/spec/editors.md#read-only-large-text-viewer). The caller cancels when its tab closes
/// or leaves text mode, and starts anew for
/// another encoding or snapshot, passing `SparseLineScanner(resuming:as:firstChangedByte:)`
/// with the last index it was given to keep what an edit did not move.
///
/// A published index is a value that shares the checkpoint table with the scanner, which
/// copies the table when it next adds to it: at most one copy per update, off the main
/// actor, of about 3 MiB for a 4 GiB text. Not worth a chunked table at ten a second.
@MainActor
public final class BackgroundLineIndexer {
    /// The shortest time between two updates of a run, apart from its last one.
    public nonisolated static let publishInterval = Duration.milliseconds(100)

    /// How many indexers of the app scan at once; further runs wait their turn.
    private static let maxConcurrentRuns = 2

    private static let sharedQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "BackgroundLineIndexer"
        queue.maxConcurrentOperationCount = maxConcurrentRuns
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let queue: OperationQueue
    private let chunkByteCount: Int
    private let now: @Sendable () -> ContinuousClock.Instant

    /// The run whose updates are wanted, and where they go.
    private var currentRun: SearchCancellation?
    private var onUpdate: (@MainActor (LineIndexUpdate) -> Void)?

    /// The arguments stand in for the app-wide queue, the chunk size and the clock in tests.
    public init(
        queue: OperationQueue? = nil,
        chunkByteCount: Int = SparseLineScanner.defaultChunkByteCount,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.queue = queue ?? Self.sharedQueue
        self.chunkByteCount = chunkByteCount
        self.now = now
    }

    deinit {
        currentRun?.cancel()
    }

    /// Cancels any earlier run and scans `source` on from where `scanner` is. The run
    /// publishes the first chunk's result, then at most one per `publishInterval`, and
    /// always the last: complete or failed. `onUpdate` gets each unless a newer one replaced
    /// it while the main actor was busy. Nothing of a cancelled run arrives, even if it was
    /// already on its way.
    public func start(
        _ scanner: SparseLineScanner, over source: some ByteReading,
        onUpdate: @escaping @MainActor (LineIndexUpdate) -> Void
    ) {
        cancel()
        let run = SearchCancellation()
        currentRun = run
        self.onUpdate = onUpdate
        // Only the main actor loads `self`: a load on the run's thread, however short, could
        // make that thread the one to release the indexer and what `onUpdate` captured.
        let receive: @MainActor @Sendable (LineIndexUpdate) -> Void = { [weak self] update in
            self?.deliver(update, of: run)
        }
        let pending = PendingUpdate()
        let publish: @Sendable (LineIndexUpdate) -> Void = { update in
            guard pending.replace(with: update) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let newest = pending.take() { receive(newest) }
                }
            }
        }
        let (chunkByteCount, now) = (self.chunkByteCount, self.now)
        queue.addOperation {
            Self.scan(
                scanner, over: source, chunkByteCount: chunkByteCount, run: run, now: now,
                publish: publish)
        }
    }

    /// Stops the run at its next chunk; `onUpdate` is not called again. Releasing the
    /// indexer does the same.
    public func cancel() {
        currentRun?.cancel()
        currentRun = nil
        onUpdate = nil
    }

    /// Checked here, on the actor that cancels, so that no update can slip past a cancel.
    private func deliver(_ update: LineIndexUpdate, of run: SearchCancellation) {
        guard !run.isCancelled else { return }
        onUpdate?(update)
    }

    private nonisolated static func scan(
        _ scanner: SparseLineScanner, over source: some ByteReading, chunkByteCount: Int,
        run: SearchCancellation, now: () -> ContinuousClock.Instant,
        publish: (LineIndexUpdate) -> Void
    ) {
        var scanner = scanner
        var lastPublished: ContinuousClock.Instant?
        while !run.isCancelled {
            var failure: (any Error)?
            do {
                try scanner.scanChunk(of: source, byteCount: chunkByteCount)
            } catch {
                failure = error
            }
            let update = LineIndexUpdate(
                index: scanner.index,
                scannedFraction: scannedFraction(of: scanner.index, textByteCount: source.length),
                failure: failure)
            let instant = now()
            if update.isLast || lastPublished.map({ instant - $0 >= publishInterval }) ?? true {
                publish(update)
                lastPublished = instant
            }
            if update.isLast { return }
        }
    }

    /// `LineIndexUpdate.scannedFraction` for `index`, also for a caller about to resume it.
    public nonisolated static func scannedFraction(
        of index: SparseLineIndex, textByteCount: UInt64
    ) -> Double {
        // A complete index's last row starts before the end it has reached.
        if index.isComplete { return 1 }
        return min(1, Double(index.lastRowStart.byteOffset) / Double(max(1, textByteCount)))
    }
}
