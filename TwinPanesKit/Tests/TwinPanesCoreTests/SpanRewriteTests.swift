import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// A clock that moves only when a test moves it.
final class ManualClock: Sendable {
    private let instant = Mutex(ContinuousClock.now)
    var now: ContinuousClock.Instant { instant.withLock { $0 } }
    func advance(by duration: Duration) { instant.withLock { $0 += duration } }
}

struct SpanRewriteTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SpanRewriteTests-\(UUID().uuidString)")
    let fileLength = 64
    let span: Range<UInt64> = 8..<40
    let buffer: EditBuffer
    let add: AddBuffer

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("file.bin")
        try Data((0..<fileLength).map { UInt8($0) }).write(to: url)
        buffer = try EditBuffer(original: ByteSource(url: url), addDirectory: folder)
        add = try #require(buffer.add)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func rewrite(
        availableSpace: UInt64? = nil, chunkSize: Int = SpanRewrite.defaultChunkSize,
        clock: ManualClock = ManualClock()
    ) -> SpanRewrite {
        SpanRewrite(
            snapshot: buffer.snapshot(), span: span, add: add, availableSpace: availableSpace,
            chunkSize: chunkSize, now: { clock.now })
    }

    @Test func writesTheProducedBytesAsOneRunInTheAddBuffer() throws {
        defer { cleanUp() }
        _ = try add.append(Data([0xEE]))
        let written = try rewrite().write(expectedLength: 40) { writer in
            try writer.forEachSpanChunk { try writer.append(Data($0.map { ~$0 })) }
            try writer.append(Data([0xAB]))
        }
        #expect(written.span == span && written.base.isSameVersion(as: buffer.tree))
        #expect(written.added == 1..<34)
        #expect(try add.read(written.added) == Data(span.map { ~UInt8($0) } + [0xAB]))
    }

    @Test func readsTheSpanInOrderInChunks() throws {
        defer { cleanUp() }
        var chunks: [Data] = []
        _ = try rewrite(chunkSize: 10).write(expectedLength: 0) { writer in
            try writer.forEachSpanChunk { chunks.append($0) }
        }
        #expect(chunks.map(\.count) == [10, 10, 10, 2])
        #expect(Data(chunks.joined()) == Data(span.map { UInt8($0) }))
    }

    @Test func refusesBeforeWritingWhenTheBytesDontFit() throws {
        defer { cleanUp() }
        var produced = false
        #expect(throws: SpanRewriteError.notEnoughSpace(needed: 11, available: 10)) {
            try rewrite(availableSpace: 10).write(expectedLength: 11) { _ in produced = true }
        }
        #expect(!produced && add.length == 0)
    }

    @Test func stopsAtTheNextAppendOnceCancelled() throws {
        defer { cleanUp() }
        let cancellation = SearchCancellation()
        #expect(throws: CancellationError.self) {
            try rewrite().write(expectedLength: 2, cancellation: cancellation) { writer in
                try writer.append(Data([1]))
                cancellation.cancel()
                try writer.append(Data([2]))
            }
        }
        #expect(add.length == 1)
    }

    @Test func anotherAppendAmongTheNewBytesIsAnEdit() throws {
        defer { cleanUp() }
        #expect(throws: SpanRewriteError.fileEdited) {
            try rewrite().write(expectedLength: 3) { writer in
                try writer.append(Data([1]))
                _ = try add.append(Data([0xEE]))
                try writer.append(Data([2]))
            }
        }
    }

    @Test func reportsProgressAtMostOncePerIntervalAndAlwaysTheEnd() throws {
        defer { cleanUp() }
        let clock = ManualClock()
        let reports = Mutex<[Double]>([])
        _ = try rewrite(clock: clock).write(
            expectedLength: 0, progress: { fraction in reports.withLock { $0.append(fraction) } }
        ) { writer in
            writer.reportProgress(0.1)
            clock.advance(by: SpanRewrite.progressInterval / 2)
            writer.reportProgress(0.2)
            clock.advance(by: SpanRewrite.progressInterval / 2)
            writer.reportProgress(0.3)
        }
        #expect(reports.withLock { $0 } == [0.1, 0.3, 1])
    }

    @Test func reportsTheShareOfTheSpanReadPerChunk() throws {
        defer { cleanUp() }
        let clock = ManualClock()
        let reports = Mutex<[Double]>([])
        _ = try rewrite(chunkSize: 16, clock: clock).write(
            expectedLength: 0, progress: { fraction in reports.withLock { $0.append(fraction) } }
        ) { writer in
            try writer.forEachSpanChunk { _ in clock.advance(by: SpanRewrite.progressInterval) }
        }
        #expect(reports.withLock { $0 } == [0.5, 1])
    }
}
