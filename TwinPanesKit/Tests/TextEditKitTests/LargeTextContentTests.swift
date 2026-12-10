import Foundation
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

private let lineCount = 20
/// Only a broken content makes a blocked read wait this long.
private let gateTimeout = DispatchTimeInterval.seconds(30)

/// Notes reads made on the main thread, and holds back sequential ones (Copy's) until
/// `release()` if asked to.
private final class ObservedFile: ByteReading {
    private let file = InMemoryFile(data: numberedLines(lineCount))
    private let holdsCopies: Bool
    private let gate = DispatchSemaphore(value: 0)
    private let (heldCopies, heldCopy) = AsyncStream<Void>.makeStream()
    let readOnMain = Mutex(false)
    let gateTimedOut = Mutex(false)

    init(holdsCopies: Bool = false) { self.holdsCopies = holdsCopies }

    var length: UInt64 { file.length }
    func waitUntilCopyIsReading() async { for await _ in heldCopies { return } }
    func release() { gate.signal() }

    func read(_ range: Range<UInt64>) throws -> Data {
        if Thread.isMainThread { readOnMain.withLock { $0 = true } }
        return try file.read(range)
    }

    func readSequential(_ range: Range<UInt64>) throws -> Data {
        if holdsCopies {
            heldCopy.yield()
            if gate.wait(timeout: .now() + gateTimeout) == .timedOut {
                gateTimedOut.withLock { $0 = true }
            }
        }
        return try read(range)
    }
}

private struct UnreadableFile: ByteReading {
    static let failure = ByteSourceError.readFailed(offset: 0, errno: EIO)
    let length: UInt64
    func read(_ range: Range<UInt64>) throws -> Data { throw Self.failure }
}

@MainActor
private func answer<Value: Sendable>(
    _ request: (@escaping @MainActor (Result<Value, any Error>) -> Void) -> Void
) async throws -> Value {
    try await withCheckedThrowingContinuation { done in
        request {
            MainActor.preconditionIsolated()
            done.resume(with: $0)
        }
    }
}

@Suite @MainActor struct LargeTextContentTests {
    private func index(chunks: Int? = nil) throws -> SparseLineIndex {
        try indexedText(numberedLines(lineCount), chunks: chunks).index
    }

    @Test func eachRequestIsReadOffTheMainThreadAndAnsweredOnIt() async throws {
        let file = ObservedFile()
        let content = LargeTextContent(source: file, index: try index())
        let rows = try await answer { content.rows(1..<3, pinned: nil, completion: $0) }
        #expect(rows.map(\.text) == ["line 01\n", "line 02\n"])
        let around = try await answer {
            content.rows(around: 80, before: 0, after: 1, completion: $0)
        }
        #expect(around.rows.map(\.text) == ["line 10\n"])
        let position = try await answer { content.locate(25, completion: $0) }
        #expect(position == VirtualTextRowPosition(number: 3, start: 24))
        let copied = try await answer { content.copyText(of: 5..<10, completion: $0) }
        #expect(copied == "00\nli")
        #expect(!file.readOnMain.withLock { $0 })
    }

    @Test func aLaterIndexGrowsTheExtentAndSaysSoOnce() async throws {
        let content = LargeTextContent(source: ObservedFile(), index: try index(chunks: 3))
        var changes = 0
        content.onExtentChange = { changes += 1 }
        #expect(content.extent.rowCount == 3)
        #expect(!content.extent.isComplete)
        #expect(try await answer { content.locate(100, completion: $0) } == nil)

        content.update(try index())
        content.update(try index())

        #expect(changes == 1)
        #expect(content.extent.isComplete)
        #expect(content.extent.rowCount == UInt64(lineCount + 1))
        let found = try await answer { content.locate(100, completion: $0) }
        #expect(found == VirtualTextRowPosition(number: 12, start: 96))
    }

    @Test func aReadFailureReachesEveryCompletion() async throws {
        let file = UnreadableFile(length: UInt64(numberedLines(lineCount).count))
        let content = LargeTextContent(source: file, index: try index())
        await #expect(throws: UnreadableFile.failure) {
            try await answer { content.rows(0..<1, pinned: nil, completion: $0) }
        }
        await #expect(throws: UnreadableFile.failure) {
            try await answer { content.rows(around: 0, before: 0, after: 1, completion: $0) }
        }
        await #expect(throws: UnreadableFile.failure) {
            try await answer { content.locate(0, completion: $0) }
        }
        await #expect(throws: UnreadableFile.failure) {
            try await answer { content.copyText(of: 0..<1, completion: $0) }
        }
    }

    @Test(.timeLimit(.minutes(1))) func aCopyStillBeingReadDoesNotHoldUpRows() async throws {
        let file = ObservedFile(holdsCopies: true)
        let content = LargeTextContent(source: file, index: try index())
        let copy = Task { try await answer { content.copyText(of: 0..<4, completion: $0) } }
        await file.waitUntilCopyIsReading()
        let rows = try await answer { content.rows(0..<1, pinned: nil, completion: $0) }
        file.release()
        #expect(rows.map(\.text) == ["line 00\n"])
        #expect(try await copy.value == "line")
        #expect(!file.gateTimedOut.withLock { $0 })
    }
}
