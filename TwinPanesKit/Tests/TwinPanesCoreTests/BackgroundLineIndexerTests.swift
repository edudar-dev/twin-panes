import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// Text for a scan to read, calling `onRead` with the number of each read first. It has no
/// cached reads, so that a scan through the view's page cache fails.
final class ScannedBytes: ByteReading {
    struct CachedRead: Error {}

    let data: Data
    let length: UInt64
    let reads = Atomic(0)
    private let onRead: @Sendable (Int) throws -> Void

    init(
        _ data: Data, length: Int? = nil,
        onRead: @escaping @Sendable (Int) throws -> Void = { _ in }
    ) {
        self.data = data
        self.length = UInt64(length ?? data.count)
        self.onRead = onRead
    }

    func read(_ range: Range<UInt64>) throws -> Data { throw CachedRead() }

    func readSequential(_ range: Range<UInt64>) throws -> Data {
        try onRead(reads.add(1, ordering: .relaxed).newValue)
        return data[Int(range.lowerBound)..<min(data.count, Int(range.upperBound))]
    }
}

@MainActor
@Suite struct BackgroundLineIndexerTests {
    private static let chunk = 40
    private static let segment = 8
    private static let spacing = 16
    private static let lineCount = 100
    static let text = Data(String(repeating: "abc\n", count: lineCount).utf8)
    private static let detection = EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)

    let queue = OperationQueue()
    private let clock = ManualClock()
    let received = Received()

    @MainActor final class Received {
        var updates: [LineIndexUpdate] = []
    }

    func makeIndexer() -> BackgroundLineIndexer {
        BackgroundLineIndexer(
            queue: queue, chunkByteCount: Self.chunk, now: { [clock] in clock.now })
    }

    private static func scanner() -> SparseLineScanner {
        SparseLineScanner(detection, segmentByteCount: segment, checkpointByteSpacing: spacing)
    }

    func start(
        _ indexer: BackgroundLineIndexer, over source: ScannedBytes,
        scanner: SparseLineScanner = scanner()
    ) {
        indexer.start(scanner, over: source) { [received] in received.updates.append($0) }
    }

    /// Blocks until every run is over; the main actor gets none of their updates meanwhile.
    func waitForRuns() { queue.waitUntilAllOperationsAreFinished() }

    /// Waits, leaving the main actor free, for every run to finish and its updates to arrive.
    func settle() async {
        await withCheckedContinuation { continuation in
            queue.addBarrierBlock { DispatchQueue.main.async { continuation.resume() } }
        }
    }

    /// For a source's `onRead`: holds the read until the main actor has what the run published
    /// before it, so that every publication arrives by itself. Needs the main actor free.
    private nonisolated static func awaitDelivery() { DispatchQueue.main.sync {} }

    private static func fullIndex(of data: Data) throws -> SparseLineIndex {
        var scanner = scanner()
        let source = MemoryBytes(data)
        while !scanner.index.isComplete { try scanner.scanChunk(of: source) }
        return scanner.index
    }

    @Test func theLastUpdateIsTheCompleteIndexReadSequentially() async throws {
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Self.text))
        await settle()
        let last = try #require(received.updates.last)
        #expect(last.index == (try Self.fullIndex(of: Self.text)))
        #expect(last.scannedFraction == 1)
        #expect(last.failure == nil)
    }

    @Test func whileTheClockStandsOnlyTheFirstAndLastChunksArePublished() async {
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Self.text) { _ in Self.awaitDelivery() })
        await settle()
        #expect(received.updates.map(\.index.isComplete) == [false, true])
    }

    @Test func anUpdateIsPublishedOncePerInterval() async {
        let readsPerInterval = 4
        let step = BackgroundLineIndexer.publishInterval / readsPerInterval
        let source = ScannedBytes(Self.text) { [clock] _ in
            Self.awaitDelivery()
            clock.advance(by: step)
        }
        let indexer = makeIndexer()
        start(indexer, over: source)
        await settle()
        let reads = source.reads.load(ordering: .relaxed)
        // The first read's, then one for every fourth after it or the last, whichever comes.
        let afterTheFirst = (reads - 1 + readsPerInterval - 1) / readsPerInterval
        #expect(reads > readsPerInterval + 1)
        #expect(received.updates.count == 1 + afterTheFirst)
    }

    @Test func progressGrowsWithTheScannedBytes() async {
        let source = ScannedBytes(Self.text) { [clock] _ in
            Self.awaitDelivery()
            clock.advance(by: BackgroundLineIndexer.publishInterval)
        }
        let indexer = makeIndexer()
        start(indexer, over: source)
        await settle()
        let fractions = received.updates.map(\.scannedFraction)
        #expect(fractions.count == source.reads.load(ordering: .relaxed))
        #expect(fractions == fractions.sorted())
        #expect(
            received.updates.dropLast().allSatisfy {
                $0.scannedFraction
                    == Double($0.index.lastRowStart.byteOffset) / Double(Self.text.count)
            })
    }

    @Test func aBusyMainActorIsLeftOnlyTheLatestUpdate() async {
        let source = ScannedBytes(Self.text) { [clock] _ in
            clock.advance(by: BackgroundLineIndexer.publishInterval)
        }
        let indexer = makeIndexer()
        start(indexer, over: source)
        // Every chunk is published while the main actor can take none.
        waitForRuns()
        await settle()
        #expect(source.reads.load(ordering: .relaxed) > 1)
        #expect(received.updates.map(\.index.isComplete) == [true])
    }

    @Test func anEmptyTextCompletes() async {
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Data()))
        await settle()
        #expect(received.updates.map(\.scannedFraction) == [1])
    }

    @Test func aReadErrorIsReportedWithWhatWasIndexed() async throws {
        let failingRead = 3
        let error = ByteSourceError.readFailed(offset: UInt64(Self.chunk), errno: EIO)
        let indexer = makeIndexer()
        start(
            indexer,
            over: ScannedBytes(Self.text) { if $0 == failingRead { throw error } })
        await settle()
        let last = try #require(received.updates.last)
        #expect(last.failure as? ByteSourceError == error)
        #expect(!last.index.isComplete)
        #expect(last.index.lastRowStart.byteOffset > UInt64(Self.chunk))
    }

    @Test func aTextThatGotShorterIsReportedAsTruncated() async throws {
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Self.text, length: Self.text.count + 1))
        await settle()
        let failure = try #require(received.updates.last?.failure as? ByteSourceError)
        guard case .truncated = failure else {
            Issue.record("\(failure)")
            return
        }
    }

    @Test func aResumedScanReadsOnFromTheKeptCheckpoints() async throws {
        let previous = try Self.fullIndex(of: Self.text)
        let edited = Self.text + Data("more\n".utf8)
        let scanner = SparseLineScanner(
            resuming: previous, as: Self.detection, firstChangedByte: UInt64(Self.text.count))
        let source = ScannedBytes(edited)
        let indexer = makeIndexer()
        start(indexer, over: source, scanner: scanner)
        await settle()
        #expect(received.updates.last?.index == (try Self.fullIndex(of: edited)))
        #expect(source.reads.load(ordering: .relaxed) == 1)
    }

    @Test func resumingAnUnchangedTextPublishesItWithoutReading() async throws {
        let previous = try Self.fullIndex(of: Self.text)
        let scanner = SparseLineScanner(
            resuming: previous, as: Self.detection, firstChangedByte: nil)
        let source = ScannedBytes(Self.text)
        let indexer = makeIndexer()
        start(indexer, over: source, scanner: scanner)
        await settle()
        #expect(received.updates.map(\.index) == [previous])
        #expect(source.reads.load(ordering: .relaxed) == 0)
    }
}
