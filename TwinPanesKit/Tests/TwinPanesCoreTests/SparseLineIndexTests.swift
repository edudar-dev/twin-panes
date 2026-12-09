import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct SparseLineIndexTests {
    static let segment = 8
    static let largestChunk = 40
    static let spacing = 32

    static func index(
        _ data: Data, as encoding: TextEncoding = .utf8, mark: Int = 0,
        spacing: Int = 1, chunk: Int = largestChunk
    ) throws -> SparseLineIndex {
        let detection = EncodingDetection(encoding: encoding, byteOrderMarkLength: mark)
        var scanner = SparseLineScanner(
            detection, segmentByteCount: segment, checkpointByteSpacing: spacing)
        let source = MemoryBytes(data)
        // Each chunk moves on at least a row, so this many are always enough.
        for _ in 0...data.count where !scanner.index.isComplete {
            try scanner.scanChunk(of: source, byteCount: chunk)
        }
        return scanner.index
    }

    @Test(arguments: [(Data(), 0), (Data([0xEF, 0xBB, 0xBF]), 3)])
    func anEmptyTextHasOneEmptyRow(data: Data, mark: Int) throws {
        let index = try Self.index(data, mark: mark)
        #expect(index.isComplete)
        #expect(index.logicalLineCount == 1)
        #expect(index.visualRowCount == 1)
        #expect(index.lastRowStart.byteOffset == UInt64(mark))
    }

    @Test func aTrailingLineEndingLeavesAnEmptyLastLine() throws {
        let index = try Self.index(Data("a\r\n".utf8))
        #expect(index.logicalLineCount == 2)
        #expect(index.lastRowStart.byteOffset == 3)
        #expect(index.lastRowStart.lineStartByte == 3)
        #expect(index.lastRowStart.visualRow == 1)
    }

    @Test(arguments: [("short lines\n", 1), ("x", 400)])
    func checkpointsAreSpacedAtLeastTheSpacingAndAtMostARowMore(
        piece: String, repeats: Int
    ) throws {
        let data = Data(String(repeating: String(repeating: piece, count: repeats), count: 20).utf8)
        let index = try Self.index(data, spacing: Self.spacing)
        let offsets = index.checkpoints.map { Int($0.byteOffset) }
        let gaps = zip(offsets.dropFirst(), offsets).map { $0 - $1 }
        let longestRowByteCount = Self.segment + 2
        #expect(!gaps.isEmpty)
        #expect(gaps.allSatisfy { (Self.spacing..<Self.spacing + longestRowByteCount) ~= $0 })
        #expect(Int(index.lastRowStart.byteOffset) - offsets.last! < Self.spacing)
    }

    @Test func aPartialIndexCountsOnlyWhatItHasSettled() throws {
        // The first chunk is the smallest: a segment and the lookahead, ending in a CR.
        let data = Data("1234567\nabc\r\nd".utf8)
        var scanner = SparseLineScanner(
            EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0),
            segmentByteCount: Self.segment)
        try scanner.scanChunk(of: MemoryBytes(data), byteCount: 1)
        let partial = scanner.index
        #expect(!partial.isComplete)
        #expect(partial.logicalLineCount == 2)
        #expect(partial.lineEndings == LineEndingCounts(lf: 1))
        try scanner.scanChunk(of: MemoryBytes(data))
        #expect(partial.logicalLineCount == 2)
        #expect(scanner.index.lineEndings == LineEndingCounts(lf: 1, crlf: 1))
    }

    @Test func aShortReadThrows() {
        struct Shrunk: ByteReading {
            let length: UInt64 = 10
            func read(_ range: Range<UInt64>) throws -> Data { Data("a\n".utf8) }
        }
        var scanner = SparseLineScanner(EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
        let untouched = scanner.index
        #expect(throws: ByteSourceError.truncated(expected: 10, available: 2)) {
            try scanner.scanChunk(of: Shrunk())
        }
        #expect(scanner.index == untouched)
    }
}
