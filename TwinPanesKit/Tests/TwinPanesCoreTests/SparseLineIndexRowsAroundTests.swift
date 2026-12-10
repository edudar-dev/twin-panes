import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// A line of `x` with no end, which counts what is read of it.
private final class EndlessLine: ByteReading {
    let length: UInt64
    let readByteCount = Mutex(0)
    init(length: UInt64) { self.length = length }
    func read(_ range: Range<UInt64>) throws -> Data {
        readByteCount.withLock { $0 += range.count }
        return Data(repeating: UInt8(ascii: "x"), count: range.count)
    }
}

/// Claims more than it delivers, like a file that got shorter.
private struct ShortenedBytes: ByteReading {
    let length: UInt64
    func read(_ range: Range<UInt64>) throws -> Data { Data() }
}

extension SparseLineIndexTests {
    private static func unscanned(
        _ encoding: TextEncoding = .utf8, mark: Int = 0,
        segment: Int = SparseLineIndexTests.segment, spacing: Int
    ) -> SparseLineIndex {
        SparseLineScanner(
            EncodingDetection(encoding: encoding, byteOrderMarkLength: mark),
            segmentByteCount: segment, checkpointByteSpacing: spacing
        ).index
    }

    @Test(arguments: [("", [0..<0]), ("ab\r\n", [0..<4, 4..<4])])
    func theLastRowOfATextIsGivenEvenWhenEmpty(text: String, rows: [Range<UInt64>]) throws {
        let source = MemoryBytes(Data(text.utf8))
        let found = try Self.unscanned(spacing: Self.spacing)
            .rows(around: source.length, before: 5, after: 5, in: source)
        #expect(found == rows)
    }

    @Test func aFourGigabyteLineIsCutNearItsEndFromLittleOfIt() throws {
        let source = EndlessLine(length: 4 << 30)
        let index = SparseLineScanner(
            EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        ).index
        let rows = try index.rows(around: source.length, before: 100, after: 200, in: source)
        #expect(rows.count == 101)
        #expect(rows.last?.upperBound == source.length)
        #expect(rows.allSatisfy { $0.count <= LargeTextLimits.segmentByteCount })
        let mostRead = 4 * (100 * LargeTextLimits.segmentByteCount)
        #expect(source.readByteCount.withLock { $0 } < mostRead)
    }

    @Test func cuttingAShortenedTextThrows() {
        #expect(throws: ByteSourceError.self) {
            try Self.unscanned(spacing: Self.spacing)
                .rows(around: 50, before: 1, after: 1, in: ShortenedBytes(length: 100))
        }
    }

    @Test func aLastRowLongerThanABlockEndsAtTheNextAnchor() throws {
        let source = MemoryBytes(Data("xxxx\nxxxxxxxxxxxxxx".utf8))
        let rows = try Self.unscanned(segment: 16, spacing: 8)
            .rows(around: 0, before: 0, after: 5, in: source)
        #expect(rows == [0..<5, 5..<8, 8..<19])
    }

    private static let largestBlock = 48
    private static let largestSegment = 40
    private static let mostRuns = 4
    private static let longestFiller = 60

    /// Random text with some lines far longer than a block.
    private static func textWithLongLines(
        _ encoding: TextEncoding, using rng: inout SplitMix64
    ) -> [UInt8] {
        let layout = CodeUnitLayout(encoding)
        var bytes: [UInt8] = []
        for _ in 0..<Int.random(in: 0...mostRuns, using: &rng) {
            if Bool.random(using: &rng) {
                let filler = [UInt8](layout.bytes(of: 0x61))
                for _ in 0..<Int.random(in: 1...longestFiller, using: &rng) { bytes += filler }
            } else {
                bytes += randomBytes(encoding, using: &rng)
            }
        }
        return bytes
    }

    @Test(
        arguments: [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian, .macRoman],
        seeds)
    func rowsCutAnywhereAgreeWithEachOtherAndTheIndex(
        encoding: TextEncoding, seed: UInt64
    ) throws {
        var rng = SplitMix64(seed: seed)
        for _ in 0..<Self.fuzzRuns {
            let mark = Bool.random(using: &rng) ? 2 : 0
            let bytes =
                [UInt8](repeating: 0x0A, count: mark)
                + Self.textWithLongLines(encoding, using: &rng)
            let source = MemoryBytes(Data(bytes))
            let block = Int.random(in: 1...Self.largestBlock, using: &rng)
            // Larger than the block in some runs; a whole number of units, as the rule's.
            let unit = CodeUnitLayout(encoding).size
            let segment =
                Int.random(
                    in: VisualRowRule.minimumSegmentByteCount...Self.largestSegment, using: &rng)
                / unit * unit
            let index = Self.unscanned(encoding, mark: mark, segment: segment, spacing: block)
            let context: Comment = "\(bytes), mark \(mark), block \(block), segment \(segment)"
            let whole = try index.rows(
                around: 0, before: 0, after: bytes.count + 1, in: source)

            #expect(whole.first?.lowerBound == UInt64(mark), context)
            #expect(whole.last?.upperBound == source.length, context)
            #expect(
                zip(whole, whole.dropFirst()).allSatisfy {
                    $0.upperBound == $1.lowerBound && !$0.isEmpty
                }, context)

            // Every line short enough has the index's rows, and no cut splits a character.
            let exact = Self.referenceRows(bytes, encoding, mark: mark, segment: segment).rows
            let lines = Dictionary(grouping: exact, by: \.lineStartByte)
            let lineStarts = lines.keys.sorted() + [source.length]
            for (start, end) in zip(lineStarts, lineStarts.dropFirst()) where end - start <= block {
                let found = whole.map(\.lowerBound).filter { $0 >= start && $0 < end }
                #expect(found == lines[start]?.map(\.byteOffset).filter { $0 < end }, context)
            }
            bytes.withUnsafeBytes { raw in
                let text = UnsafeRawBufferPointer(rebasing: raw[mark...])
                for row in whole where row.lowerBound < source.length {
                    let at = Int(row.lowerBound) - mark
                    #expect(index.rowRule.characterStart(atOrBefore: at, in: text) == at, context)
                    #expect(row.count <= segment + 2 * unit, context)
                }
            }

            for offset in 0...(bytes.count + 1) {
                let before = Int.random(in: 0...Self.mostRuns, using: &rng)
                let after = Int.random(in: 1...Self.mostRuns, using: &rng)
                let held = whole.lastIndex { $0.lowerBound <= offset } ?? 0
                let expected = whole[max(0, held - before)..<min(whole.count, held + after)]
                let found = try index.rows(
                    around: UInt64(offset), before: before, after: after, in: source)
                #expect(found == Array(expected), "\(context), offset \(offset)")
            }
        }
    }
}
