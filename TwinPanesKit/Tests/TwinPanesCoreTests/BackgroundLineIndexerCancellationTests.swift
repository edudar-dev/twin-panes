import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// Holds a scan inside its first read until released. Its waits have no deadline: a loaded
/// runner could pass one, and the test run's own time limit catches a hang.
private final class FirstReadGate: Sendable {
    private let entered = DispatchSemaphore(value: 0)
    private let released = DispatchSemaphore(value: 0)

    func hold(read number: Int) {
        guard number == 1 else { return }
        entered.signal()
        released.wait()
    }

    func waitUntilHeld() { entered.wait() }
    func release() { released.signal() }
}

extension BackgroundLineIndexerTests {
    @Test func updatesAlreadyOnTheirWayAreDroppedOnCancel() async {
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Self.text))
        // The run is over, but the main actor has not had its updates yet.
        waitForRuns()
        indexer.cancel()
        await settle()
        #expect(received.updates.isEmpty)
    }

    @Test func aNewerRunDropsTheEarlierRunsUpdates() async {
        let newer = Data("new\n".utf8)
        let indexer = makeIndexer()
        start(indexer, over: ScannedBytes(Self.text))
        waitForRuns()
        start(indexer, over: ScannedBytes(newer))
        await settle()
        #expect(received.updates.map(\.index.logicalLineCount) == [2])
    }

    @Test func cancellingStopsTheScanAtTheNextChunk() async {
        let gate = FirstReadGate()
        let source = ScannedBytes(Self.text) { gate.hold(read: $0) }
        let indexer = makeIndexer()
        start(indexer, over: source)
        gate.waitUntilHeld()
        indexer.cancel()
        gate.release()
        await settle()
        #expect(source.reads.load(ordering: .relaxed) == 1)
        #expect(received.updates.isEmpty)
    }

    @Test func releasingTheIndexerStopsTheScan() async {
        let gate = FirstReadGate()
        let source = ScannedBytes(Self.text) { gate.hold(read: $0) }
        var indexer: BackgroundLineIndexer? = makeIndexer()
        start(indexer!, over: source)
        gate.waitUntilHeld()
        indexer = nil
        gate.release()
        await settle()
        #expect(source.reads.load(ordering: .relaxed) == 1)
        #expect(received.updates.isEmpty)
    }

    @Test func aRunCancelledWhileWaitingForItsTurnReadsNothing() async {
        queue.isSuspended = true
        let source = ScannedBytes(Self.text)
        let indexer = makeIndexer()
        start(indexer, over: source)
        indexer.cancel()
        queue.isSuspended = false
        await settle()
        #expect(source.reads.load(ordering: .relaxed) == 0)
    }
}
