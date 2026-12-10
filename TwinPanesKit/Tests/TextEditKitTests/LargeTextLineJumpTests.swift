import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Lines of equal length, so that a line's first byte follows from its number, over enough
/// bytes that one small chunk indexes only some of them.
private let lineByteCount: UInt64 = 10
private let lineCount: UInt64 = 2_000
private let text = Data((0..<lineCount).map { String(format: "%09d\n", $0) }.joined().utf8)
private let indexedLine = 10
private let lateLine = 1_500

private func start(ofLine line: Int) -> UInt64 { UInt64(line - 1) * lineByteCount }

@Suite @MainActor final class LargeTextLineJumpTests {
    private let queue = DispatchQueue(label: "LargeTextLineJumpTests")
    private let jump = LargeTextLineJump()
    private var arrivals: [UInt64?] = []
    private var failures = 0
    private let source = InMemoryFile(data: text)
    private var scanner = SparseLineScanner(
        EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
    private lazy var content = LargeTextContent(
        source: source, index: scanner.index, lookupQueue: queue)

    init() {
        jump.onEnd = { [weak self] result in
            switch result {
            case .success(let byte): self?.arrivals.append(byte)
            case .failure: self?.failures += 1
            }
        }
    }

    /// Returns once a lookup and any it led to have answered.
    private func settle() async {
        for _ in 0..<2 {
            await withCheckedContinuation { done in
                queue.async { DispatchQueue.main.async { done.resume() } }
            }
        }
    }

    /// Indexes one chunk, which is the smallest there is, or the whole text.
    private func index(toEnd: Bool = false) throws {
        repeat {
            try scanner.scanChunk(of: source, byteCount: 1)
        } while toEnd && !scanner.index.isComplete
        content.update(scanner.index)
    }

    private func look(isIndexingOver: Bool = false) async {
        jump.look(in: content, isIndexingOver: isIndexingOver)
        await settle()
    }

    @Test func aLineAlreadyIndexedIsAnsweredAtOnce() async throws {
        try index()
        jump.start(to: LineColumn(line: indexedLine))
        await look()
        #expect(arrivals == [start(ofLine: indexedLine)])
        #expect(jump.target == nil)
    }

    @Test func aLaterLineIsAnsweredOnceTheIndexReachesIt() async throws {
        try index()
        jump.start(to: LineColumn(line: lateLine))
        await look()
        #expect(arrivals.isEmpty)
        #expect(jump.target == LineColumn(line: lateLine))
        try index(toEnd: true)
        await look()
        #expect(arrivals == [start(ofLine: lateLine)])
    }

    @Test func theIndexMovingOnDuringALookupIsAskedAgain() async throws {
        try index()
        jump.start(to: LineColumn(line: lateLine))
        queue.suspend()
        jump.look(in: content, isIndexingOver: false)
        try index(toEnd: true)
        jump.look(in: content, isIndexingOver: false)
        queue.resume()
        await settle()
        #expect(arrivals == [start(ofLine: lateLine)])
    }

    @Test func aCancelledJumpIsNotAnswered() async throws {
        try index()
        jump.start(to: LineColumn(line: indexedLine))
        queue.suspend()
        jump.look(in: content, isIndexingOver: false)
        jump.cancel()
        queue.resume()
        await settle()
        #expect(arrivals.isEmpty)
        #expect(jump.target == nil)
    }

    @Test func onlyTheNewestTargetIsAnswered() async throws {
        try index()
        queue.suspend()
        jump.start(to: LineColumn(line: indexedLine))
        jump.look(in: content, isIndexingOver: false)
        jump.start(to: LineColumn(line: indexedLine + 1))
        jump.look(in: content, isIndexingOver: false)
        queue.resume()
        await settle()
        #expect(arrivals == [start(ofLine: indexedLine + 1)])
    }

    @Test func indexingThatEndsShortOfTheLineGivesTheJumpUp() async throws {
        try index()
        jump.start(to: LineColumn(line: lateLine))
        await look()
        await look(isIndexingOver: true)
        #expect(arrivals == [nil])
        #expect(jump.target == nil)
    }

    @Test func aFailedLookupEndsTheJump() async throws {
        try index()
        content = LargeTextContent(
            source: InMemoryFile(data: Data()), index: scanner.index, lookupQueue: queue)
        jump.start(to: LineColumn(line: indexedLine))
        await look()
        #expect(failures == 1)
        #expect(jump.target == nil)
    }
}
