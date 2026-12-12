import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// A flag tasks share. A class, so closures capture a Sendable reference: Xcode 16 and
/// 26 reject closures that capture an `Atomic` local directly.
final class Flag: Sendable {
    private let value = Atomic(false)
    func set() { value.store(true, ordering: .relaxed) }
    var isSet: Bool { value.load(ordering: .relaxed) }
}

/// One-shot async signal backed by `Mutex` + `CheckedContinuation`, so tests await
/// worker entry without spinning Swift's cooperative pool or blocking it on a semaphore.
final class SearchSignal: Sendable {
    private struct State: Sendable {
        var signaled = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func signal() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            guard !state.signaled else { return [] }
            state.signaled = true
            let list = state.waiters
            state.waiters.removeAll()
            return list
        }
        for waiter in waiters { waiter.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state -> Bool in
                if state.signaled { return true }
                state.waiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }
}

@Suite(.serialized) struct SearcherTests {
    func text(_ s: String) throws -> SearchPattern { try .text(s, encoding: .utf8) }

    @Test func findsAcrossChunkBoundaries() throws {
        let source = MemoryBytes("0123456789abcdef")
        let searcher = Searcher(source: source, chunkSize: 4)
        for start in 0..<14 {
            let needle = try SearchPattern(bytes: Array(source.data[start..<start + 3]))
            let match = try searcher.next(needle, from: 0, direction: .forward)
            #expect(match == .init(range: UInt64(start)..<UInt64(start + 3), wrapped: false))
        }
        #expect(source.cachedReads.load(ordering: .relaxed) == 0)
    }

    @Test func nextWrapsInBothDirections() throws {
        let searcher = Searcher(source: MemoryBytes("ab..ab..ab"), chunkSize: 3)
        let ab = try text("ab")
        #expect(try searcher.next(ab, from: 1, direction: .forward)?.range == 4..<6)
        #expect(
            try searcher.next(ab, from: 9, direction: .forward)
                == .init(range: 0..<2, wrapped: true))
        #expect(try searcher.next(ab, from: 9, direction: .forward, wraps: false) == nil)
        #expect(try searcher.next(ab, from: 8, direction: .backward)?.range == 4..<6)
        #expect(try searcher.next(ab, from: 4, direction: .backward)?.range == 0..<2)
        #expect(
            try searcher.next(ab, from: 0, direction: .backward)
                == .init(range: 8..<10, wrapped: true))
        #expect(try searcher.next(try text("zz"), from: 3, direction: .forward) == nil)
    }

    @Test func findAllIsNonOverlappingAndCapped() throws {
        let searcher = Searcher(source: MemoryBytes("aaaaaaa"), chunkSize: 2)
        let aa = try text("aa")
        #expect(try searcher.all(aa).ranges == [0..<2, 2..<4, 4..<6])
        let capped = try searcher.all(aa, limit: 2)
        #expect(capped == .init(ranges: [0..<2, 2..<4], isTruncated: true))
        #expect(try searcher.all(aa, limit: 3).isTruncated == false)
        #expect(try searcher.all(aa, limit: 0) == .init(ranges: [], isTruncated: true))
    }

    /// Little-endian UTF-16 after a two-byte byte order mark: "xaby", then units whose
    /// bytes also spell "ab" starting at an odd distance from the mark. Returns the data,
    /// the offset of the genuine "ab" and that of the misaligned trap.
    private func utf16TrapFile() -> (data: Data, genuine: UInt64, trap: UInt64) {
        let bom: [UInt8] = [0xFF, 0xFE]
        let units: [UInt8] = [0x78, 0x00, 0x61, 0x00, 0x62, 0x00, 0x79, 0x00]
        let trap: [UInt8] = [0x00, 0x61, 0x00, 0x62, 0x00, 0x7A]
        let data = Data(bom + units + trap + [0x00])
        return (data, 4, 11)
    }

    @Test(arguments: 1...9)
    func alignmentSkipsMisalignedUTF16Matches(chunkSize: Int) throws {
        let (data, genuine, trap) = utf16TrapFile()
        let pattern = try SearchPattern.text("ab", encoding: .utf16LittleEndian)
        let aligned = Searcher(
            source: MemoryBytes(data), chunkSize: chunkSize, alignment: 2, alignmentOffset: 2)
        let unaligned = Searcher(source: MemoryBytes(data), chunkSize: chunkSize)
        #expect(
            try unaligned.all(pattern).ranges == [genuine..<genuine + 4, trap..<trap + 4])
        #expect(try aligned.all(pattern).ranges == [genuine..<genuine + 4])
        #expect(
            try aligned.next(pattern, from: genuine + 1, direction: .forward)?.range
                == genuine..<genuine + 4)
        #expect(
            try aligned.next(pattern, from: genuine + 1, direction: .forward, wraps: false)
                == nil)
        #expect(
            try aligned.next(pattern, from: UInt64(data.count), direction: .backward)?.range
                == genuine..<genuine + 4)
        #expect(
            try unaligned.next(pattern, from: UInt64(data.count), direction: .backward)?.range
                == trap..<trap + 4)
    }

    @Test func alignmentOffsetFollowsTheByteOrderMark() throws {
        let pattern = try SearchPattern.text("ab", encoding: .utf16BigEndian)
        let withoutMark = Data([0x00, 0x61, 0x00, 0x62])
        let atEven = Searcher(source: MemoryBytes(withoutMark), alignment: 2)
        #expect(try atEven.all(pattern).ranges == [0..<4])
        let shifted = Searcher(source: MemoryBytes(withoutMark), alignment: 2, alignmentOffset: 1)
        #expect(try shifted.all(pattern).ranges.isEmpty)
        let afterOddMark = Data([0xEF] + withoutMark)
        let matched = Searcher(source: MemoryBytes(afterOddMark), alignment: 2, alignmentOffset: 1)
        #expect(try matched.all(pattern).ranges == [1..<5])
    }

    /// Every chunk size and start offset gives the same answers as a naive aligned search.
    @Test func alignedSearchMatchesANaiveSearch() throws {
        let pattern = try SearchPattern.text("ab", encoding: .utf16LittleEndian)
        let mark: [UInt8] = [0xFF, 0xFE]
        let pieces: [[UInt8]] = [
            [0x61, 0x00], [0x62, 0x00], [0x00, 0x61], [0x00, 0x62], [0x20, 0x00],
        ]
        var rng = SplitMix64(seed: 0xA11C_ED42)
        let data = Data(mark + (0..<150).flatMap { _ in pieces.randomElement(using: &rng)! })
        let starts = (0...data.count - pattern.count).filter { start in
            (start - mark.count).isMultiple(of: 2)
                && zip(pattern.elements, data[start..<start + pattern.count]).allSatisfy {
                    $0.matches($1)
                }
        }.map(UInt64.init)
        #expect(starts.count > 1)
        for chunkSize in 1...9 {
            let searcher = Searcher(
                source: MemoryBytes(data), chunkSize: chunkSize, alignment: 2, alignmentOffset: 2)
            let width = UInt64(pattern.count)
            #expect(try searcher.all(pattern).ranges == starts.map { $0..<$0 + width })
            for offset in 0...UInt64(data.count) {
                let forward = try searcher.next(
                    pattern, from: offset, direction: .forward, wraps: false)
                #expect(forward?.range.lowerBound == starts.first { $0 >= offset })
                let backward = try searcher.next(
                    pattern, from: offset, direction: .backward, wraps: false)
                #expect(backward?.range.lowerBound == starts.last { $0 < offset })
            }
        }
    }

    @Test func edgeCasesAndReadErrors() throws {
        let empty = Searcher(source: MemoryBytes(Data()), chunkSize: 4)
        #expect(try empty.next(try text("a"), from: 0, direction: .forward) == nil)
        #expect(try empty.all(try text("a")).ranges.isEmpty)

        let short = Searcher(source: MemoryBytes("ab"), chunkSize: 4)
        #expect(try short.next(try text("abcd"), from: 0, direction: .forward) == nil)
        #expect(
            try short.next(try text("a"), from: 99, direction: .forward)
                == .init(range: 0..<1, wrapped: true))

        // Progress across a wrapped two-pass search reaches the full file length.
        let lastProgress = Mutex<UInt64>(0)
        _ = try Searcher(source: MemoryBytes(Data(count: 20)), chunkSize: 4).next(
            try text("z"), from: 8, direction: .forward
        ) { scanned, _ in lastProgress.withLock { $0 = scanned } }
        #expect(lastProgress.withLock { $0 } == 20)

        struct FailingBytes: ByteReading {
            var length: UInt64 { 32 }
            func read(_ range: Range<UInt64>) throws -> Data {
                throw ByteSourceError.readFailed(offset: range.lowerBound, errno: EIO)
            }
        }
        #expect(throws: ByteSourceError.readFailed(offset: 0, errno: EIO)) {
            _ = try Searcher(source: FailingBytes(), chunkSize: 8).all(try text("a"))
        }
    }

    @Test func reportsProgressAndStopsWhenCancelled() throws {
        let searcher = Searcher(source: MemoryBytes(Data(count: 100)), chunkSize: 10)
        let seen = Mutex<[UInt64]>([])
        _ = try searcher.all(try text("z")) { scanned, total in
            #expect(total == 100)
            seen.withLock { $0.append(scanned) }
        }
        #expect(seen.withLock { $0 } == Array(stride(from: 10, through: 100, by: 10)))

        let token = SearchCancellation()
        token.cancel()
        #expect(throws: CancellationError.self) {
            try searcher.next(try text("z"), from: 0, direction: .forward, cancellation: token)
        }
    }

    /// Review bug 3: every search shared one serial queue, so a long search in one tab
    /// held up every other tab's search. Searches now run on a small pool.
    @Test func aLongSearchDoesNotBlockAnother() async throws {
        let started = SearchSignal()
        let release = DispatchSemaphore(value: 0)
        let long = Task {
            try await Searcher.run { _ in
                started.signal()
                release.wait()
                return 1
            }
        }
        await started.wait()
        // Other suites share this pool on older toolchains. Let their work drain
        // without a wall-time race; a serial-pool regression hits the runner timeout.
        let short = try await Searcher.run { _ in
            release.signal()
            return 2
        }
        #expect(short == 2)
        #expect(try await long.value == 1)
    }

    @Test func runCancelsWithItsTask() async throws {
        let started = SearchSignal()
        let task = Task {
            try await Searcher.run { token in
                started.signal()
                while !token.isCancelled { usleep(1000) }
                throw CancellationError()
            }
        }
        await started.wait()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
